package android.graphics;

import android.os.LocaleList;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

public class Paint {
    public enum Style { FILL, STROKE, FILL_AND_STROKE }
    public enum Join { MITER, ROUND, BEVEL }
    public enum Cap { BUTT, ROUND, SQUARE }
    public enum Align { LEFT, CENTER, RIGHT }

    public static class FontMetrics { public float top, ascent, descent, bottom, leading; }
    public static class FontMetricsInt {
        public int top, ascent, descent, bottom, leading;
        public void set(FontMetricsInt other) { top = other.top; ascent = other.ascent; descent = other.descent; bottom = other.bottom; leading = other.leading; }
        public void set(FontMetrics other) {
            top = (int) Math.floor(other.top); ascent = Math.round(other.ascent); descent = Math.round(other.descent);
            bottom = (int) Math.ceil(other.bottom); leading = Math.round(other.leading);
        }
        @Override public String toString() { return "FontMetricsInt: top=" + top + " ascent=" + ascent + " descent=" + descent + " bottom=" + bottom + " leading=" + leading; }
    }

    public static final int ANTI_ALIAS_FLAG = 1, FILTER_BITMAP_FLAG = 2, DITHER_FLAG = 4, UNDERLINE_TEXT_FLAG = 8, STRIKE_THRU_TEXT_FLAG = 16,
        FAKE_BOLD_TEXT_FLAG = 32, LINEAR_TEXT_FLAG = 64, SUBPIXEL_TEXT_FLAG = 128, EMBEDDED_BITMAP_TEXT_FLAG = 1024;

    private int flags, color, hinting, bidi, shadowColor;
    private Style style; private Join join; private Cap cap; private Align align;
    private float strokeWidth, miter, textSize, scaleX, skewX, letterSpacing, wordSpacing, shadowRadius, shadowX, shadowY;
    private boolean elegant;
    private Typeface typeface; private Shader shader; private ColorFilter filter; private Xfermode mode; private BlendMode blend;
    private PathEffect effect; private MaskFilter mask;
    private LocaleList locales; private String features, variations;

    public Paint() { this(0); }
    public Paint(int flags) { reset(); this.flags = flags | FILTER_BITMAP_FLAG | EMBEDDED_BITMAP_TEXT_FLAG; }
    public Paint(Paint other) { reset(); set(other); }

    public void reset() {
        flags = FILTER_BITMAP_FLAG | EMBEDDED_BITMAP_TEXT_FLAG; color = 0xff000000; hinting = 1; bidi = 2; shadowColor = 0;
        style = Style.FILL; join = Join.MITER; cap = Cap.BUTT; align = Align.LEFT;
        strokeWidth = 0; miter = 4; textSize = 12; scaleX = 1; skewX = letterSpacing = wordSpacing = shadowRadius = shadowX = shadowY = 0;
        elegant = false; typeface = null; shader = null; filter = null; mode = null; blend = null; effect = null; mask = null;
        locales = null; features = variations = null;
    }
    public void set(Paint o) {
        if (o == this) return;
        flags = o.flags; color = o.color; hinting = o.hinting; bidi = o.bidi; shadowColor = o.shadowColor;
        style = o.style; join = o.join; cap = o.cap; align = o.align;
        strokeWidth = o.strokeWidth; miter = o.miter; textSize = o.textSize; scaleX = o.scaleX; skewX = o.skewX; letterSpacing = o.letterSpacing;
        wordSpacing = o.wordSpacing; shadowRadius = o.shadowRadius; shadowX = o.shadowX; shadowY = o.shadowY;
        elegant = o.elegant; typeface = o.typeface; shader = o.shader; filter = o.filter; mode = o.mode; blend = o.blend; effect = o.effect; mask = o.mask;
        locales = o.locales; features = o.features; variations = o.variations;
    }

    public int getFlags() { return flags; }
    public void setFlags(int value) { flags = value; }
    private boolean is(int flag) { return (flags & flag) != 0; }
    private void put(int flag, boolean on) { flags = on ? flags | flag : flags & ~flag; }
    public final boolean isAntiAlias() { return is(ANTI_ALIAS_FLAG); }
    public void setAntiAlias(boolean on) { put(ANTI_ALIAS_FLAG, on); }
    public final boolean isFilterBitmap() { return is(FILTER_BITMAP_FLAG); }
    public void setFilterBitmap(boolean on) { put(FILTER_BITMAP_FLAG, on); }
    public final boolean isDither() { return is(DITHER_FLAG); }
    public void setDither(boolean on) { put(DITHER_FLAG, on); }
    public final boolean isUnderlineText() { return is(UNDERLINE_TEXT_FLAG); }
    public void setUnderlineText(boolean on) { put(UNDERLINE_TEXT_FLAG, on); }
    public final boolean isStrikeThruText() { return is(STRIKE_THRU_TEXT_FLAG); }
    public void setStrikeThruText(boolean on) { put(STRIKE_THRU_TEXT_FLAG, on); }
    public final boolean isFakeBoldText() { return is(FAKE_BOLD_TEXT_FLAG); }
    public void setFakeBoldText(boolean on) { put(FAKE_BOLD_TEXT_FLAG, on); }
    public final boolean isLinearText() { return is(LINEAR_TEXT_FLAG); }
    public void setLinearText(boolean on) { put(LINEAR_TEXT_FLAG, on); }
    public final boolean isSubpixelText() { return is(SUBPIXEL_TEXT_FLAG); }
    public void setSubpixelText(boolean on) { put(SUBPIXEL_TEXT_FLAG, on); }
    public int getHinting() { return hinting; }
    public void setHinting(int value) { hinting = value; }
    public int getBidiFlags() { return bidi; }
    public void setBidiFlags(int value) { bidi = value; }

    public int getColor() { return color; }
    public void setColor(int value) { color = value; }
    public long getColorLong() { return Color.pack(color); }
    public void setColor(long value) { color = Color.toArgb(value); }
    public int getAlpha() { return color >>> 24; }
    public void setAlpha(int alpha) { color = alpha << 24 | color & 0xffffff; }
    public void setARGB(int alpha, int red, int green, int blue) { color = alpha << 24 | red << 16 | green << 8 | blue; }

    public Style getStyle() { return style; }
    public void setStyle(Style value) { style = value; }
    public float getStrokeWidth() { return strokeWidth; }
    public void setStrokeWidth(float value) { strokeWidth = value; }
    public float getStrokeMiter() { return miter; }
    public void setStrokeMiter(float value) { miter = value; }
    public Join getStrokeJoin() { return join; }
    public void setStrokeJoin(Join value) { join = value; }
    public Cap getStrokeCap() { return cap; }
    public void setStrokeCap(Cap value) { cap = value; }

    public Shader getShader() { return shader; }
    public Shader setShader(Shader value) { return shader = value; }
    public ColorFilter getColorFilter() { return filter; }
    public ColorFilter setColorFilter(ColorFilter value) { return filter = value; }
    public Xfermode getXfermode() { return mode; }
    public Xfermode setXfermode(Xfermode value) { return mode = value; }
    public BlendMode getBlendMode() { return blend; }
    public void setBlendMode(BlendMode value) { blend = value; }
    public PathEffect getPathEffect() { return effect; }
    public PathEffect setPathEffect(PathEffect value) { return effect = value; }
    public MaskFilter getMaskFilter() { return mask; }
    public MaskFilter setMaskFilter(MaskFilter value) { return mask = value; }
    public void setShadowLayer(float radius, float x, float y, int color) { shadowRadius = radius; shadowX = x; shadowY = y; shadowColor = color; }
    public void clearShadowLayer() { setShadowLayer(0, 0, 0, 0); }
    public boolean hasShadowLayer() { return shadowRadius > 0; }
    public float getShadowLayerRadius() { return shadowRadius; }
    public float getShadowLayerDx() { return shadowX; }
    public float getShadowLayerDy() { return shadowY; }
    public int getShadowLayerColor() { return shadowColor; }

    public Typeface getTypeface() { return typeface; }
    public Typeface setTypeface(Typeface value) { return typeface = value; }
    public Align getTextAlign() { return align; }
    public void setTextAlign(Align value) { align = value; }
    public float getTextSize() { return textSize; }
    public void setTextSize(float value) { if (value >= 0) textSize = value; }
    public float getTextScaleX() { return scaleX; }
    public void setTextScaleX(float value) { scaleX = value; }
    public float getTextSkewX() { return skewX; }
    public void setTextSkewX(float value) { skewX = value; }
    public float getLetterSpacing() { return letterSpacing; }
    public void setLetterSpacing(float value) { letterSpacing = value; }
    public float getWordSpacing() { return wordSpacing; }
    public void setWordSpacing(float value) { wordSpacing = value; }
    public boolean isElegantTextHeight() { return elegant; }
    public void setElegantTextHeight(boolean value) { elegant = value; }
    public LocaleList getTextLocales() { return locales == null ? LocaleList.getDefault() : locales; }
    public void setTextLocales(LocaleList value) { locales = value; }
    public Locale getTextLocale() { return getTextLocales().get(0); }
    public void setTextLocale(Locale value) { locales = new LocaleList(value); }
    public String getFontFeatureSettings() { return features; }
    public void setFontFeatureSettings(String value) { features = value; }
    public String getFontVariationSettings() { return variations; }
    public boolean setFontVariationSettings(String value) { variations = value; return true; }

    private FontFile font() { return (typeface == null ? Typeface.DEFAULT : typeface).font(); }

    public FontMetrics getFontMetrics() { FontMetrics made = new FontMetrics(); getFontMetrics(made); return made; }
    public float getFontMetrics(FontMetrics into) {
        FontFile font = font();
        float unit = textSize / font.unitsPerEm, ascent = -font.ascent * unit, descent = -font.descent * unit, leading = font.leading * unit;
        if (into != null) {
            into.ascent = ascent; into.descent = descent; into.leading = leading;
            into.top = Math.min(ascent, -font.top * unit); into.bottom = Math.max(descent, -font.bottom * unit);
        }
        return descent - ascent + leading;
    }
    public FontMetricsInt getFontMetricsInt() { FontMetricsInt made = new FontMetricsInt(); getFontMetricsInt(made); return made; }
    public int getFontMetricsInt(FontMetricsInt into) {
        FontMetrics exact = new FontMetrics();
        int height = Math.round(getFontMetrics(exact));
        if (into != null) into.set(exact);
        return height;
    }
    public float getFontSpacing() { return getFontMetrics(null); }
    public float ascent() { return getFontMetrics().ascent; }
    public float descent() { return getFontMetrics().descent; }
    public float getUnderlineThickness() { return Math.max(1, textSize / 18); }
    public float getUnderlinePosition() { return textSize / 9; }
    public float getStrikeThruThickness() { return getUnderlineThickness(); }
    public float getStrikeThruPosition() { return -textSize * 0.28f; }

    private static boolean unseen(int character) {
        return character < 0x20 || character >= 0x200b && character <= 0x200f || character >= 0x202a && character <= 0x202e
            || character == 0x2060 || character == 0xfeff || character >= 0xfe00 && character <= 0xfe0f;
    }

    double set(String text, List<double[]> into) {
        FontFile font = font();
        double unit = textSize / font.unitsPerEm, pen = 0;
        for (int i = 0, character; i < text.length(); i += Character.charCount(character)) {
            character = text.codePointAt(i);
            if (unseen(character)) continue;
            int glyph = font.glyph(character);
            if (into != null) for (double[] line : font.outline(glyph)) {
                double[] placed = new double[line.length];
                for (int k = 0; k < line.length; k += 2) {
                    double x = line[k] * unit, y = -line[k + 1] * unit;
                    placed[k] = pen + (x + skewX * y) * scaleX; placed[k + 1] = y;
                }
                into.add(placed);
            }
            pen += (font.advance(glyph) * unit + letterSpacing * textSize) * scaleX + (character == ' ' ? wordSpacing : 0);
        }
        return pen;
    }

    public float measureText(String text) {
        if (text == null) throw new IllegalArgumentException("text cannot be null");
        return (float) set(text, null);
    }
    public float measureText(String text, int start, int end) { return measureText(text.substring(start, end)); }
    public float measureText(CharSequence text, int start, int end) { return measureText(text.subSequence(start, end).toString()); }
    public float measureText(char[] text, int index, int count) { return measureText(new String(text, index, count)); }
    public int getTextWidths(String text, float[] into) {
        for (int i = 0, step; i < text.length(); i += step) {
            step = Character.charCount(text.codePointAt(i));
            into[i] = measureText(text, i, i + step);
            if (step == 2) into[i + 1] = 0;
        }
        return text.length();
    }
    public int breakText(String text, boolean forwards, float room, float[] measured) {
        float width = 0;
        int count = 0;
        while (count < text.length()) {
            int at = forwards ? text.codePointAt(count) : text.codePointBefore(text.length() - count), step = Character.charCount(at);
            float next = width + measureText(new String(Character.toChars(at)));
            if (next > room) break;
            width = next; count += step;
        }
        if (measured != null && measured.length > 0) measured[0] = width;
        return count;
    }
    public void getTextBounds(String text, int start, int end, Rect into) {
        List<double[]> lines = new ArrayList<>();
        set(text.substring(start, end), lines);
        double left = Double.MAX_VALUE, top = Double.MAX_VALUE, right = -Double.MAX_VALUE, bottom = -Double.MAX_VALUE;
        for (double[] line : lines) for (int i = 0; i < line.length; i += 2) {
            left = Math.min(left, line[i]); right = Math.max(right, line[i]); top = Math.min(top, line[i + 1]); bottom = Math.max(bottom, line[i + 1]);
        }
        if (lines.isEmpty()) into.setEmpty();
        else into.set((int) Math.floor(left), (int) Math.floor(top), (int) Math.ceil(right), (int) Math.ceil(bottom));
    }
    public void getTextBounds(char[] text, int index, int count, Rect into) { getTextBounds(new String(text, index, count), 0, count, into); }
    public boolean hasGlyph(String text) {
        return typeface != null && typeface.hasLetters() && !text.isEmpty() && text.codePoints().allMatch(c -> unseen(c) || typeface.font().glyph(c) != 0);
    }
}
