package com.missingems.honbako.runtime;

import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;

public final class Pictures {
    public static final int MAX_PIXELS = 20_000_000;
    public static final int HEADER = 3;

    private Pictures() {}

    public static int[] read(byte[] data, int sample) {
        return AppHost.isReady() ? AppHost.read(data, sample) : Desktop.read(data, sample);
    }

    public static byte[] write(int[] pixels, int offset, int width, int height, boolean opaque, boolean png, int quality) throws IOException {
        byte[] file = AppHost.isReady() ? AppHost.write(pixels, offset, width, height, opaque, png ? 1 : 0, quality)
            : Desktop.write(pixels, offset, width, height, opaque, png, quality);
        if (file == null) throw new IOException("The picture couldn't be written");
        return file;
    }

    private static final class Desktop {
        static int[] read(byte[] data, int sample) {
            try {
                BufferedImage image = javax.imageio.ImageIO.read(new ByteArrayInputStream(data));
                if (image == null) return null;
                int step = Math.max(1, sample), width = Math.max(1, image.getWidth() / step), height = Math.max(1, image.getHeight() / step);
                boolean opaque = !image.getColorModel().hasAlpha();
                if (sample == 0) return new int[]{width, height, opaque ? 1 : 0};
                if ((long) width * height > MAX_PIXELS) return null;
                int[] result = new int[HEADER + width * height];
                result[0] = width; result[1] = height; result[2] = opaque ? 1 : 0;
                if (step == 1) image.getRGB(0, 0, width, height, result, HEADER, width);
                else for (int y = 0; y < height; y++) for (int x = 0; x < width; x++) result[HEADER + y * width + x] = image.getRGB(x * step, y * step);
                return result;
            } catch (IOException | RuntimeException unreadable) { return null; }
        }

        static byte[] write(int[] pixels, int offset, int width, int height, boolean opaque, boolean png, int quality) throws IOException {
            BufferedImage image = new BufferedImage(width, height, png && !opaque ? BufferedImage.TYPE_INT_ARGB : BufferedImage.TYPE_INT_RGB);
            image.setRGB(0, 0, width, height, pixels, offset, width);
            ByteArrayOutputStream file = new ByteArrayOutputStream();
            if (png) { javax.imageio.ImageIO.write(image, "png", file); return file.toByteArray(); }
            javax.imageio.ImageWriter writer = javax.imageio.ImageIO.getImageWritersByFormatName("jpeg").next();
            try (var output = javax.imageio.ImageIO.createImageOutputStream(file)) {
                writer.setOutput(output);
                var settings = writer.getDefaultWriteParam();
                settings.setCompressionMode(javax.imageio.ImageWriteParam.MODE_EXPLICIT);
                settings.setCompressionQuality(Math.max(0, Math.min(100, quality)) / 100f);
                writer.write(null, new javax.imageio.IIOImage(image, null, null), settings);
            } finally { writer.dispose(); }
            return file.toByteArray();
        }
    }
}
