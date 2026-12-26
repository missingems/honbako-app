package com.missingems.honbako.runtime;

import android.app.Application;
import android.content.Context;
import android.content.SharedPreferences;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.DeserializationFeature;
import com.fasterxml.jackson.core.JsonParser;
import com.fasterxml.jackson.core.StreamReadConstraints;
import eu.kanade.tachiyomi.network.NetworkHelper;
import eu.kanade.tachiyomi.source.Source;
import eu.kanade.tachiyomi.source.SourceFactory;
import eu.kanade.tachiyomi.source.model.*;
import eu.kanade.tachiyomi.source.online.HttpSource;
import java.io.*;
import java.lang.reflect.*;
import java.net.URL;
import java.net.URLClassLoader;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Function;
import java.util.regex.*;
import java.util.zip.ZipFile;
import javax.xml.parsers.DocumentBuilderFactory;
import kotlin.ResultKt;
import kotlin.coroutines.*;
import kotlin.coroutines.intrinsics.IntrinsicsKt;
import kotlinx.serialization.json.Json;
import kotlinx.serialization.json.JsonObject;
import org.w3c.dom.Element;
import uy.kohesive.injekt.InjektKt;
import uy.kohesive.injekt.api.InjektRegistrar;
import uy.kohesive.injekt.api.InjektScope;

public final class ExtensionBridge {
    public static final int MAX_IMAGE_BYTES = 32 * 1024 * 1024;
    public static final int MAX_JSON_BYTES = 8 * 1024 * 1024;
    public static final int MAX_REQUEST_BYTES = 5 * 1024 * 1024;
    private static final int MAX_MANIFEST_BYTES = 1024 * 1024;
    private static final int MAX_MEMO_CHARACTERS = 64 * 1024;
    private static final Set<String> SUPPORTED_LIBRARIES = Set.of("1.4", "1.5", "1.6");
    private static final ObjectMapper JSON = jsonMapper();
    private static final Map<String, Loaded> LOADED = new LinkedHashMap<>(16, .75f, true);
    private static final ProbeApplication APPLICATION = new ProbeApplication();
    private static final int MAX_SOURCES = 1024;
    private static final NetworkHelper NETWORK = new NetworkHelper();
    private static final Json EXTENSION_JSON = kotlinx.serialization.json.JsonKt.Json(Json.Default, builder -> {
        builder.setIgnoreUnknownKeys(true);
        builder.setExplicitNulls(false);
        return kotlin.Unit.INSTANCE;
    });
    private static boolean initialized;

    private static final long DEADLINE_MS = Long.getLong("honbako.bridge.deadline.ms", ExtensionSandbox.requested() ? 90_000 : 0);
    private static final long CONVERT_DEADLINE_MS = Math.max(DEADLINE_MS, 300_000);
    private static final int MAX_OVERDUE = 3;
    private static final Semaphore TURN = new Semaphore(1, true);
    private static final Map<String, CompletableFuture<Void>> OVERDUE = new ConcurrentHashMap<>();
    private static final ExecutorService WORKERS = Executors.newCachedThreadPool(task -> {
        Thread thread = new Thread(null, task, "honbako-extension-request", 8L * 1024 * 1024);
        thread.setDaemon(true);
        thread.setContextClassLoader(ExtensionBridge.class.getClassLoader());
        return thread;
    });

    static final class Overdue extends Exception {
        Overdue(String message) { super(message); }
    }

    private interface Task<T> { T run() throws Throwable; }

    static class Request<T> extends FutureTask<T> {
        private volatile Throwable reason;
        Request(Callable<T> task) { super(task); }
        void end(Throwable reason) { this.reason = reason; cancel(true); }
    }
    private static volatile Request<?> current;
    static Request<?> current() { return current; }

    private static void closeAll() { AppScript.closeAll(); AppWebView.closeAll(); }

    private static <T> T inTurn(String input, Task<T> task) throws Throwable {
        if (ExtensionSandbox.requested() && ExtensionSandbox.callingExtension() != null)
            throw new SecurityException("Extensions can't call the bridge");
        if (DEADLINE_MS <= 0) {
            TURN.acquire();
            try { return task.run(); } finally { closeAll(); TURN.release(); }
        }
        String path = extensionPath(input);
        boolean converting = path == null;
        OVERDUE.values().removeIf(CompletableFuture::isDone);
        if (path != null && OVERDUE.containsKey(path)) throw new Overdue("This extension is still busy with an earlier request");
        if (OVERDUE.size() >= MAX_OVERDUE) throw new Overdue("Too many extension requests are still running");
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(converting ? CONVERT_DEADLINE_MS : DEADLINE_MS);
        if (!TURN.tryAcquire(Math.max(1, deadline - System.nanoTime()), TimeUnit.NANOSECONDS))
            throw new Overdue("The extension runtime is busy");
        java.util.concurrent.atomic.AtomicBoolean handedOn = new java.util.concurrent.atomic.AtomicBoolean();
        Runnable handOn = () -> { if (handedOn.compareAndSet(false, true)) TURN.release(); };
        CompletableFuture<Void> over = new CompletableFuture<>();
        Request<T> running = new Request<>(() -> {
            try { return task.run(); }
            catch (Exception | Error failure) { throw failure; }
            catch (Throwable failure) { throw new ExecutionException(failure); }
            finally { if (!handedOn.get()) closeAll(); handOn.run(); over.complete(null); }
        });
        current = running;
        try { WORKERS.execute(running); } catch (Throwable failure) { handOn.run(); throw failure; }
        try {
            return running.get(Math.max(1, deadline - System.nanoTime()), TimeUnit.NANOSECONDS);
        } catch (TimeoutException late) {
            running.cancel(true);
            OVERDUE.put(converting ? "convert" : path, over);
            closeAll();
            handOn.run();
            throw new Overdue("The extension took too long");
        } catch (java.util.concurrent.CancellationException ended) {
            OVERDUE.put(converting ? "convert" : path, over);
            closeAll();
            handOn.run();
            throw running.reason == null ? ended : running.reason;
        } catch (ExecutionException failure) {
            throw failure.getCause() == null ? failure : failure.getCause();
        }
    }

    private static String extensionPath(String input) {
        try {
            Map<String, Object> request = parseRequest(input);
            if ("convert".equals(request.get("operation"))) return null;
            return Paths.get(required(request, "extensionPath")).toAbsolutePath().normalize().toString();
        } catch (Throwable invalid) { return ""; }
    }

    private static ObjectMapper jsonMapper() {
        ObjectMapper mapper = new ObjectMapper();
        mapper.enable(DeserializationFeature.FAIL_ON_TRAILING_TOKENS);
        mapper.enable(JsonParser.Feature.STRICT_DUPLICATE_DETECTION);
        mapper.getFactory().setStreamReadConstraints(StreamReadConstraints.builder()
            .maxNestingDepth(16).maxStringLength(1024 * 1024).maxNameLength(1024)
            .maxNumberLength(32).maxDocumentLength(MAX_REQUEST_BYTES).maxTokenCount(100_000).build());
        return mapper;
    }

    private static synchronized void initialize() {
        if (initialized) return;
        ExtensionSandbox.install();
        if (ExtensionSandbox.requested()) warmUp();
        InjektRegistrar registrar = (InjektRegistrar) Proxy.newProxyInstance(
            ExtensionBridge.class.getClassLoader(), new Class<?>[]{InjektRegistrar.class}, (proxy, method, args) -> {
                if (method.getName().equals("toString")) return "HonbakoProbeServices";
                if (method.getName().equals("hashCode")) return System.identityHashCode(proxy);
                if (method.getName().equals("equals")) return proxy == args[0];
                Type type = args == null || args.length == 0 ? null : (Type) args[0];
                if (type instanceof ParameterizedType) type = ((ParameterizedType) type).getRawType();
                Object value = type == Application.class || type == Context.class ? APPLICATION
                    : type == NetworkHelper.class ? NETWORK : type == Json.class ? EXTENSION_JSON
                    : type == kotlinx.serialization.protobuf.ProtoBuf.class ? kotlinx.serialization.protobuf.ProtoBuf.Default : null;
                if (method.getName().equals("hasFactory")) return value != null;
                if (value != null) return value;
                if (method.getName().contains("OrNull")) return null;
                throw new IllegalStateException("Unsupported experimental host service: " + type);
            });
        InjektKt.setInjekt(new InjektScope(registrar));
        java.security.Security.addProvider(new ZeroBytePadding());
        if (System.getProperty("http.agent") == null)
            System.setProperty("http.agent", "Dalvik/2.1.0 (Linux; U; Android " + android.os.Build.VERSION.RELEASE + "; " + android.os.Build.MODEL + " Build/" + android.os.Build.ID + ")");
        AndroidMain.start();
        initialized = true;
    }

    private static void warmUp() {
        Task<?>[] steps = {
            () -> javax.net.ssl.SSLContext.getDefault().getSocketFactory(),
            () -> { new java.security.SecureRandom().nextInt(); return null; },
            () -> javax.net.ssl.TrustManagerFactory.getInstance(javax.net.ssl.TrustManagerFactory.getDefaultAlgorithm()),
            TimeZone::getDefault,
            () -> new java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssZ", Locale.US).format(new Date()),
            () -> java.time.ZonedDateTime.now().toString(),
            () -> java.nio.charset.Charset.availableCharsets().size(),
            () -> java.net.InetAddress.getByName("192.0.2.1"),
            () -> java.net.NetworkInterface.getNetworkInterfaces(),
            () -> java.net.ProxySelector.getDefault(),
            () -> java.net.URLEncoder.encode("warm up", StandardCharsets.UTF_8),
            () -> java.util.regex.Pattern.compile("\\p{L}+").matcher("warm").matches(),
            () -> javax.crypto.Cipher.getInstance("AES/CBC/PKCS5Padding"),
            () -> MessageDigest.getInstance("MD5"),
            () -> new java.util.zip.Inflater().getRemaining(),
            () -> okhttp3.internal.platform.Platform.Companion.get(),
            () -> org.jsoup.Jsoup.parse("<p>warm</p>").text(),
            () -> kotlinx.coroutines.Dispatchers.getIO(),
            () -> rx.schedulers.Schedulers.io(),
        };
        for (Task<?> step : steps) try { step.run(); } catch (Throwable ignored) {}
    }

    public static String execute(String input) {
        long denials = ExtensionSandbox.denialCount();
        try {
            return inTurn(input, () -> run(input));
        } catch (Throwable error) { return failure(error, denials); }
    }

    private static String run(String input) throws Throwable {
        long denials = ExtensionSandbox.denialCount();
        try {
            initialize();
            Map<String, Object> request = parseRequest(input);
            limits(request);
            if ("convert".equals(request.get("operation"))) {
                return success(ApkConverter.convert(Paths.get(bounded(required(request, "apkPath"), 8192, "APK path")),
                    Paths.get(bounded(required(request, "outputPath"), 8192, "output path"))));
            }
            applyBrowserSession(request);
            Loaded loaded = prepare(request);
            String operation = required(request, "operation");
            if (operation.equals("discover")) {
                List<Object> sources = new ArrayList<>();
                for (Source source : loaded.sources) sources.add(source(source));
                return success(Map.of("package", loaded.packageName, "version", loaded.version,
                    "entryClass", loaded.entryClass, "extensionLibrary", loaded.extensionLibrary,
                    "packageSHA256", loaded.sha256, "sources", sources, "limits", ExtensionSandbox.status()));
            }
            String sourceId = required(request, "sourceId");
            Source source = loaded.sources.stream().filter(s -> Long.toString(s.getId()).equals(sourceId))
                .findFirst().orElseThrow(() -> new IllegalArgumentException("Unknown sourceId"));
            switch (operation) {
                case "search": {
                    String query = bounded(string(request.get("query"), ""), 16_384, "query");
                    int page = integer(request.getOrDefault("page", 1), 1, Integer.MAX_VALUE, "page");
                    FilterList filters = source instanceof eu.kanade.tachiyomi.source.CatalogueSource
                        ? ((eu.kanade.tachiyomi.source.CatalogueSource) source).getFilterList()
                        : new FilterList(new Filter.Header("Honbako"));
                    MangasPage result = await(c -> source.getSearchManga(page, query, filters, c));
                    limit(result.getMangas().size(), 4096, "search entries");
                    return success(Map.of("entries", usable(result.getMangas(), manga -> manga(manga, null)),
                        "hasNextPage", result.getHasNextPage()));
                }
                case "popular":
                case "latest": {
                    int page = integer(request.getOrDefault("page", 1), 1, Integer.MAX_VALUE, "page");
                    MangasPage result = operation.equals("popular")
                        ? await(c -> source.getPopularManga(page, c)) : await(c -> source.getLatestUpdates(page, c));
                    limit(result.getMangas().size(), 4096, "listing entries");
                    return success(Map.of("entries", usable(result.getMangas(), manga -> manga(manga, null)),
                        "hasNextPage", result.getHasNextPage()));
                }
                case "update": {
                    SManga manga = makeManga(map(request.get("manga")));
                    boolean details = Boolean.TRUE.equals(request.get("details"));
                    boolean chapters = Boolean.TRUE.equals(request.get("chapters"));
                    SMangaUpdate result = await(c -> source.getMangaUpdate(manga, Collections.emptyList(), details, chapters, c));
                    limit(result.getChapters().size(), 32_000, "chapters");
                    return success(Map.of("manga", manga(result.getManga(), map(request.get("manga"))), "chapters", usable(result.getChapters(), ExtensionBridge::chapter)));
                }
                case "imageRequest": return success(imageRequest(request, source));
                case "details":
                case "chapters": {
                    SManga manga = makeManga(map(request.get("manga")));
                    boolean details = operation.equals("details");
                    SMangaUpdate result = await(c -> source.getMangaUpdate(manga, Collections.emptyList(), details, !details, c));
                    limit(result.getChapters().size(), 32_000, "chapters");
                    return success(Map.of("manga", manga(result.getManga(), map(request.get("manga"))), "chapters", usable(result.getChapters(), ExtensionBridge::chapter)));
                }
                case "pages": {
                    SChapter chapter = makeChapter(map(request.get("chapter")));
                    List<? extends Page> result = await(c -> source.getPageList(chapter, c));
                    limit(result.size(), 4096, "pages");
                    List<Object> pages = new ArrayList<>();
                    for (Page page : result) pages.add(fields("index", page.getIndex(), "url", page.getUrl(), "imageUrl", page.getImageUrl()));
                    return success(Map.of("pages", pages));
                }
                case "image":
                case "cover": {
                    ImageResult image = fetchImage(request, source);
                    boolean includeData = Boolean.TRUE.equals(request.get("includeData"));
                    if (includeData && image.data.length > (MAX_JSON_BYTES - 4096) / 4 * 3)
                        throw new IOException("Image requires the binary JNI boundary");
                    return success(fields("bytes", image.data.length, "sha256", image.sha256, "mediaType", image.mediaType,
                        "dataBase64", includeData ? Base64.getEncoder().encodeToString(image.data) : null));
                }
                default: throw new IllegalArgumentException("Unsupported operation: " + operation);
            }
        } catch (Throwable error) { return failure(error, denials); }
    }

    private static String failure(Throwable error, long denialsBefore) {
        if (Boolean.getBoolean("honbako.bridge.trace")) error.printStackTrace();
        try {
            String challenge = cloudflareChallenge(error);
            if (challenge == null) challenge = AppWebView.check();
            if (challenge != null) return encode(fields("ok", false, "errorType", "cloudflare", "url", challenge, "error", "Cloudflare check"));
            if (error instanceof Overdue) return encode(fields("ok", false, "errorType", "timeout", "error", error.getMessage()));
            if (error instanceof SandboxUnavailable) return encode(fields("ok", false, "errorType", "sandboxUnavailable", "error", error.getMessage()));
            if (AndroidMain.isNoBrowser(error)) error = AndroidMain.noBrowser();
            ExtensionSandbox.Denied denied = AndroidMain.isNoBrowser(error) ? null : denial(error, denialsBefore);
            if (denied != null) return encode(fields("ok", false, "errorType", "denied:" + denied.kind, "error", clipped(denied.getMessage(), 1024)));
            while ((error instanceof InvocationTargetException || error instanceof ExecutionException) && error.getCause() != null) error = error.getCause();
            return encode(fields("ok", false, "errorType", error.getClass().getName(), "error", clipped(error.getMessage(), 1024)));
        } catch (Throwable encodingError) { return "{\"ok\":false,\"error\":\"Response encoding failed\"}"; }
    }

    private static ExtensionSandbox.Denied denial(Throwable error, long denialsBefore) {
        int depth = 0;
        for (Throwable cause = error; cause != null && depth++ < 32; cause = cause.getCause() == cause ? null : cause.getCause())
            if (cause instanceof ExtensionSandbox.Denied) return (ExtensionSandbox.Denied) cause;
        return "enforce".equals(ExtensionSandbox.status()) && ExtensionSandbox.denialCount() != denialsBefore ? ExtensionSandbox.lastDenial() : null;
    }

    static final class SandboxUnavailable extends Exception {
        SandboxUnavailable() { super("This runtime can't apply Honbako's limits on extensions"); }
    }

    private static void limits(Map<String, Object> request) throws SandboxUnavailable {
        AppWebView.forgetCheck();
        if (ExtensionSandbox.unavailable()) throw new SandboxUnavailable();
        Object blocked = request.get("blockedSites");
        if (blocked instanceof Collection) ExtensionSandbox.setBlockedSites((Collection<?>) blocked);
    }

    private static Loaded load(String path, String scope, Map<String, Object> request) throws Exception {
        Path file = Paths.get(path).toAbsolutePath().normalize();
        if (Files.isSymbolicLink(file) || !Files.isRegularFile(file) || !file.toString().endsWith(".jar")
                || Files.size(file) <= 0 || Files.size(file) > MAX_IMAGE_BYTES) throw new IllegalArgumentException("A bounded local extension JAR is required");
        String sha256;
        try (InputStream bytes = Files.newInputStream(file)) { sha256 = hash(readBounded(bytes, Files.size(file), MAX_IMAGE_BYTES, "Package")); }
        expected(request, "packageSHA256", sha256);
        String cacheKey = file + ":" + sha256 + ":" + scope;
        Loaded cached;
        synchronized (LOADED) { cached = LOADED.get(cacheKey); }
        if (cached != null) {
            expected(request, "packageName", cached.packageName);
            expected(request, "versionName", cached.version);
            expected(request, "extensionLibrary", cached.extensionLibrary);
            return cached;
        }
        DocumentBuilderFactory parser = DocumentBuilderFactory.newInstance();
        parser.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true);
        parser.setFeature("http://xml.org/sax/features/external-general-entities", false);
        parser.setFeature("http://xml.org/sax/features/external-parameter-entities", false);
        parser.setNamespaceAware(true);
        parser.setXIncludeAware(false);
        parser.setExpandEntityReferences(false);
        String namespace = "http://schemas.android.com/apk/res/android";
        String pkg, version, entry = null, library = null;
        try (ZipFile jar = new ZipFile(file.toFile())) {
            var manifest = jar.getEntry("AndroidManifest.xml");
            if (manifest == null || manifest.getSize() > MAX_MANIFEST_BYTES) throw new IllegalArgumentException("Missing or oversized extension manifest");
            try (InputStream xml = jar.getInputStream(manifest)) {
                byte[] boundedXML = readBounded(xml, manifest.getSize(), MAX_MANIFEST_BYTES, "Manifest");
                Element root = parser.newDocumentBuilder().parse(new ByteArrayInputStream(boundedXML)).getDocumentElement();
                pkg = root.getAttribute("package"); version = root.getAttributeNS(namespace, "versionName");
                var metadata = root.getElementsByTagName("meta-data");
                for (int i = 0; i < metadata.getLength(); i++) {
                    Element item = (Element) metadata.item(i);
                    if (item.getAttributeNS(namespace, "name").equals("tachiyomi.extension.class")) entry = item.getAttributeNS(namespace, "value");
                    if (item.getAttributeNS(namespace, "name").equals("tachiyomix.extensionLib")) library = item.getAttributeNS(namespace, "value");
                }
            }
        }
        if (entry == null || entry.isBlank()) throw new IllegalArgumentException("Missing extension entry class");
        if (!SUPPORTED_LIBRARIES.contains(library)) throw new IllegalArgumentException("Unsupported extension library: " + library);
        expected(request, "packageName", pkg);
        expected(request, "versionName", version);
        expected(request, "extensionLibrary", library);
        bounded(pkg, 512, "package name"); bounded(version, 512, "version"); bounded(entry, 1024, "entry class");
        if (entry.startsWith(".")) entry = pkg + entry;
        URLClassLoader loader = ExtensionSandbox.requested()
            ? new ExtensionSandbox.Loader(file, ExtensionSandbox.dataFolder(pkg), scope, ExtensionBridge.class.getClassLoader())
            : new URLClassLoader(new URL[]{file.toUri().toURL()}, ExtensionBridge.class.getClassLoader());
        Object instance = Class.forName(entry, true, loader).getDeclaredConstructor().newInstance();
        List<? extends Source> sources = instance instanceof SourceFactory ? ((SourceFactory) instance).createSources()
            : instance instanceof Source ? List.of((Source) instance) : Collections.emptyList();
        if (sources.isEmpty()) throw new IllegalArgumentException("Extension exposes no source");
        limit(sources.size(), MAX_SOURCES, "sources");
        Loaded loaded = new Loaded(pkg, version, entry, library, sha256, scope, sources, loader);
        Loaded evicted = null;
        synchronized (LOADED) {
            LOADED.put(cacheKey, loaded);
            if (LOADED.size() > 16) evicted = LOADED.remove(LOADED.keySet().iterator().next());
        }
        if (evicted != null) {
            evicted.loader.close();
            APPLICATION.forget(evicted.scope);
        }
        return loaded;
    }

    private static <T> T await(Function<Continuation<? super T>, Object> operation) throws Exception {
        CompletableFuture<T> future = new CompletableFuture<>();
        Continuation<T> continuation = new Continuation<>() {
            public CoroutineContext getContext() { return EmptyCoroutineContext.INSTANCE; }
            @SuppressWarnings("unchecked") public void resumeWith(Object result) {
                try { ResultKt.throwOnFailure(result); future.complete((T) result); }
                catch (Throwable failure) { future.completeExceptionally(failure); }
            }
        };
        Object result = operation.apply(continuation);
        if (result != IntrinsicsKt.getCOROUTINE_SUSPENDED()) { @SuppressWarnings("unchecked") T immediate = (T) result; return immediate; }
        try { return future.get(35, TimeUnit.SECONDS); }
        catch (TimeoutException slow) { if (!AppWebView.working()) throw slow; }
        return future.get(40, TimeUnit.SECONDS);
    }

    public static ImageResult image(String input) throws Exception {
        try { return inTurn(input, () -> runImage(input)); }
        catch (Exception | Error failure) { throw failure; }
        catch (Throwable failure) { throw new ExecutionException(failure); }
    }

    private static ImageResult runImage(String input) throws Exception {
        initialize();
        Map<String, Object> request = parseRequest(input);
        limits(request);
        applyBrowserSession(request);
        String operation = required(request, "operation");
        if (!operation.equals("image") && !operation.equals("cover")) throw new IllegalArgumentException("An image or cover operation is required");
        Loaded loaded = prepare(request);
        String id = required(request, "sourceId");
        Source source = loaded.sources.stream().filter(item -> Long.toString(item.getId()).equals(id)).findFirst()
            .orElseThrow(() -> new IllegalArgumentException("Unknown sourceId"));
        return fetchImage(request, source);
    }

    public static byte[] imageBytes(String input) throws Exception { return image(input).data; }

    public static final class ImageResult {
        public final byte[] data;
        public final String mediaType;
        public final String sha256;
        private ImageResult(byte[] data, String mediaType) throws Exception {
            this.data = data;
            this.mediaType = mediaType;
            this.sha256 = hash(data);
        }
    }

    private static ImageResult fetchImage(Map<String, Object> request, Source source) throws Exception {
        if (!(source instanceof HttpSource)) throw new IllegalArgumentException("This source has no HTTP image service");
        HttpSource http = (HttpSource) source;
        okhttp3.Response response;
        okhttp3.Request plain = null;
        if (required(request, "operation").equals("cover")) {
            String url = absoluteURL(required(request, "url"));
            okhttp3.Request cover = new okhttp3.Request.Builder().url(url).headers(http.getHeaders()).get().build();
            response = http.getClient().newCall(cover).execute();
        } else {
            Map<String, Object> record = map(request.get("page"));
            String pageURL = string(record.get("url"), "");
            if (!pageURL.isEmpty()) id(pageURL);
            String imageURL = optionalString(record.get("imageUrl"));
            Page page = new Page(integer(record.getOrDefault("index", 0), 0, Integer.MAX_VALUE, "page index"), pageURL, imageURL, null);
            if (imageURL == null || imageURL.isEmpty()) {
                if (pageURL.isEmpty()) throw new IllegalArgumentException("An image URL or resolver page URL is required");
                String resolved = await(c -> http.getImageUrl(page, c));
                page.setImageUrl(absoluteURL(resolved));
            } else { page.setImageUrl(absoluteURL(imageURL)); }
            plain = (okhttp3.Request) protectedMethod(http.getClass(), "imageRequest", Page.class).invoke(http, page);
            response = await(c -> http.getImage(page, c));
        }
        try (response) {
            if (!response.isSuccessful() || response.body() == null) throw new IOException("Image response failed: " + response.code());
            String type = response.header("Content-Type");
            if (type != null) {
                bounded(type, 256, "media type");
                String normalized = type.split(";", 2)[0].trim().toLowerCase(Locale.ROOT);
                if (normalized.equals("text/html") || normalized.equals("application/json")) throw new IOException("Non-image response type");
            }
            byte[] bytes = readBounded(response.body().byteStream(), response.body().contentLength(), MAX_IMAGE_BYTES, "Image");
            if (bytes.length == 0) throw new IOException("Empty image response");
            if (plain != null && asSent(plain, response)) type = (type == null ? "application/octet-stream" : type) + "; honbako-as-sent";
            return new ImageResult(bytes, type);
        }
    }

    private static boolean asSent(okhttp3.Request plain, okhttp3.Response response) {
        String body = response.body().getClass().getName();
        if (!body.equals("okhttp3.internal.http.RealResponseBody") && !body.equals("eu.kanade.tachiyomi.network.ProgressResponseBody")) return false;
        okhttp3.Response first = response;
        while (first.priorResponse() != null) first = first.priorResponse();
        return first.request().url().equals(plain.url())
            && first.request().headers().newBuilder().removeAll("User-Agent").build()
                .equals(plain.headers().newBuilder().removeAll("User-Agent").build());
    }

    private static Map<String, Object> imageRequest(Map<String, Object> request, Source source) throws Exception {
        if (!(source instanceof HttpSource)) throw new IllegalArgumentException("This source has no HTTP image service");
        HttpSource http = (HttpSource) source;
        Map<String, Object> record = map(request.get("page"));
        String pageURL = string(record.get("url"), "");
        String imageURL = optionalString(record.get("imageUrl"));
        Page page = new Page(integer(record.getOrDefault("index", 0), 0, Integer.MAX_VALUE, "page index"), pageURL, imageURL, null);
        if (imageURL == null || imageURL.isEmpty()) {
            if (pageURL.isEmpty()) throw new IllegalArgumentException("An image URL or resolver page URL is required");
            id(pageURL);
            page.setImageUrl(address(await(c -> http.getImageUrl(page, c))));
        } else { page.setImageUrl(address(imageURL)); }
        okhttp3.Request built = (okhttp3.Request) protectedMethod(http.getClass(), "imageRequest", Page.class).invoke(http, page);
        return fields("url", built.url().toString(), "headers", headers(built.headers()));
    }

    private static Method protectedMethod(Class<?> type, String name, Class<?>... parameters) throws NoSuchMethodException {
        for (Class<?> current = type; current != null; current = current.getSuperclass()) {
            try {
                Method method = current.getDeclaredMethod(name, parameters);
                method.setAccessible(true);
                return method;
            } catch (NoSuchMethodException ignored) {}
        }
        throw new NoSuchMethodException(name);
    }

    private static Map<String, Object> headers(okhttp3.Headers headers) {
        Map<String, Object> result = new LinkedHashMap<>();
        for (String name : headers.names()) {
            String value = String.join(", ", headers.values(name));
            if (name.equalsIgnoreCase("User-Agent") && value.equals(NetworkHelper.currentUserAgent())) continue;
            result.put(name, value);
        }
        return result;
    }

    private static String cloudflareChallenge(Throwable error) {
        String marker = eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor.MARKER;
        for (Throwable cause = error; cause != null; cause = cause.getCause() == cause ? null : cause.getCause()) {
            String message = cause.getMessage();
            if (message != null && message.contains(marker)) return message.substring(message.indexOf(marker) + marker.length()).trim();
        }
        return null;
    }

    private static void applyBrowserSession(Map<String, Object> request) {
        String agent = optionalString(request.get("userAgent"));
        if (agent != null) NetworkHelper.setUserAgent(bounded(agent, 1024, "user agent"));
        String appName = optionalString(request.get("appName"));
        if (appName != null) eu.kanade.tachiyomi.network.interceptor.OwnNameInterceptor.setName(bounded(appName, 256, "app name"));
        Object sessions = request.get("cookies");
        if (!(sessions instanceof List)) return;
        for (Object item : (List<?>) sessions) {
            Map<String, Object> session = map(item);
            Object values = session.get("values");
            if (!(values instanceof List)) continue;
            List<String> headers = new ArrayList<>();
            for (Object value : (List<?>) values) if (value instanceof String) headers.add(bounded((String) value, 8192, "cookie"));
            NetworkHelper.seedCookies(required(session, "url"), headers);
        }
    }

    private static Map<String, Object> parseRequest(String input) throws Exception {
        if (input == null || input.length() > MAX_REQUEST_BYTES || input.getBytes(StandardCharsets.UTF_8).length > MAX_REQUEST_BYTES)
            throw new IllegalArgumentException("Request exceeds byte limit");
        Map<String, Object> request = JSON.readValue(input, new TypeReference<Map<String, Object>>(){});
        if (request == null || request.size() > 32) throw new IllegalArgumentException("Invalid request object");
        bounded(required(request, "operation"), 32, "operation");
        if (!"convert".equals(request.get("operation"))) bounded(required(request, "extensionPath"), 8192, "extension path");
        Object sourceID = request.get("sourceId");
        if (sourceID != null && (!(sourceID instanceof String) || !Long.toString(Long.parseLong((String) sourceID)).equals(sourceID)))
            throw new IllegalArgumentException("Invalid exact source ID");
        return request;
    }

    private static Loaded prepare(Map<String, Object> request) throws Exception {
        Map<String, Object> preferences = map(request.get("preferences"));
        limit(preferences.size(), 256, "preferences");
        Map<String, Object> ordered = new TreeMap<>();
        int size = 0;
        for (Map.Entry<String, Object> entry : preferences.entrySet()) {
            bounded(entry.getKey(), 1024, "preference key");
            if (!(entry.getValue() instanceof String)) throw new IllegalArgumentException("Only string preferences are supported");
            String value = bounded((String) entry.getValue(), 16_384, "preference value");
            size += entry.getKey().getBytes(StandardCharsets.UTF_8).length + value.getBytes(StandardCharsets.UTF_8).length;
            if (size > 4 * 1024 * 1024) throw new IllegalArgumentException("Preferences exceed byte limit");
            ordered.put(entry.getKey(), value);
        }
        String path = Paths.get(required(request, "extensionPath")).toAbsolutePath().normalize().toString();
        String source = string(request.get("sourceId"), "discovery");
        String scope = hash((path + "\n" + source + "\n" + encode(ordered)).getBytes(StandardCharsets.UTF_8));
        APPLICATION.configure(scope, ordered);
        return load(path, scope, request);
    }

    private static byte[] readBounded(InputStream input, long length, int maximum, String kind) throws IOException {
        if (length > maximum) throw new IOException(kind + " exceeds " + maximum + "-byte limit");
        if (length >= 0) {
            byte[] bytes = new byte[(int) length];
            int offset = 0;
            while (offset < bytes.length) {
                int count = input.read(bytes, offset, bytes.length - offset);
                if (count < 0) throw new IOException("Truncated " + kind.toLowerCase(Locale.ROOT));
                if (count == 0) continue;
                offset += count;
            }
            if (input.read() != -1) throw new IOException(kind + " length mismatch or byte limit exceeded");
            return bytes;
        }
        ByteArrayOutputStream output = new ByteArrayOutputStream(Math.min(maximum, 64 * 1024));
        byte[] buffer = new byte[64 * 1024];
        int total = 0;
        while (true) {
            int count = input.read(buffer, 0, Math.min(buffer.length, maximum - total + 1));
            if (count < 0) break;
            if (count > maximum - total) throw new IOException(kind + " exceeds " + maximum + "-byte limit");
            total += count;
            output.write(buffer, 0, count);
        }
        return output.toByteArray();
    }

    private static void expected(Map<String, Object> request, String name, String actual) {
        if (request.containsKey(name) && !Objects.equals(request.get(name), actual)) throw new IllegalArgumentException("Package identity mismatch: " + name);
    }

    private static String hash(byte[] data) throws Exception { return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(data)); }
    private static void limit(int count, int maximum, String name) { if (count > maximum) throw new IllegalArgumentException("Too many " + name); }
    private static int integer(Object value, int minimum, int maximum, String name) {
        if (!(value instanceof Number) || value instanceof Float || value instanceof Double) throw new IllegalArgumentException("Invalid " + name);
        long number = ((Number) value).longValue();
        if (number < minimum || number > maximum) throw new IllegalArgumentException("Invalid " + name);
        return (int) number;
    }
    private static String optionalString(Object value) {
        if (value == null) return null;
        if (!(value instanceof String)) throw new IllegalArgumentException("Expected a string");
        return (String) value;
    }
    private static String bounded(String value, int maximum, String name) {
        if (value == null || value.length() > maximum || value.getBytes(StandardCharsets.UTF_8).length > maximum)
            throw new IllegalArgumentException(name + " exceeds byte limit");
        return value;
    }
    private static String clipped(String value, int maximum) { return value == null ? "Operation failed" : value.substring(0, Math.min(value.length(), maximum)); }
    private static final String NO_ADDRESS = "honbako:none";

    private static String id(String value) {
        bounded(value, 16_384, "source key");
        if (value.isEmpty() || value.codePoints().anyMatch(c -> c < 0x20 || c == 0x7f)) throw new IllegalArgumentException("Invalid source key");
        return value;
    }
    private static String taken(String value) { return value != null && value.isEmpty() ? NO_ADDRESS : id(value); }
    private static String given(String value) { return NO_ADDRESS.equals(value) ? "" : id(value); }

    private static String address(String value) {
        id(value);
        Matcher parts = ADDRESS.matcher(value);
        if (!parts.matches() || parts.group("rest").contains("\\") || (parts.group("scheme") != null && !List.of("http", "https").contains(parts.group("scheme").toLowerCase(Locale.ROOT)))
                || (parts.group("host") != null && parts.group("host").contains("@"))) throw new IllegalArgumentException("Invalid source key");
        return value;
    }
    private static final Pattern ADDRESS = Pattern.compile("(?:(?<scheme>[A-Za-z][A-Za-z0-9+.-]*):)?(?<rest>(?://(?<host>[^/?#]*))?[^#]*)(?:#.*)?");

    private static String absoluteURL(String value) {
        address(value);
        int note = value.indexOf('#');
        URI uri = URI.create(note < 0 ? value : value.substring(0, note));
        if (uri.getScheme() == null || uri.getHost() == null || uri.getHost().isBlank()) throw new IllegalArgumentException("An absolute HTTP image URL is required");
        return value;
    }

    private static String encode(Object value) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        OutputStream bounded = new FilterOutputStream(bytes) {
            int count;
            @Override public void write(int value) throws IOException { if (count == MAX_JSON_BYTES) throw new IOException("JSON response exceeds byte limit"); out.write(value); count++; }
            @Override public void write(byte[] data, int start, int length) throws IOException {
                if (length > MAX_JSON_BYTES - count) throw new IOException("JSON response exceeds byte limit");
                out.write(data, start, length); count += length;
            }
        };
        JSON.writeValue(bounded, value);
        return bytes.toString(StandardCharsets.UTF_8);
    }

    private static Map<String, Object> source(Source value) {
        Map<String, Object> result = fields("id", Long.toString(value.getId()), "name", bounded(value.getName(), 16_384, "source name"),
            "language", bounded(value.getLang(), 64, "source language"), "supportsLatest", value.getSupportsLatest());
        if (value instanceof HttpSource) {
            result.put("baseUrl", ((HttpSource) value).getBaseUrl());
            result.put("headers", headers(((HttpSource) value).getHeaders()));
        }
        return result;
    }
    private static <Value> List<Object> usable(List<? extends Value> values, Function<Value, Map<String, Object>> read) {
        List<Object> result = new ArrayList<>();
        IllegalArgumentException refused = null;
        boolean unnamed = false;
        for (Value value : values) try {
            Map<String, Object> entry = read.apply(value);
            if (NO_ADDRESS.equals(entry.get("url"))) { if (unnamed) continue; unnamed = true; }
            result.add(entry);
        } catch (IllegalArgumentException unusable) { refused = unusable; }
        if (result.isEmpty() && refused != null) throw refused;
        return result;
    }
    private static Map<String, Object> manga(SManga value, Map<String, Object> asked) {
        String title = asked != null && (value.getTitle() == null || value.getTitle().isEmpty()) ? string(asked.get("title"), "") : value.getTitle();
        return fields("url", asked == null ? taken(value.getUrl()) : required(asked, "url"), "title", bounded(title, 16_384, "manga title"),
            "cover", limitedNullable(value.getThumbnail_url(), 16_384), "author", limitedNullable(value.getAuthor(), 16_384),
            "artist", limitedNullable(value.getArtist(), 16_384), "description", limitedNullable(value.getDescription(), 512 * 1024), "status", value.getStatus(),
            "genre", limitedNullable(value.getGenre(), 16_384), "memo", memo(value.getMemo()));
    }
    private static SManga makeManga(Map<String, Object> record) {
        SManga value = SManga.Companion.create(); value.setUrl(given(required(record, "url")));
        value.setTitle(bounded(string(record.get("title"), "Manga"), 16_384, "manga title"));
        JsonObject memo = memo(record);
        if (memo != null) value.setMemo(memo);
        return value;
    }
    private static SChapter makeChapter(Map<String, Object> record) {
        SChapter value = SChapter.Companion.create(); value.setUrl(given(required(record, "url")));
        value.setName(bounded(string(record.get("name"), "Chapter"), 16_384, "chapter name"));
        if (record.get("number") instanceof Number number) value.setChapter_number(number.floatValue());
        if (record.get("uploadedAt") instanceof Number date) value.setDate_upload(date.longValue());
        String scanlator = limitedNullable(optionalString(record.get("scanlator")), 16_384);
        if (scanlator != null) value.setScanlator(scanlator);
        JsonObject memo = memo(record);
        if (memo != null) value.setMemo(memo);
        return value;
    }
    private static Map<String, Object> chapter(SChapter value) {
        return fields("url", taken(value.getUrl()), "name", bounded(value.getName(), 16_384, "chapter name"),
            "number", value.getChapter_number(), "uploadedAt", value.getDate_upload(), "scanlator", limitedNullable(value.getScanlator(), 16_384),
            "memo", memo(value.getMemo()));
    }

    private static String memo(JsonObject value) {
        if (value == null || value.isEmpty()) return null;
        String text = value.toString();
        return text.length() > MAX_MEMO_CHARACTERS ? null : text;
    }
    private static JsonObject memo(Map<String, Object> record) {
        String text = string(record.get("memo"), "");
        if (text.isBlank() || text.length() > MAX_MEMO_CHARACTERS) return null;
        try { return EXTENSION_JSON.parseToJsonElement(text) instanceof JsonObject memo ? memo : null; }
        catch (IllegalArgumentException unreadable) { return null; }
    }
    private static Map<String, Object> fields(Object... pairs) {
        Map<String, Object> result = new LinkedHashMap<>();
        for (int i = 0; i < pairs.length; i += 2) result.put((String) pairs[i], pairs[i + 1]);
        return result;
    }
    @SuppressWarnings("unchecked") private static Map<String, Object> map(Object value) { return value instanceof Map ? (Map<String, Object>) value : Collections.emptyMap(); }
    private static String string(Object value, String fallback) { return value instanceof String ? (String) value : fallback; }
    private static int number(Object value, int fallback) { return value instanceof Number ? ((Number) value).intValue() : fallback; }
    private static String required(Map<String, Object> values, String name) {
        String value = string(values.get(name), ""); if (value.isBlank()) throw new IllegalArgumentException("Missing " + name); return value;
    }
    private static String limitedNullable(String value, int maximum) { return value == null ? null : bounded(value, maximum, "source text"); }
    private static String success(Object value) throws IOException { return encode(Map.of("ok", true, "result", value)); }

    public static void main(String[] args) throws Exception {
        try (BufferedReader input = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8))) {
            for (String line; (line = input.readLine()) != null;) { System.out.println(execute(line)); System.out.flush(); }
        }
        System.exit(0);
    }

    public static void close() {
        synchronized (LOADED) {
            for (Loaded loaded : LOADED.values()) try { loaded.loader.close(); } catch (IOException ignored) {}
            LOADED.clear();
        }
        NETWORK.close();
        WORKERS.shutdownNow();
    }

    private record Loaded(String packageName, String version, String entryClass, String extensionLibrary, String sha256, String scope,
                          List<? extends Source> sources, URLClassLoader loader) {}

    private static final class ProbeApplication extends Application {
        private final Map<String, Map<String, Map<String, Object>>> scoped = new ConcurrentHashMap<>();
        private final Map<String, Map<String, Object>> seeds = new ConcurrentHashMap<>();
        private volatile String activeScope;
        void configure(String scope, Map<String, Object> input) {
            activeScope = scope;
            seeds.put(scope, Map.copyOf(input));
        }
        void forget(String scope) { scoped.remove(scope); seeds.remove(scope); }
        private File folder(String name) {
            ExtensionSandbox.Loader caller = ExtensionSandbox.requested() ? ExtensionSandbox.callingExtension() : null;
            return caller == null ? new File(System.getProperty("java.io.tmpdir"), "honbako-compatibility-probe")
                : caller.data.resolve(name).toFile();
        }
        @Override public Context getApplicationContext() { return this; }
        @Override public android.content.res.Resources getResources() { return android.content.res.Resources.getSystem(); }
        @Override public String getPackageName() { return "com.missingems.honbaku.compatibilityprobe"; }
        @Override public File getFilesDir() { return folder("files"); }
        @Override public File getCacheDir() { return folder("cache"); }
        @Override public SharedPreferences getSharedPreferences(String name, int mode) {
            bounded(name, 1024, "preference namespace");
            ExtensionSandbox.Loader caller = ExtensionSandbox.requested() ? ExtensionSandbox.callingExtension() : null;
            String scope = caller != null ? caller.scope : activeScope;
            if (scope == null) throw new IllegalStateException("No active extension preference scope");
            Map<String, Object> seed = seeds.getOrDefault(scope, Map.of());
            Map<String, Map<String, Object>> namespaces = scoped.computeIfAbsent(scope, ignored -> new ConcurrentHashMap<>());
            if (!namespaces.containsKey(name) && namespaces.size() >= MAX_SOURCES + 64) throw new IllegalStateException("Too many preference namespaces");
            Map<String, Object> values = namespaces.computeIfAbsent(name, ignored -> new ConcurrentHashMap<>(seed));
            return (SharedPreferences) Proxy.newProxyInstance(getClass().getClassLoader(), new Class<?>[]{SharedPreferences.class}, (proxy, method, args) -> {
                String m = method.getName();
                if (m.equals("getAll")) return new HashMap<>(values);
                if (m.equals("contains")) return values.containsKey(args[0]);
                if (m.startsWith("get")) return values.getOrDefault(args[0], args[1]);
                if (m.equals("edit")) return Proxy.newProxyInstance(getClass().getClassLoader(), new Class<?>[]{SharedPreferences.Editor.class}, (editor, action, params) -> {
                    String a = action.getName();
                    if (a.startsWith("put")) { if (params[1] == null) values.remove(params[0]); else values.put((String) params[0], params[1]); return editor; }
                    if (a.equals("remove")) { values.remove(params[0]); return editor; }
                    if (a.equals("clear")) { values.clear(); return editor; }
                    if (a.equals("commit")) return true;
                    return null;
                });
                return null;
            });
        }
    }
}
