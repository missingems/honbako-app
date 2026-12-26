package libcore.net;

import java.io.ByteArrayOutputStream;
import java.nio.charset.Charset;

public final class UriCodec {
    private UriCodec() {}

    public static String decode(String text, boolean plusIsSpace, Charset charset, boolean strict) {
        StringBuilder decoded = new StringBuilder(text.length());
        ByteArrayOutputStream run = new ByteArrayOutputStream();
        int at = 0;
        while (at < text.length()) {
            char c = text.charAt(at);
            if (c != '%') {
                flush(run, decoded, charset);
                decoded.append(c == '+' && plusIsSpace ? ' ' : c);
                at++;
                continue;
            }
            int high = at + 1 < text.length() ? Character.digit(text.charAt(at + 1), 16) : -1;
            int low = at + 2 < text.length() ? Character.digit(text.charAt(at + 2), 16) : -1;
            if (high >= 0 && low >= 0) {
                run.write(high * 16 + low);
                at += 3;
            } else if (strict) {
                throw new IllegalArgumentException("Bad percent escape at " + at);
            } else {
                flush(run, decoded, charset);
                decoded.append('\ufffd');
                at++;
            }
        }
        flush(run, decoded, charset);
        return decoded.toString();
    }

    private static void flush(ByteArrayOutputStream run, StringBuilder decoded, Charset charset) {
        if (run.size() == 0) return;
        decoded.append(new String(run.toByteArray(), charset));
        run.reset();
    }
}
