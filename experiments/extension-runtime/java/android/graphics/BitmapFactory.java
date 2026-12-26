package android.graphics;

import com.missingems.honbako.runtime.Pictures;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.Arrays;

public class BitmapFactory {
    public static class Options {
        public Bitmap inBitmap;
        public boolean inMutable, inJustDecodeBounds, inPremultiplied = true, inDither, inScaled = true, inPurgeable, inInputShareable, inPreferQualityOverSpeed, mCancel;
        public int inSampleSize, inDensity, inTargetDensity, inScreenDensity, outWidth, outHeight;
        public Bitmap.Config inPreferredConfig = Bitmap.Config.ARGB_8888, outConfig;
        public ColorSpace inPreferredColorSpace, outColorSpace;
        public String outMimeType;
        public byte[] inTempStorage;
        public void requestCancelDecode() { mCancel = true; }
    }

    private static final int MAX_FILE = 32 * 1024 * 1024;

    public static Bitmap decodeStream(InputStream input) { return decodeStream(input, null, null); }
    public static Bitmap decodeStream(InputStream input, Rect padding, Options options) {
        if (input == null) return null;
        try { byte[] data = input.readNBytes(MAX_FILE + 1); return data.length > MAX_FILE ? null : decode(data, options); }
        catch (IOException unreadable) { return null; }
    }
    public static Bitmap decodeByteArray(byte[] data, int offset, int length) { return decodeByteArray(data, offset, length, null); }
    public static Bitmap decodeByteArray(byte[] data, int offset, int length, Options options) {
        return decode(offset == 0 && length == data.length ? data : Arrays.copyOfRange(data, offset, offset + length), options);
    }
    public static Bitmap decodeFile(String path) { return decodeFile(path, null); }
    public static Bitmap decodeFile(String path, Options options) {
        try (InputStream file = new FileInputStream(path)) { return decodeStream(file, null, options); }
        catch (IOException unreadable) { return null; }
    }

    private static Bitmap decode(byte[] data, Options options) {
        boolean bounds = options != null && options.inJustDecodeBounds;
        int[] read = Pictures.read(data, bounds ? 0 : options == null ? 1 : Math.max(1, options.inSampleSize));
        if (options != null) {
            options.outWidth = read == null ? -1 : read[0]; options.outHeight = read == null ? -1 : read[1];
            options.outMimeType = kind(data); options.outConfig = Bitmap.Config.ARGB_8888;
        }
        return bounds ? null : Bitmap.of(read);
    }

    private static String kind(byte[] data) {
        if (data.length < 12) return null;
        if (data[0] == (byte) 0xff && data[1] == (byte) 0xd8) return "image/jpeg";
        if (data[0] == (byte) 0x89 && data[1] == 'P') return "image/png";
        if (data[0] == 'G' && data[1] == 'I') return "image/gif";
        if (data[8] == 'W' && data[9] == 'E') return "image/webp";
        return data[4] == 'f' && data[5] == 't' ? "image/avif" : null;
    }
}
