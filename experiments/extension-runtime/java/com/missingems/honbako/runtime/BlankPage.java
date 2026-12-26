package com.missingems.honbako.runtime;

import android.os.Handler;
import android.os.Looper;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.webkit.WebViewProvider;
import java.io.IOException;
import java.lang.reflect.Proxy;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.regex.Pattern;
import xyz.nulldev.androidcompat.webkit.KcefWebSettings;

final class BlankPage {
    private static final Pattern ACTIVE = Pattern.compile("<\\s*(script|iframe|object|embed)\\b|\\s(src|on\\w+)\\s*=", Pattern.CASE_INSENSITIVE);
    private static final Pattern WORDS = Pattern.compile("\"(?:[^\"\\\\]|\\\\.)*\"|'(?:[^'\\\\]|\\\\.)*'");
    private static final Pattern LOOKS_FOR_LOGIN = Pattern.compile(
        "(window\\.)?localStorage\\.getItem\\(_\\);?|if\\(localStorage\\.getItem\\(_\\)===_\\)\\{localStorage\\.removeItem\\(_\\);?\\}");

    private final WebView view;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final KcefWebSettings settings = new KcefWebSettings();
    private WebViewClient client = new WebViewClient();
    private WebChromeClient chrome;
    private final Map<String, Object> bound = new LinkedHashMap<>();
    private String url, text;
    private volatile boolean closed;
    private volatile AppWebView real;

    private BlankPage(WebView view) { this.view = view; }

    static WebViewProvider provider(WebView view) {
        BlankPage page = new BlankPage(view);
        Object looks = answering(WebViewProvider.ViewDelegate.class, page), scrolls = answering(WebViewProvider.ScrollDelegate.class, page);
        return (WebViewProvider) Proxy.newProxyInstance(BlankPage.class.getClassLoader(), new Class<?>[]{WebViewProvider.class}, (proxy, method, given) ->
            switch (method.getName()) {
                case "getViewDelegate" -> looks;
                case "getScrollDelegate" -> scrolls;
                default -> orNothing(method.getReturnType(), page.perform(proxy, method.getName(), given));
            });
    }

    private static Object answering(Class<?> type, BlankPage page) {
        return Proxy.newProxyInstance(BlankPage.class.getClassLoader(), new Class<?>[]{type}, (proxy, method, given) ->
            orNothing(method.getReturnType(), object(proxy, method.getName(), given)));
    }

    private static Object object(Object proxy, String name, Object[] given) {
        return switch (name) {
            case "equals" -> proxy == given[0];
            case "hashCode" -> System.identityHashCode(proxy);
            case "toString" -> "BlankPage";
            default -> null;
        };
    }

    private static Object orNothing(Class<?> wanted, Object result) {
        if (result != null || !wanted.isPrimitive() || wanted == void.class) return result;
        return wanted == boolean.class ? (Object) false : wanted == float.class ? (Object) 1f : wanted == long.class ? (Object) 0L : (Object) 0;
    }

    private Object handOver(String name, Object[] given) throws IOException {
        AppWebView page = new AppWebView(view, settings, client, chrome);
        try {
            for (Map.Entry<String, Object> object : bound.entrySet()) page.bind(object.getValue(), object.getKey());
            if (url != null && name.equals("evaluateJavaScript")) page.fill(url, text);
            Object answer = page.perform(name, given);
            real = page;
            return answer;
        } finally { if (real == null) page.close(); }
    }

    @SuppressWarnings("unchecked")
    private Object perform(Object proxy, String name, Object[] given) throws IOException {
        if (real != null && !name.equals("getSettings")) {
            Object answer = real.perform(name, given == null ? new Object[0] : given);
            return answer == null ? object(proxy, name, given) : answer;
        }
        switch (name) {
            case "getSettings": return settings;
            case "getWebViewClient": return client;
            case "setWebViewClient": client = given[0] == null ? new WebViewClient() : (WebViewClient) given[0]; return null;
            case "getWebChromeClient": return chrome;
            case "setWebChromeClient": chrome = (WebChromeClient) given[0]; return null;
            case "addJavascriptInterface": bound.put((String) given[1], given[0]); return null;
            case "removeJavascriptInterface": bound.remove(given[0]); return null;
            case "getUrl": case "getOriginalUrl": return url;
            case "loadDataWithBaseURL": return isEmpty((String) given[1]) ? open((String) given[0], (String) given[1]) : handOver(name, given);
            case "loadData": return isEmpty((String) given[0]) ? open(null, (String) given[0]) : handOver(name, given);
            case "loadUrl": case "postUrl": return handOver(name, given);
            case "evaluateJavaScript":
                if (!onlyLooksForLogin((String) given[0])) return handOver(name, given);
                if (given[1] != null) later(() -> ((ValueCallback<String>) given[1]).onReceiveValue("null"));
                return null;
            case "destroy": closed = true; return null;
            default: return object(proxy, name, given);
        }
    }

    private static boolean isEmpty(String text) { return text == null || !ACTIVE.matcher(text).find(); }

    private Object open(String base, String text) {
        this.text = text;
        url = base == null ? "about:blank" : base;
        String at = url;
        later(() -> client.onPageStarted(view, at, null));
        later(() -> client.onPageFinished(view, at));
        return null;
    }

    static boolean onlyLooksForLogin(String script) {
        return script != null && LOOKS_FOR_LOGIN.matcher(WORDS.matcher(script).replaceAll("_").replaceAll("\\s", "")).matches();
    }

    private void later(Runnable task) { main.post(() -> { if (!closed) task.run(); }); }
}
