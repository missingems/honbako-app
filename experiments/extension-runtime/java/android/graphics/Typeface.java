package android.graphics;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;

public class Typeface {
    public static final int NORMAL = 0, BOLD = 1, ITALIC = 2, BOLD_ITALIC = 3;
    public static final Typeface DEFAULT = new Typeface(null, NORMAL), DEFAULT_BOLD = new Typeface(null, BOLD),
        SANS_SERIF = new Typeface(null, NORMAL), SERIF = new Typeface(null, NORMAL), MONOSPACE = new Typeface(null, NORMAL);

    private final FontFile font;
    private final int style;

    private Typeface(FontFile font, int style) { this.font = font; this.style = style; }

    FontFile font() {
        if (font == null) throw new UnsupportedOperationException("This extension writes text without a font of its own, which isn't available");
        return font;
    }
    boolean hasLetters() { return font != null; }

    public static Typeface createFromFile(String path) { return createFromFile(new File(path)); }
    public static Typeface createFromFile(File file) {
        try (InputStream input = new FileInputStream(file)) {
            byte[] data = input.readNBytes(FontFile.MAX_BYTES + 1);
            if (data.length > FontFile.MAX_BYTES) throw new RuntimeException("Font too large");
            return new Typeface(new FontFile(data), NORMAL);
        } catch (IOException unreadable) { throw new RuntimeException("Font asset not found " + file.getName(), unreadable); }
    }
    public static Typeface create(String family, int style) { return defaultFromStyle(style); }
    public static Typeface create(Typeface family, int style) { return family == null ? defaultFromStyle(style) : new Typeface(family.font, style & BOLD_ITALIC); }
    public static Typeface create(Typeface family, int weight, boolean italic) { return create(family, (weight >= 600 ? BOLD : NORMAL) | (italic ? ITALIC : NORMAL)); }
    public static Typeface defaultFromStyle(int style) { return (style & BOLD) != 0 ? DEFAULT_BOLD : DEFAULT; }

    public java.text.AttributedString createWithFallback(String text) { throw new UnsupportedOperationException("Breaking text into lines isn't available"); }

    public int getStyle() { return style; }
    public int getWeight() { return isBold() ? 700 : 400; }
    public final boolean isBold() { return (style & BOLD) != 0; }
    public final boolean isItalic() { return (style & ITALIC) != 0; }
}
