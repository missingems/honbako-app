package com.missingems.honbako.runtime;

import android.os.Looper;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;

final class AppPages {
    private static final Set<AutoCloseable> OPEN = ConcurrentHashMap.newKeySet();
    private static final int MAX_OPEN = 8;
    private static boolean started;
    private static volatile String check;

    private AppPages() {}

    static void askedForPerson(String address) { check = address; }
    static String check() { return check; }
    static void forgetCheck() { check = null; }

    static boolean working() { return !OPEN.isEmpty(); }
    static void opened(AutoCloseable page) {
        OPEN.add(page);
        if (OPEN.size() <= MAX_OPEN) return;
        try { page.close(); } catch (Exception ignored) {}
        throw new IllegalStateException("Too many web pages open");
    }
    static void closed(AutoCloseable page) { OPEN.remove(page); }
    static void closeAll() { for (AutoCloseable page : OPEN) try { page.close(); } catch (Exception ignored) {} }

    static synchronized void start() {
        if (started) return;
        started = true;
        CountDownLatch running = new CountDownLatch(1);
        Thread thread = new Thread(null, () -> {
            try { Looper.prepareMainLooper(); } finally { running.countDown(); }
            while (true) try { Looper.loop(); } catch (Throwable failure) {
                if (Boolean.getBoolean("honbako.bridge.trace")) failure.printStackTrace();
            }
        }, "honbako-android-main", 4L * 1024 * 1024);
        thread.setDaemon(true);
        thread.setContextClassLoader(AppPages.class.getClassLoader());
        thread.start();
        try { running.await(); } catch (InterruptedException stopped) { Thread.currentThread().interrupt(); }
        android.webkit.WebView.setProviderFactory(view -> new AppWebView(view).provider);
    }
}
