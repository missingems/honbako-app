package com.missingems.honbako.runtime;

import android.os.Looper;
import java.util.concurrent.CountDownLatch;

public final class AndroidMain {
    private static boolean started;

    private AndroidMain() {}

    private static final String NO_BROWSER = "This extension needs a web browser";
    public static IllegalStateException noBrowser() { return new IllegalStateException(NO_BROWSER); }
    static boolean isNoBrowser(Throwable error) {
        int depth = 0;
        for (Throwable cause = error; cause != null && depth++ < 32; cause = cause.getCause())
            if (cause instanceof IllegalStateException && NO_BROWSER.equals(cause.getMessage())) return true;
        return false;
    }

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
        thread.setContextClassLoader(AndroidMain.class.getClassLoader());
        thread.start();
        try { running.await(); } catch (InterruptedException stopped) { Thread.currentThread().interrupt(); }
        android.webkit.WebView.setProviderFactory(BlankPage::provider);
    }
}
