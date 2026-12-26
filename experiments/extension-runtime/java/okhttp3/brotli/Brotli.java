package okhttp3.brotli;

import okhttp3.CompressionInterceptor;
import okio.BufferedSource;
import okio.Source;

public final class Brotli implements CompressionInterceptor.DecompressionAlgorithm {
    public static final Brotli INSTANCE = new Brotli();

    private Brotli() {}

    @Override public String getEncoding() { return "x-honbako-unsupported"; }

    @Override public Source decompress(BufferedSource compressedSource) {
        throw new UnsupportedOperationException("brotli is not available on this device");
    }
}
