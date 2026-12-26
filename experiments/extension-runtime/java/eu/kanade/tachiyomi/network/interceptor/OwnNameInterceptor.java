package eu.kanade.tachiyomi.network.interceptor;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import okhttp3.HttpUrl;
import okhttp3.Interceptor;
import okhttp3.Request;
import okhttp3.Response;

public final class OwnNameInterceptor implements Interceptor {
    private static final String MARK = "Honbako-Own-Name";
    private static final Set<String> HOSTS = ConcurrentHashMap.newKeySet();
    private static volatile String name = "Honbako";
    private final boolean nextToNetwork;

    public OwnNameInterceptor(boolean nextToNetwork) { this.nextToNetwork = nextToNetwork; }

    public static void setName(String value) { if (value != null && !value.isBlank()) name = value; }

    @Override public Response intercept(Chain chain) throws IOException {
        Request request = chain.request();
        String host = request.url().host();
        if (nextToNetwork) {
            Response response = chain.proceed(HOSTS.contains(host) ? named(request) : request);
            if (!response.isRedirect() || !asksForBrowser(request.url(), response.header("Location"))) return response;
            HOSTS.add(host);
            return response.newBuilder().removeHeader("Location").header(MARK, host).build();
        }
        Response response = chain.proceed(request);
        if (response.header(MARK) == null || name.equals(response.request().header("User-Agent"))) return response;
        response.close();
        return chain.proceed(request);
    }

    private static Request named(Request request) { return request.newBuilder().header("User-Agent", name).build(); }

    static boolean asksForBrowser(HttpUrl url, String location) {
        HttpUrl place = location == null ? null : url.resolve(location);
        if (place == null || !"challenge".equals(place.pathSegments().get(place.pathSize() - 1))) return false;
        String back = place.queryParameter("src");
        if (back == null) return false;
        try {
            byte[] plain = Base64.getDecoder().decode(back.replace('-', '+').replace('_', '/').replace(' ', '+').replace("=", ""));
            HttpUrl wanted = HttpUrl.parse(new String(plain, StandardCharsets.UTF_8));
            return wanted != null && wanted.host().equals(url.host());
        } catch (IllegalArgumentException notEncoded) { return false; }
    }
}
