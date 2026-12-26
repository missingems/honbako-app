package com.missingems.honbako.runtime;

import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.webkit.ConsoleMessage;
import android.webkit.HonbakoResourceError;
import android.webkit.JavascriptInterface;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import eu.kanade.tachiyomi.network.NetworkHelper;
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor;
import java.io.IOException;
import java.lang.reflect.Method;
import java.net.URI;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Pattern;
import okhttp3.HttpUrl;
import xyz.nulldev.androidcompat.webkit.KcefWebSettings;

final class AppWebView implements AutoCloseable {
    private static final AtomicInteger NUMBER = new AtomicInteger();
    private static final Set<AppWebView> OPEN = ConcurrentHashMap.newKeySet();
    private static final int MAX_OPEN = 4;
    private static final Pattern CHECK = Pattern.compile("challenges\\.cloudflare\\.com|hcaptcha\\.com|recaptcha|awswaf\\.com", Pattern.CASE_INSENSITIVE);
    private static volatile String check;
    private static volatile long checkedAt;
    private static final long WAITED_NS = 5_000_000_000L;

    private final WebView view;
    private final ExtensionBridge.Request<?> request = ExtensionBridge.current();
    private final Object page;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final KcefWebSettings settings;
    private final Map<String, Object> bound = new ConcurrentHashMap<>();
    private final Map<Integer, ValueCallback<String>> waiting = new ConcurrentHashMap<>();
    private volatile WebViewClient client;
    private volatile WebChromeClient chrome;
    private volatile String url, title;
    private volatile int progress;
    private volatile boolean closed, filling;

    AppWebView(WebView view, KcefWebSettings settings, WebViewClient client, WebChromeClient chrome) {
        this.view = view;
        this.settings = settings;
        this.client = client;
        this.chrome = chrome;
        if (OPEN.size() >= MAX_OPEN) throw new IllegalStateException("Too many web pages open");
        try { page = AppHost.ask("page.open", "blocked", ExtensionSandbox.blockedSites()).get("id"); }
        catch (IOException refused) { throw new IllegalStateException(refused.getMessage(), refused); }
        if (settings.getUserAgentString() == null) settings.setUserAgentString(NetworkHelper.currentUserAgent());
        OPEN.add(this);
        Thread events = new Thread(null, this::listen, "honbako-web-page-" + NUMBER.incrementAndGet(), 2L * 1024 * 1024);
        events.setDaemon(true);
        events.setContextClassLoader(AppWebView.class.getClassLoader());
        events.start();
    }

    static boolean working() { return !OPEN.isEmpty(); }
    static void closeAll() { for (AppWebView page : OPEN) page.close(); }
    static String check() { return check != null && System.nanoTime() - checkedAt >= WAITED_NS ? check : null; }
    static void forgetCheck() { check = null; }

    Object perform(String name, Object[] given) throws IOException {
        switch (name) {
            case "setWebViewClient": client = given[0] == null ? new WebViewClient() : (WebViewClient) given[0]; return null;
            case "getWebViewClient": return client;
            case "setWebChromeClient": chrome = (WebChromeClient) given[0]; return null;
            case "getWebChromeClient": return chrome;
            case "getUrl": case "getOriginalUrl": return url;
            case "getTitle": return title;
            case "getProgress": return progress;
            case "loadUrl": loadUrl((String) given[0], given.length > 1 ? (Map<?, ?>) given[1] : null); return null;
            case "postUrl": load((String) given[0], "body", java.util.Base64.getEncoder().encodeToString((byte[]) given[1])); return null;
            case "loadData": html("about:blank", decoded((String) given[0], (String) given[2]), false); return null;
            case "loadDataWithBaseURL": html(given[0] == null ? "about:blank" : (String) given[0], (String) given[1], false); return null;
            case "evaluateJavaScript": evaluate((String) given[0], callback(given[1])); return null;
            case "addJavascriptInterface": bind(given[0], (String) given[1]); return null;
            case "removeJavascriptInterface": bound.remove(given[0]); tell("page.bind", "name", given[0]); return null;
            case "stopLoading": tell("page.stop"); return null;
            case "reload": tell("page.reload"); return null;
            case "destroy": close(); return null;
            default: return null;
        }
    }

    @SuppressWarnings("unchecked") private static ValueCallback<String> callback(Object value) { return (ValueCallback<String>) value; }

    private void tell(String operation, Object... fields) throws IOException {
        if (closed) return;
        Object[] all = new Object[fields.length + 2];
        all[0] = "id"; all[1] = page;
        System.arraycopy(fields, 0, all, 2, fields.length);
        AppHost.ask(operation, all);
    }

    private void loadUrl(String address, Map<?, ?> headers) throws IOException {
        if (address.startsWith("javascript:")) { evaluate(java.net.URLDecoder.decode(address.substring(11).replace("+", "%2B"), "UTF-8"), null); return; }
        if (address.startsWith("data:")) {
            int comma = address.indexOf(',');
            html("about:blank", decoded(address.substring(comma + 1), address.substring(0, Math.max(0, comma)).endsWith(";base64") ? "base64" : null), false);
            return;
        }
        load(address, "headers", headers == null ? null : new LinkedHashMap<>(headers));
    }

    private void load(String address, String extra, Object value) throws IOException {
        if (!address.equals("about:blank")) allowed(address);
        url = address;
        tell("page.load", "url", address, "agent", settings.getUserAgentString(), "cookies", cookies(address), extra, value);
    }

    void fill(String base, String text) throws IOException {
        filling = true;
        html(base, text == null ? "" : text, true);
    }

    private void html(String base, String text, boolean wait) throws IOException {
        if (!base.equals("about:blank")) allowed(base);
        if (text != null && !base.equals("about:blank") && CHECK.matcher(text).find()) {
            throw AndroidMain.noBrowser();
        }
        url = base;
        tell("page.html", "url", base, "html", text, "agent", settings.getUserAgentString(), "cookies", cookies(base), "wait", wait);
    }

    private static void allowed(String address) throws IOException {
        URI uri;
        try { uri = URI.create(address.replace(' ', '+').replaceFirst("[?#].*", "")); } catch (IllegalArgumentException odd) { throw new IOException("Invalid page address"); }
        if (uri.getScheme() == null || !uri.getScheme().matches("(?i)https?") || uri.getHost() == null) throw new IOException("Only web addresses can be opened");
        ExtensionSandbox.checkRequest(uri.getHost());
    }

    private static List<String> cookies(String address) {
        HttpUrl parsed = HttpUrl.parse(address);
        List<String> result = new ArrayList<>();
        if (parsed != null) NetworkHelper.jar().loadForRequest(parsed).forEach(cookie -> result.add(cookie.toString()));
        return result;
    }

    private static String decoded(String text, String encoding) {
        try {
            return "base64".equals(encoding) ? new String(java.util.Base64.getMimeDecoder().decode(text), java.nio.charset.StandardCharsets.UTF_8)
                : java.net.URLDecoder.decode(text.replace("+", "%2B"), java.nio.charset.StandardCharsets.UTF_8);
        } catch (IllegalArgumentException plain) { return text; }
    }

    private void evaluate(String script, ValueCallback<String> then) throws IOException {
        int number = NUMBER.incrementAndGet();
        if (then != null) waiting.put(number, then);
        tell("page.run", "source", script, "number", then == null ? null : number);
    }

    private static List<Method> callable(Object target) {
        List<Method> methods = new ArrayList<>();
        for (Class<?> type = target.getClass(); type != null && type != Object.class; type = type.getSuperclass())
            for (Method method : type.getDeclaredMethods())
                if (method.isAnnotationPresent(JavascriptInterface.class)) methods.add(method);
        return methods;
    }

    void bind(Object target, String name) throws IOException {
        Map<String, Boolean> answers = new LinkedHashMap<>();
        for (Method method : callable(target)) answers.put(method.getName(), method.getReturnType() != void.class);
        bound.put(name, target);
        tell("page.bind", "name", name, "methods", answers);
    }

    private void listen() {
        while (!closed) {
            Map<String, Object> event;
            try { event = AppHost.ask("page.next", "id", page); } catch (Throwable gone) { return; }
            if (!closed) try { handle(event); } catch (Throwable failure) {
                if (Boolean.getBoolean("honbako.bridge.trace")) failure.printStackTrace();
            }
        }
    }

    private void end(Throwable reason) { if (request != null && !closed) request.end(reason); }

    private void onMain(Runnable task) { main.post(() -> { if (!closed) task.run(); }); }

    private void handle(Map<String, Object> event) throws IOException {
        String at = event.get("url") instanceof String text ? text : url;
        switch (String.valueOf(event.get("event"))) {
            case "started" -> { url = at; progress = 10; if (!filling) onMain(() -> client.onPageStarted(view, at, null)); }
            case "finished" -> {
                url = at; title = event.get("title") instanceof String text ? text : null; progress = 100;
                if (filling) { filling = false; return; }
                onMain(() -> {
                    if (chrome != null) chrome.onProgressChanged(view, 100);
                    client.onPageFinished(view, at);
                });
            }
            case "failed" -> { filling = false; onMain(() -> client.onReceivedError(view, new Request(at, "GET", true, Map.of()), new HonbakoResourceError(String.valueOf(event.get("message"))))); }
            case "status" -> onMain(() -> client.onReceivedHttpError(view, new Request(at, "GET", true, Map.of()),
                new WebResourceResponse("text/html", "utf-8", ((Number) event.get("code")).intValue(), "Error", Map.of(), java.io.InputStream.nullInputStream())));
            case "check" -> {
                if (Boolean.TRUE.equals(event.get("whole"))) end(new IOException(CloudflareInterceptor.MARKER + at));
                else if (check == null) { checkedAt = System.nanoTime(); check = at; }
            }
            case "nowhere" -> end(new ExtensionBridge.Overdue("Web pages wait until Honbako is open"));
            case "gone" -> onMain(() -> client.onRenderProcessGone(view, null));
            case "cookies" -> NetworkHelper.receiveCookies((List<?>) event.get("cookies"));
            case "request" -> {
                Map<String, String> headers = new LinkedHashMap<>();
                if (event.get("headers") instanceof Map<?, ?> sent) sent.forEach((key, value) -> headers.put(String.valueOf(key), String.valueOf(value)));
                client.shouldInterceptRequest(view, new Request(at, String.valueOf(event.get("method")), false, headers));
            }
            case "result" -> {
                ValueCallback<String> then = waiting.remove(((Number) event.get("number")).intValue());
                if (then != null) onMain(() -> then.onReceiveValue((String) event.get("value")));
            }
            case "console" -> {
                if (chrome != null) onMain(() -> chrome.onConsoleMessage(new ConsoleMessage((String) event.get("message"), String.valueOf(at), 0,
                    "error".equals(event.get("level")) ? ConsoleMessage.MessageLevel.ERROR : ConsoleMessage.MessageLevel.LOG)));
            }
            case "call" -> call(event);
            case "closed" -> close();
            default -> {}
        }
    }

    private void call(Map<String, Object> event) throws IOException {
        Object target = bound.get(event.get("name")), answer = null;
        List<?> given = (List<?>) event.get("arguments");
        if (target != null) for (Method method : callable(target)) {
            if (!method.getName().equals(event.get("method")) || method.getParameterCount() != given.size()) continue;
            try { answer = AppScript.invoke(method, target, given); }
            catch (Throwable failure) { if (Boolean.getBoolean("honbako.bridge.trace")) failure.printStackTrace(); }
            break;
        }
        if (event.get("number") != null) tell("page.answer", "number", event.get("number"),
            "value", answer == null || answer instanceof Number || answer instanceof Boolean ? answer : answer.toString());
    }

    @Override public void close() {
        if (closed) return;
        closed = true;
        OPEN.remove(this);
        waiting.clear();
        try { AppHost.ask("page.close", "id", page); } catch (IOException ignored) {}
    }

    private record Request(String address, String method, boolean mainFrame, Map<String, String> headers) implements WebResourceRequest {
        @Override public Uri getUrl() { return Uri.parse(address); }
        @Override public boolean isForMainFrame() { return mainFrame; }
        @Override public boolean isRedirect() { return false; }
        @Override public boolean hasGesture() { return false; }
        @Override public String getMethod() { return method; }
        @Override public Map<String, String> getRequestHeaders() { return headers; }
    }
}
