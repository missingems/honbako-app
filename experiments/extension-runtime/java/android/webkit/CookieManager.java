package android.webkit;

import eu.kanade.tachiyomi.network.NetworkHelper;

public final class CookieManager {
    private static final CookieManager INSTANCE = new CookieManager();

    private CookieManager() {}

    public static CookieManager getInstance() { return INSTANCE; }
    public void setCookie(String url, String value) { NetworkHelper.seedCookies(url, java.util.List.of(value)); }
    public String getCookie(String url) { return NetworkHelper.cookies(url); }
    public boolean acceptCookie() { return true; }
    public void setAcceptCookie(boolean accept) {}
    public void flush() {}
}
