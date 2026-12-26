package eu.kanade.tachiyomi.network;

import com.missingems.honbako.runtime.ExtensionSandbox;
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor;
import eu.kanade.tachiyomi.network.interceptor.OwnNameInterceptor;
import eu.kanade.tachiyomi.network.interceptor.SiteCheckInterceptor;
import eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor;
import eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import okhttp3.Cookie;
import okhttp3.CookieJar;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;

public final class NetworkHelper {
    private static volatile String userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";
    private static final Map<String, Map<String, Cookie>> COOKIES = new ConcurrentHashMap<>();

    private static final CookieJar JAR = new CookieJar() {
        @Override public void saveFromResponse(HttpUrl url, List<Cookie> cookies) { store(cookies); }
        @Override public List<Cookie> loadForRequest(HttpUrl url) {
            long now = System.currentTimeMillis();
            List<Cookie> matching = new ArrayList<>();
            for (Map<String, Cookie> domain : COOKIES.values())
                for (Cookie cookie : domain.values())
                    if (cookie.expiresAt() > now && cookie.matches(url)) matching.add(cookie);
            return matching;
        }
    };

    private final OkHttpClient client = new OkHttpClient.Builder()
        .cookieJar(JAR)
        .connectTimeout(15, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS)
        .callTimeout(60, TimeUnit.SECONDS)
        .addInterceptor(new UncaughtExceptionInterceptor())
        .addInterceptor(chain -> { ExtensionSandbox.checkRequest(chain.request().url().host()); return chain.proceed(chain.request()); })
        .addNetworkInterceptor(chain -> { ExtensionSandbox.checkRequest(chain.request().url().host()); return chain.proceed(chain.request()); })
        .addInterceptor(new UserAgentInterceptor(NetworkHelper::currentUserAgent))
        .addInterceptor(new CloudflareInterceptor(ignored -> kotlin.Unit.INSTANCE))
        .addInterceptor(new OwnNameInterceptor(false))
        .addNetworkInterceptor(new OwnNameInterceptor(true))
        .addNetworkInterceptor(new SiteCheckInterceptor())
        .build();

    public OkHttpClient getClient() { return client; }
    public OkHttpClient getCloudflareClient() { return client; }
    public String defaultUserAgentProvider() { return userAgent; }
    public CookieJar getCookieJar() { return JAR; }

    public static CookieJar jar() { return JAR; }

    public static void receiveCookies(List<?> received) {
        if (received != null) for (Object item : received)
            if (item instanceof List<?> pair && pair.size() == 2) seedCookies((String) pair.get(0), List.of((String) pair.get(1)));
    }

    public static String currentUserAgent() { return userAgent; }
    public static void setUserAgent(String value) { if (value != null && !value.isBlank()) userAgent = value; }

    public static void seedCookies(String url, List<String> headers) {
        HttpUrl parsed = HttpUrl.parse(url);
        if (parsed == null) return;
        List<Cookie> cookies = new ArrayList<>();
        for (String header : headers) {
            Cookie cookie = Cookie.parse(parsed, header);
            if (cookie != null) cookies.add(cookie);
        }
        store(cookies);
    }

    public static String cookies(String url) {
        HttpUrl parsed = HttpUrl.parse(url);
        if (parsed == null) return null;
        List<String> pairs = new ArrayList<>();
        for (Cookie cookie : JAR.loadForRequest(parsed)) pairs.add(cookie.name() + "=" + cookie.value());
        return pairs.isEmpty() ? null : String.join("; ", pairs);
    }

    private static void store(List<Cookie> cookies) {
        for (Cookie cookie : cookies)
            COOKIES.computeIfAbsent(cookie.domain(), ignored -> new ConcurrentHashMap<>())
                .put(cookie.name() + "\n" + cookie.path(), cookie);
    }

    public void close() {
        client.connectionPool().evictAll();
        client.dispatcher().executorService().shutdownNow();
    }
}
