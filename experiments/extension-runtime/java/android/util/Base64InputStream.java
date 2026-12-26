package android.util;

import java.io.FilterInputStream;
import java.io.InputStream;
import java.util.Base64;

public class Base64InputStream extends FilterInputStream {
    private static final int URL_SAFE = 8;

    public Base64InputStream(InputStream in, int flags) { super(decoder(flags).wrap(in)); }
    public Base64InputStream(InputStream in, int flags, boolean encode) {
        this(in, flags);
        if (encode) throw new UnsupportedOperationException("Encoding while reading is not supported");
    }

    private static Base64.Decoder decoder(int flags) {
        return (flags & URL_SAFE) != 0 ? Base64.getUrlDecoder() : Base64.getMimeDecoder();
    }
}
