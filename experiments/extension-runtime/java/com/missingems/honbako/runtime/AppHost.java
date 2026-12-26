package com.missingems.honbako.runtime;

final class AppHost {
    private static volatile boolean ready;

    private AppHost() {}

    static void ready() { ready = true; }
    static boolean isReady() { return ready; }

    private static native int[] pixels(byte[] picture, int sample);
    private static native byte[] picture(int[] pixels, int offset, int width, int height, boolean opaque, int format, int quality);

    static int[] read(byte[] picture, int sample) { return ready ? pixels(picture, sample) : null; }
    static byte[] write(int[] pixels, int offset, int width, int height, boolean opaque, int format, int quality) {
        return ready ? picture(pixels, offset, width, height, opaque, format, quality) : null;
    }
}
