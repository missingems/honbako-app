package android.graphics;

import com.missingems.honbako.runtime.Pictures;
import java.io.IOException;
import java.io.OutputStream;
import java.util.Arrays;

public final class Bitmap {
    public enum Config { ALPHA_8, RGB_565, ARGB_4444, ARGB_8888, RGBA_F16, HARDWARE, RGBA_1010102 }
    public enum CompressFormat { JPEG, PNG, WEBP, WEBP_LOSSY, WEBP_LOSSLESS }

    int[] pixels;
    final int start, width, height;
    boolean opaque;
    private Config config;

    Bitmap(int[] pixels, int start, int width, int height, boolean opaque, Config config) {
        this.pixels = pixels; this.start = start; this.width = width; this.height = height;
        this.opaque = opaque; this.config = config == null ? Config.ARGB_8888 : config;
    }

    static Bitmap of(int[] read) {
        return read == null ? null : new Bitmap(read, Pictures.HEADER, read[0], read[1], read[2] == 1, Config.ARGB_8888);
    }

    private static void check(int width, int height) {
        if (width <= 0 || height <= 0) throw new IllegalArgumentException("width and height must be > 0");
        if ((long) width * height > Pictures.MAX_PIXELS) throw new IllegalArgumentException("Picture too large: " + width + " by " + height);
    }

    public static Bitmap createBitmap(int width, int height, Config config) {
        check(width, height);
        Bitmap made = new Bitmap(new int[width * height], 0, width, height, false, config);
        if (config == Config.RGB_565) made.eraseColor(0xff000000);
        return made;
    }
    public static Bitmap createBitmap(int width, int height, Config config, boolean hasAlpha) { return createBitmap(width, height, config); }
    public static Bitmap createBitmap(int[] colors, int width, int height, Config config) {
        check(width, height);
        return new Bitmap(Arrays.copyOf(colors, width * height), 0, width, height, false, config);
    }
    public static Bitmap createBitmap(Bitmap source) { return source.copy(source.config, true); }
    public static Bitmap createBitmap(Bitmap source, int x, int y, int width, int height) {
        check(width, height);
        source.checkArea(x, y, width, height);
        int[] copy = new int[width * height];
        for (int row = 0; row < height; row++) System.arraycopy(source.pixels, source.at(x, y + row), copy, row * width, width);
        return new Bitmap(copy, 0, width, height, source.opaque, source.config);
    }
    public static Bitmap createScaledBitmap(Bitmap source, int width, int height, boolean filter) {
        if (width == source.width && height == source.height) return source;
        Bitmap scaled = createBitmap(width, height, source.config);
        new Canvas(scaled).drawBitmap(source, null, new Rect(0, 0, width, height), null);
        return scaled;
    }

    int at(int x, int y) { return start + y * width + x; }
    private void usable() { if (pixels == null) throw new IllegalStateException("Can't use a recycled bitmap"); }
    private void checkArea(int x, int y, int w, int h) {
        usable();
        if (x < 0 || y < 0 || w < 0 || h < 0 || x + w > width || y + h > height) throw new IllegalArgumentException("Outside the bitmap");
    }

    public int getWidth() { return width; }
    public int getHeight() { return height; }
    public Config getConfig() { return config; }
    public boolean hasAlpha() { return !opaque; }
    public void setHasAlpha(boolean alpha) {}
    public boolean isMutable() { return true; }
    public boolean isRecycled() { return pixels == null; }
    public void recycle() { pixels = null; }
    public int getRowBytes() { return width * 4; }
    public int getByteCount() { return width * height * 4; }
    public int getAllocationByteCount() { return getByteCount(); }
    public void setDensity(int density) {}
    public int getDensity() { return 0; }
    public void prepareToDraw() {}

    public Bitmap copy(Config config, boolean mutable) {
        usable();
        return new Bitmap(Arrays.copyOfRange(pixels, start, start + width * height), 0, width, height, opaque, config);
    }

    public int getPixel(int x, int y) { checkArea(x, y, 1, 1); return pixels[at(x, y)]; }
    public void setPixel(int x, int y, int color) {
        checkArea(x, y, 1, 1);
        pixels[at(x, y)] = color;
        if (color >>> 24 != 255) opaque = false;
    }
    public void getPixels(int[] into, int offset, int stride, int x, int y, int w, int h) {
        checkArea(x, y, w, h);
        for (int row = 0; row < h; row++) System.arraycopy(pixels, at(x, y + row), into, offset + row * stride, w);
    }
    public void setPixels(int[] from, int offset, int stride, int x, int y, int w, int h) {
        checkArea(x, y, w, h);
        for (int row = 0; row < h; row++) System.arraycopy(from, offset + row * stride, pixels, at(x, y + row), w);
        opaque = false;
    }
    public void eraseColor(int color) { usable(); Arrays.fill(pixels, start, start + width * height, color); opaque = color >>> 24 == 255; }

    public boolean compress(CompressFormat format, int quality, OutputStream stream) {
        usable();
        boolean png = format == CompressFormat.PNG || format == CompressFormat.WEBP_LOSSLESS;
        try { stream.write(Pictures.write(pixels, start, width, height, opaque, png, quality)); return true; }
        catch (IOException failed) { return false; }
    }
}
