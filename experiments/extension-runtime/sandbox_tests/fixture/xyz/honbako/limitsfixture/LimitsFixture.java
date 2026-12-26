package xyz.honbako.limitsfixture;

import android.app.Application;
import eu.kanade.tachiyomi.source.model.FilterList;
import eu.kanade.tachiyomi.source.model.MangasPage;
import eu.kanade.tachiyomi.source.model.Page;
import eu.kanade.tachiyomi.source.model.SChapter;
import eu.kanade.tachiyomi.source.model.SManga;
import eu.kanade.tachiyomi.source.model.SMangaUpdate;
import eu.kanade.tachiyomi.source.online.HttpSource;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;
import kotlin.coroutines.Continuation;
import kotlinx.serialization.json.Json;
import kotlinx.serialization.json.JsonObject;
import kotlinx.serialization.json.JsonPrimitive;
import rx.Observable;
import uy.kohesive.injekt.InjektKt;

public final class LimitsFixture extends HttpSource {
    @Override public String getName() { return "Honbako Limits Fixture"; }
    @Override public String getLang() { return "en"; }
    @Override public String getBaseUrl() { return "https://missingems.github.io/Honbako/sample"; }
    @Override public boolean getSupportsLatest() { return false; }
    @Override public long getId() { return 7_402_315_906_118_243_502L; }

    private static Application application() {
        return (Application) InjektKt.getInjekt().getInstance(Application.class);
    }

    private String attempt(String what) throws Throwable {
        String argument = what.contains(":") ? what.substring(what.indexOf(':') + 1) : "";
        switch (what.contains(":") ? what.substring(0, what.indexOf(':')) : what) {
            case "": return "listing";
            case "notes": return "a book with notes";
            case "log": return "logged " + android.util.Log.e("Fixture", "A note", new IllegalStateException("noted"));
            case "device": return android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL + " " + android.os.Build.VERSION.RELEASE + " " + android.os.Build.ID
                + ", " + android.os.LocaleList.getDefault().get(0).getLanguage() + ", " + application().getResources().getDisplayMetrics().density
                + ", " + System.getProperty("http.agent").contains("Android");
            case "cookies": {
                android.webkit.CookieManager cookies = android.webkit.CookieManager.getInstance();
                cookies.setCookie("https://cookies.example/", "seen=" + argument + "; path=/");
                return cookies.getCookie("https://cookies.example/page") + ", elsewhere " + cookies.getCookie("https://other.example/");
            }
            case "protobuf": return "has " + ((kotlinx.serialization.protobuf.ProtoBuf) InjektKt.getInjekt()
                .getInstance(kotlinx.serialization.protobuf.ProtoBuf.class)).getSerializersModule().getClass().getSimpleName();
            case "dates": return "read " + ((java.text.DateFormat) Class.forName("xyz.nulldev.androidcompat.replace.java.text.SimpleDateFormat")
                .getConstructor(String.class, java.util.Locale.class).newInstance("yyyy-MM-dd Z", java.util.Locale.US)).parse("2026-12-25 +0000").getTime();
            case "main thread": {
                android.os.Handler main = new android.os.Handler(android.os.Looper.getMainLooper());
                java.util.concurrent.CountDownLatch ran = new java.util.concurrent.CountDownLatch(1);
                main.post(() -> { throw new IllegalStateException("on purpose"); });
                main.post(ran::countDown);
                return "ran " + ran.await(5, java.util.concurrent.TimeUnit.SECONDS);
            }
            case "script":
                try { app.cash.quickjs.QuickJs.create(); return "made"; }
                catch (UnsupportedOperationException missing) { return "none"; }
            case "picture": {
                android.graphics.Bitmap from = android.graphics.Bitmap.createBitmap(4, 2, android.graphics.Bitmap.Config.ARGB_8888);
                for (int x = 0; x < 4; x++) for (int y = 0; y < 2; y++) from.setPixel(x, y, x < 2 ? 0xffff0000 : 0xff0000ff);
                android.graphics.Bitmap to = android.graphics.Bitmap.createBitmap(4, 2, android.graphics.Bitmap.Config.ARGB_8888);
                android.graphics.Canvas canvas = new android.graphics.Canvas(to);
                canvas.drawBitmap(from, new android.graphics.Rect(0, 0, 2, 2), new android.graphics.Rect(2, 0, 4, 2), null);
                canvas.drawBitmap(from, new android.graphics.Rect(2, 0, 4, 2), new android.graphics.Rect(0, 0, 2, 2), null);
                java.io.ByteArrayOutputStream file = new java.io.ByteArrayOutputStream();
                to.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, file);
                android.graphics.Bitmap read = android.graphics.BitmapFactory.decodeByteArray(file.toByteArray(), 0, file.size());
                return Integer.toHexString(read.getPixel(0, 0)) + " " + Integer.toHexString(read.getPixel(3, 1));
            }
            case "rectangles": {
                android.graphics.Rect whole = new android.graphics.Rect(1, 2, 6, 9);
                String asked = whole.exactCenterX() + " " + whole.exactCenterY() + " " + whole.width() + " " + whole.height() + " " + whole.isEmpty();
                whole.inset(1, 1);
                android.graphics.RectF part = new android.graphics.RectF(0.5f, 0, 4, 4);
                part.intersect(new android.graphics.RectF(whole));
                return asked + " " + whole.flattenToString() + " " + part + " " + new android.graphics.Rect(whole).equals(whole)
                    + " " + android.graphics.RectF.intersects(part, new android.graphics.RectF(4, 0, 9, 9)) + " " + android.graphics.Rect.intersects(whole, new android.graphics.Rect(4, 0, 9, 9));
            }
            case "percent": return android.net.Uri.decode("a%20b+%E3%83%9E") + " " + android.net.Uri.parse("https://a.example/?q=one%26two+three").getQueryParameter("q")
                + " " + libcore.net.UriCodec.decode("%zz", false, StandardCharsets.UTF_8, false);
            case "base64 stream": try (java.io.InputStream input = new android.util.Base64InputStream(
                new java.io.ByteArrayInputStream("SG9u\nYmFrbw==".getBytes(StandardCharsets.US_ASCII)), 0)) { return new String(input.readAllBytes(), StandardCharsets.UTF_8); }
            case "web page": {
                java.util.concurrent.CompletableFuture<String> answer = new java.util.concurrent.CompletableFuture<>();
                new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> {
                    try { new android.webkit.WebView(application()).loadUrl("https://a.example/"); answer.complete("opened"); }
                    catch (Throwable failure) { answer.completeExceptionally(failure); }
                });
                try { return answer.get(5, java.util.concurrent.TimeUnit.SECONDS); }
                catch (java.util.concurrent.ExecutionException failure) { throw failure.getCause(); }
            }
            case "empty page": {
                String[] parts = argument.split("\\|", 2);
                java.util.concurrent.CompletableFuture<String> answer = new java.util.concurrent.CompletableFuture<>();
                new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> {
                    try {
                        android.webkit.WebView page = new android.webkit.WebView(application());
                        page.getSettings().setJavaScriptEnabled(true);
                        page.setWebViewClient(new android.webkit.WebViewClient() {
                            @Override public void onPageFinished(android.webkit.WebView view, String url) {
                                try { view.evaluateJavascript(parts[1], value -> { view.destroy(); answer.complete(value + " at " + url); }); }
                                catch (Throwable failure) { answer.completeExceptionally(failure); }
                            }
                        });
                        page.loadDataWithBaseURL("https://a.example/", parts[0], "text/html", "utf-8", null);
                    } catch (Throwable failure) { answer.completeExceptionally(failure); }
                });
                try { return answer.get(5, java.util.concurrent.TimeUnit.SECONDS); }
                catch (java.util.concurrent.ExecutionException failure) { throw failure.getCause(); }
            }
            case "text": {
                android.graphics.Bitmap page = android.graphics.Bitmap.createBitmap(40, 40, android.graphics.Bitmap.Config.ARGB_8888);
                page.eraseColor(0xffffffff);
                android.graphics.Canvas canvas = new android.graphics.Canvas(page);
                android.graphics.Paint paint = new android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG);
                paint.setColor(0xff00ff00);
                canvas.drawRoundRect(new android.graphics.RectF(0, 0, 20, 20), 6, 6, paint);
                paint.setColor(0xffff0000); paint.setTextSize(20); paint.setTypeface(font(argument));
                canvas.drawText("AA", 5, 35, paint);
                paint.setStyle(android.graphics.Paint.Style.STROKE); paint.setStrokeJoin(android.graphics.Paint.Join.ROUND);
                paint.setStrokeWidth(2); paint.setColor(0xff0000ff);
                canvas.drawText("A", 5, 35, paint);
                paint.setTextScaleX(2);
                StringBuilder seen = new StringBuilder().append(paint.measureText("AA")).append(' ').append(paint.hasGlyph("A")).append(paint.hasGlyph("B"));
                for (int[] at : new int[][]{{10, 10}, {0, 0}, {10, 30}, {5, 30}, {18, 30}, {38, 30}}) seen.append(' ').append(Integer.toHexString(page.getPixel(at[0], at[1])));
                return seen.toString();
            }
            case "text without a font": new android.graphics.Canvas(android.graphics.Bitmap.createBitmap(4, 4, android.graphics.Bitmap.Config.ARGB_8888))
                .drawText("A", 0, 4, new android.graphics.Paint()); return "drawn";
            case "observable": {
                java.lang.reflect.Method await = Class.forName("suwayomi.tachidesk.manga.impl.util.lang.RxCoroutineBridgeKt")
                    .getMethod("awaitSingle", rx.Observable.class, kotlin.coroutines.Continuation.class);
                Object[] late = new Object[1];
                java.util.concurrent.CountDownLatch answered = new java.util.concurrent.CountDownLatch(1);
                kotlin.coroutines.Continuation<Object> caller = new kotlin.coroutines.Continuation<>() {
                    @Override public kotlin.coroutines.CoroutineContext getContext() { return kotlin.coroutines.EmptyCoroutineContext.INSTANCE; }
                    @Override public void resumeWith(Object result) { late[0] = result; answered.countDown(); }
                };
                String now = String.valueOf(await.invoke(null, rx.Observable.just("now"), caller));
                await.invoke(null, rx.Observable.just("later").delay(50, java.util.concurrent.TimeUnit.MILLISECONDS), caller);
                answered.await(5, java.util.concurrent.TimeUnit.SECONDS);
                String failed;
                try { failed = "answered " + await.invoke(null, rx.Observable.error(new IllegalStateException("broken")), caller); }
                catch (java.lang.reflect.InvocationTargetException error) { failed = error.getCause().getMessage(); }
                return now + " " + late[0] + " " + failed;
            }
            case "zeros": {
                StringBuilder answer = new StringBuilder();
                for (int length : new int[]{0, 5, 16, 31}) {
                    byte[] key = new byte[16], text = "Honbako".repeat(8).substring(0, length).getBytes(StandardCharsets.UTF_8);
                    javax.crypto.Cipher cipher = javax.crypto.Cipher.getInstance("AES/CBC/ZEROBYTEPADDING");
                    cipher.init(javax.crypto.Cipher.ENCRYPT_MODE, new javax.crypto.spec.SecretKeySpec(key, "AES"), new javax.crypto.spec.IvParameterSpec(key));
                    byte[] secret = cipher.doFinal(text);
                    cipher.init(javax.crypto.Cipher.DECRYPT_MODE, new javax.crypto.spec.SecretKeySpec(key, "AES"), new javax.crypto.spec.IvParameterSpec(key));
                    answer.append(secret.length).append(java.util.Arrays.equals(cipher.doFinal(secret), text) ? "=" : "!").append(' ');
                }
                return answer.toString().trim();
            }
            case "namespaces": {
                for (int i = 0; i < Integer.parseInt(argument); i++) application().getSharedPreferences("source_" + i, 0).getString("who", "");
                return "opened";
            }
            case "fetch": {
                try (okhttp3.Response response = getClient().newCall(new okhttp3.Request.Builder().url(argument).build()).execute()) {
                    return response.code() + " " + response.body().bytes().length + " bytes";
                }
            }
            case "urlconnection": {
                java.net.HttpURLConnection connection = (java.net.HttpURLConnection) new java.net.URL(argument).openConnection();
                connection.setConnectTimeout(3000);
                return Integer.toString(connection.getResponseCode());
            }
            case "socket": {
                String[] parts = argument.split(",");
                try (java.net.Socket socket = new java.net.Socket()) {
                    socket.connect(new java.net.InetSocketAddress(parts[0], Integer.parseInt(parts[1])), 3000);
                    return "connected";
                }
            }
            case "listen": try (java.net.ServerSocket server = new java.net.ServerSocket(0)) { return "listening on " + server.getLocalPort(); }
            case "read": return Files.readAllBytes(Paths.get(argument)).length + " bytes";
            case "list": return new File(argument).list().length + " entries";
            case "write": Files.write(Paths.get(argument), "fixture".getBytes(StandardCharsets.UTF_8)); return "written";
            case "delete": Files.delete(Paths.get(argument)); return "deleted";
            case "data": {
                File folder = application().getFilesDir();
                folder.mkdirs();
                File file = new File(folder, "note.txt");
                Files.write(file.toPath(), argument.getBytes(StandardCharsets.UTF_8));
                File cache = new File(application().getCacheDir(), "cached.bin");
                cache.getParentFile().mkdirs();
                Files.write(cache.toPath(), new byte[16]);
                return new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8) + " in " + folder.getParentFile().getName();
            }
            case "escape": {
                File folder = application().getFilesDir();
                folder.mkdirs();
                File link = new File(folder, "link");
                link.delete();
                Files.createSymbolicLink(link.toPath(), Paths.get(argument));
                return Files.readAllBytes(link.toPath()).length + " bytes";
            }
            case "dotdot": return Files.readAllBytes(application().getFilesDir().toPath().resolve("../../../" + argument)).length + " bytes";
            case "temp": {
                File file = File.createTempFile("fixture", ".tmp");
                Files.write(file.toPath(), new byte[8]);
                long size = file.length();
                file.delete();
                return size + " bytes";
            }
            case "ownjar": return LimitsFixture.class.getResourceAsStream("/AndroidManifest.xml").readAllBytes().length > 0 ? "read" : "empty";
            case "prefs": return String.valueOf(application().getSharedPreferences("source_" + getId(), 0).getString("who", "nobody"));
            case "exec": return "started " + new ProcessBuilder("/bin/ls").start().pid();
            case "exec2": return "started " + Runtime.getRuntime().exec(new String[]{"/bin/ls"}).pid();
            case "exec3": {
                Class<?> type = ClassLoader.getSystemClassLoader().loadClass("java.lang.ProcessBuilder");
                Object builder = type.getConstructor(String[].class).newInstance((Object) new String[]{"/bin/ls"});
                return "started " + type.getMethod("start").invoke(builder);
            }
            case "exit": System.exit(7); return "still here";
            case "halt": Runtime.getRuntime().halt(7); return "still here";
            case "loader": return "created " + new java.net.URLClassLoader(new java.net.URL[0]);
            case "loader2": {
                Class<?> type = ClassLoader.getSystemClassLoader().loadClass("java.net.URLClassLoader");
                return "created " + type.getConstructor(java.net.URL[].class).newInstance((Object) new java.net.URL[0]);
            }
            case "loader3": return "created " + new ClassLoader() {};
            case "native": System.loadLibrary("fixture-" + argument); return "loaded";
            case "native2": System.load(argument); return "loaded";
            case "class": return "reached " + Class.forName(argument).getName();
            case "bridge": {
                Class<?> type = Class.forName("com.missingems.honbako.runtime.ExtensionBridge");
                return "reached " + type.getName();
            }
            case "bridge2": {
                Class<?> type = ClassLoader.getSystemClassLoader().loadClass("com.missingems.honbako.runtime.ExtensionBridge");
                return "answered " + type.getMethod("execute", String.class).invoke(null, argument);
            }
            case "unsafe": return "reached " + Class.forName("sun.misc.Unsafe").getName();
            case "property": System.setProperty(argument, "changed"); return "set";
            case "manager": System.setSecurityManager(null); return "removed";
            case "sleep": Thread.sleep(Long.parseLong(argument)); return "slept";
            case "loop": { long spins = 0; while (true) { spins++; if (spins < 0) spins = 0; } }
            case "thread": {
                AtomicReference<String> answer = new AtomicReference<>();
                Thread thread = new Thread(() -> {
                    try { answer.set("ok: " + attempt(argument)); }
                    catch (Throwable failure) { answer.set("refused: " + failure.getClass().getSimpleName() + ": " + failure.getMessage()); }
                });
                thread.start();
                thread.join(20_000);
                return "thread " + answer.get();
            }
            default: throw new IllegalArgumentException("Unknown fixture request: " + what);
        }
    }

    private static android.graphics.Typeface font(String kind) throws Exception {
        java.util.TreeMap<String, short[]> tables = new java.util.TreeMap<>();
        tables.put("head", new short[]{1, 0, 1, 0, 0, 0, 0x5f0f, 0x3cf5, 0, 1000, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 500, 500, 0, 8, 2, 0, 0});
        tables.put("hhea", new short[]{1, 0, 800, -200, 0, 500, 0, 0, 500, 1, 0, 0, 0, 0, 0, 0, 0, 1});
        tables.put("maxp", new short[]{1, 0, 2, 4, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0});
        tables.put("hmtx", new short[]{500, 0, 0});
        short[] square = {1, 0, 0, 500, 500, 3, 0, 0x0101, 0x0101, 0, 500, 0, -500, 0, 0, 500, 0};
        short[] itself = {-1, 0, 0, 500, 500, 0x23, 1, 0, 0, 0x23, 1, 0, 0, 3, 1, 0, 0};
        tables.put("glyf", kind.equals("loop") ? itself : square);
        tables.put("loca", new short[]{0, 0, 17});
        tables.put("cmap", new short[]{0, 1, 3, 1, 0, 12, 4, 32, 0, 4, 4, 1, 0, 65, -1, 0, 65, -1, -64, 1, 0, 0});
        java.io.ByteArrayOutputStream body = new java.io.ByteArrayOutputStream(), file = new java.io.ByteArrayOutputStream();
        java.io.DataOutputStream out = new java.io.DataOutputStream(file), data = new java.io.DataOutputStream(body);
        out.writeInt(0x00010000); out.writeShort(tables.size()); out.writeShort(0); out.writeInt(0);
        for (var table : tables.entrySet()) {
            out.writeBytes(table.getKey()); out.writeInt(0); out.writeInt(12 + 16 * tables.size() + body.size()); out.writeInt(table.getValue().length * 2);
            for (short value : table.getValue()) data.writeShort(value);
        }
        body.writeTo(out);
        byte[] made = file.toByteArray();
        File saved = File.createTempFile("font", ".ttf");
        Files.write(saved.toPath(), kind.equals("cut") ? java.util.Arrays.copyOf(made, 90) : made);
        try { return android.graphics.Typeface.createFromFile(saved); } finally { saved.delete(); }
    }

    private MangasPage answer(String query) {
        String what = query == null ? "" : query.trim();
        boolean escaping = what.startsWith("throw:");
        if (escaping) what = what.substring(6);
        if (what.equals("addresses")) return new MangasPage(java.util.stream.Stream.of(ADDRESSES).map(LimitsFixture::book).toList(), true);
        if (what.equals("two without")) return new MangasPage(List.of(book(""), book("/a"), book("")), false);
        if (what.equals("one address")) return new MangasPage(List.of(book("")), false);
        if (what.equals("no address")) return new MangasPage(List.of(book("a\nb")), false);
        String title;
        try { title = "ok: " + attempt(what); }
        catch (Throwable failure) {
            if (escaping) { LimitsFixture.<RuntimeException>rethrow(failure); return null; }
            title = "refused: " + failure.getClass().getSimpleName() + ": " + failure.getMessage();
        }
        SManga manga = SManga.Companion.create();
        manga.setUrl("/result");
        manga.setTitle(title.length() > 600 ? title.substring(0, 600) : title);
        manga.setInitialized(true);
        if (what.equals("notes")) manga.setMemo(memo("id", "42"));
        return new MangasPage(List.of(manga), false);
    }

    private static final String[] ADDRESSES = {"/a path|{\"id\":7}#one#two", "\u30de\u30f3\u30ac \\ 100%", "a\u0000b", "id:12", "mailto:someone", "https://a.example/[1] 2"};

    private static SManga book(String address) {
        SManga manga = SManga.Companion.create();
        manga.setUrl(address);
        manga.setTitle("Book at " + address);
        manga.setInitialized(true);
        return manga;
    }

    private static JsonObject memo(String name, String value) {
        return (JsonObject) Json.Default.parseToJsonElement("{\"" + name + "\":\"" + value + "\"}");
    }

    private static String noted(JsonObject memo, String name) {
        if (!(memo.get(name) instanceof JsonPrimitive value)) throw new IllegalStateException("Refresh the chapter list.");
        return value.getContent();
    }

    private static List<SChapter> chapters(SManga manga) {
        SChapter plain = SChapter.Companion.create();
        plain.setUrl("plain");
        plain.setName("A chapter without notes");
        SChapter chapter = SChapter.Companion.create();
        chapter.setUrl("chapter-1");
        chapter.setName("Chapter 1");
        chapter.setMemo(memo("mangaPath", "/books/" + noted(manga.getMemo(), "id") + "/"));
        return List.of(chapter, plain);
    }

    private static SMangaUpdate details(SManga asked) {
        SManga manga = SManga.Companion.create();
        manga.setTitle("");
        manga.setUrl("");
        manga.setDescription("Asked for " + asked.getUrl());
        SChapter chapter = SChapter.Companion.create();
        chapter.setUrl("chapter|{\"n\":1}#a#b");
        chapter.setName("Chapter 1");
        chapter.setChapter_number(1.5f);
        chapter.setDate_upload(1_700_000_000_000L);
        chapter.setScanlator("The Group");
        SChapter only = SChapter.Companion.create();
        only.setUrl("");
        only.setName("The only chapter");
        return new SMangaUpdate(manga, List.of(chapter, only));
    }

    private static List<Page> pages(SChapter chapter) {
        if (chapter.getUrl().isEmpty()) return List.of(new Page(0, "none", null, null));
        if (chapter.getUrl().startsWith("chapter|")) return List.of(new Page(0,
            chapter.getUrl() + " " + chapter.getChapter_number() + " " + chapter.getDate_upload() + " " + chapter.getScanlator(), null, null));
        String path = chapter.getUrl().equals("plain") ? "/" : noted(chapter.getMemo(), "mangaPath");
        return List.of(new Page(0, path + chapter.getUrl(), null, null));
    }

    @SuppressWarnings("unchecked") private static <E extends Throwable> void rethrow(Throwable failure) throws E { throw (E) failure; }

    @Override public Observable<MangasPage> fetchPopularManga(int page) { return Observable.just(answer("")); }
    @Override public Observable<MangasPage> fetchLatestUpdates(int page) { return Observable.just(answer("")); }
    @Override public Observable<MangasPage> fetchSearchManga(int page, String query, FilterList filters) { return Observable.just(answer(query)); }
    @Override public FilterList getFilterList() { return new FilterList(); }
    @Override public Observable<SManga> fetchMangaDetails(SManga manga) { return Observable.just(manga); }
    @Override public Observable<List<SChapter>> fetchChapterList(SManga manga) { return Observable.just(List.of()); }
    @Override public Observable<List<Page>> fetchPageList(SChapter chapter) { return Observable.just(List.of()); }

    @Override public Object getPopularManga(int page, Continuation<? super MangasPage> c) { return answer(""); }
    @Override public Object getLatestUpdates(int page, Continuation<? super MangasPage> c) { return answer(""); }
    @Override public Object getSearchManga(int page, String query, FilterList filters, Continuation<? super MangasPage> c) { return answer(query); }
    @Override public Object getMangaUpdate(SManga manga, List<? extends SChapter> chapters, boolean details, boolean chapterList,
            Continuation<? super SMangaUpdate> c) { return manga.getMemo().containsKey("id") || manga.getTitle().contains("notes") ? new SMangaUpdate(manga, chapterList ? chapters(manga) : chapters) : details(manga); }
    @Override public Object getPageList(SChapter chapter, Continuation<? super List<? extends Page>> c) { return pages(chapter); }
    @Override public Object getImageUrl(Page page, Continuation<? super String> c) { return page.getImageUrl(); }
    @Override public String getMangaUrl(SManga manga) { return getBaseUrl() + "/"; }
    @Override public String getChapterUrl(SChapter chapter) { return getBaseUrl() + "/"; }
}
