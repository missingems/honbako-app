package com.missingems.honbako.runtime;

import com.fasterxml.jackson.core.StreamReadConstraints;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.util.LinkedHashMap;
import java.util.Map;

final class AppHost {
    private static volatile boolean ready;
    private static final int MAX_TEXT = 8 * 1024 * 1024;
    private static final ObjectMapper JSON = new ObjectMapper();
    static {
        JSON.getFactory().setStreamReadConstraints(StreamReadConstraints.builder()
            .maxNestingDepth(64).maxStringLength(MAX_TEXT).maxDocumentLength(2L * MAX_TEXT).build());
    }

    private AppHost() {}

    static void ready() { ready = true; }
    static boolean isReady() { return ready; }

    private static native String answer(String request);
    private static native int[] pixels(byte[] picture, int sample);
    private static native byte[] picture(int[] pixels, int offset, int width, int height, boolean opaque, int format, int quality);

    static Map<String, Object> ask(String operation, Object... fields) throws IOException {
        if (!ready) throw AndroidMain.noBrowser();
        Map<String, Object> request = new LinkedHashMap<>();
        request.put("op", operation);
        for (int i = 0; i < fields.length; i += 2) if (fields[i + 1] != null) request.put((String) fields[i], fields[i + 1]);
        String text = JSON.writeValueAsString(request);
        if (text.length() > MAX_TEXT) throw new IOException("The script or page is too long");
        String reply = answer(text);
        if (reply == null) throw new IOException("The app didn't answer");
        Map<String, Object> result = JSON.readValue(reply, new TypeReference<Map<String, Object>>(){});
        if (result.get("error") instanceof String error) throw new IOException(error);
        return result;
    }

    static int[] read(byte[] picture, int sample) { return ready ? pixels(picture, sample) : null; }
    static byte[] write(int[] pixels, int offset, int width, int height, boolean opaque, int format, int quality) {
        return ready ? picture(pixels, offset, width, height, opaque, format, quality) : null;
    }
}
