package eu.kanade.tachiyomi.network.interceptor;

import java.io.IOException;
import kotlin.Unit;
import kotlin.jvm.functions.Function1;
import okhttp3.Interceptor;
import okhttp3.Response;

public final class CloudflareInterceptor implements Interceptor {
    public static final String MARKER = "HonbakoCloudflareChallenge:";

    public CloudflareInterceptor(Function1<? super String, Unit> ignored) {}

    @Override public Response intercept(Chain chain) throws IOException {
        Response response = chain.proceed(chain.request());
        if (isChallenge(response)) {
            String url = chain.request().url().toString();
            response.close();
            throw new IOException(MARKER + url);
        }
        return response;
    }

    static boolean isChallenge(Response response) throws IOException {
        if (response.code() != 403 && response.code() != 503) return false;
        if ("challenge".equalsIgnoreCase(response.header("cf-mitigated"))) return true;
        if (!response.header("Server", "").toLowerCase().startsWith("cloudflare")) return false;
        String body = response.peekBody(256 * 1024).string();
        return body.contains("challenge-platform") || body.contains("cf-chl");
    }
}
