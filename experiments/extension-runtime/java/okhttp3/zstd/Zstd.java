package okhttp3.zstd;

import okhttp3.CompressionInterceptor;
import okio.BufferedSource;
import okio.Source;

public final class Zstd implements CompressionInterceptor.DecompressionAlgorithm {
    public static final Zstd INSTANCE = new Zstd();

    private Zstd() {}

    @Override public String getEncoding() { return "x-honbako-unsupported"; }

    @Override public Source decompress(BufferedSource compressedSource) {
        throw new UnsupportedOperationException("zstd is not available on this device");
    }
}
