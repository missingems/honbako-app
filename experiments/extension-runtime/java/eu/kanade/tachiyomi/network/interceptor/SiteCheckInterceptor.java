package eu.kanade.tachiyomi.network.interceptor;

import java.io.IOException;
import okhttp3.Interceptor;
import okhttp3.Response;

public final class SiteCheckInterceptor implements Interceptor {
    @Override public Response intercept(Chain chain) throws IOException {
        Response response = chain.proceed(chain.request());
        if (!isCheck(response)) return response;
        response.close();
        String page = chain.request().header("Referer");
        if (page == null || !page.startsWith("https://")) page = chain.request().url().resolve("/").toString();
        throw new IOException(CloudflareInterceptor.MARKER + page);
    }

    static boolean isCheck(Response response) {
        String action = response.header("x-amzn-waf-action", "");
        return action.equalsIgnoreCase("challenge") || action.equalsIgnoreCase("captcha");
    }
}
