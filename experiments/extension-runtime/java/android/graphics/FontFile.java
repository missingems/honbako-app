package android.graphics;

import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

final class FontFile {
    static final int MAX_BYTES = 32 * 1024 * 1024;
    private static final int MAX_PARTS = 64, MAX_POINTS = 20_000, MAX_DEPTH = 5;

    private final ByteBuffer data;
    private final Map<String, Integer> tables = new HashMap<>();
    private final int glyf, loca, hmtx, map, mapFormat, wideMetrics, glyphs;
    private final boolean longOffsets;
    final int unitsPerEm, ascent, descent, leading, top, bottom;
    private final Map<Integer, List<double[]>> outlines = new HashMap<>();
    private int parts, points;

    FontFile(byte[] file) {
        try {
            data = ByteBuffer.wrap(file);
            int start = data.getInt(0) == 0x74746366 ? data.getInt(12) : 0;
            int kind = data.getInt(start);
            if (kind != 0x00010000 && kind != 0x74727565) throw new IllegalArgumentException("Not a TrueType font");
            for (int i = 0, count = u16(start + 4); i < count; i++) {
                int entry = start + 12 + i * 16;
                tables.put(new String(new char[]{(char) u8(entry), (char) u8(entry + 1), (char) u8(entry + 2), (char) u8(entry + 3)}), data.getInt(entry + 8));
            }
            int head = table("head"), hhea = table("hhea");
            glyf = table("glyf"); loca = table("loca"); hmtx = table("hmtx");
            unitsPerEm = u16(head + 18); longOffsets = u16(head + 50) != 0;
            top = data.getShort(head + 42); bottom = data.getShort(head + 38);
            ascent = data.getShort(hhea + 4); descent = data.getShort(hhea + 6); leading = data.getShort(hhea + 8);
            wideMetrics = u16(hhea + 34); glyphs = u16(table("maxp") + 4);
            if (unitsPerEm == 0 || wideMetrics == 0) throw new IllegalArgumentException("Unreadable font");
            int cmap = table("cmap"), best = 0, bestRank = 0;
            for (int i = 0, count = u16(cmap + 2); i < count; i++) {
                int platform = u16(cmap + 4 + i * 8), encoding = u16(cmap + 6 + i * 8), at = cmap + data.getInt(cmap + 8 + i * 8), format = u16(at);
                boolean unicode = platform == 0 || platform == 3 && (encoding == 1 || encoding == 10);
                int rank = !unicode ? 0 : format == 12 ? 2 : format == 4 ? 1 : 0;
                if (rank > bestRank) { best = at; bestRank = rank; }
            }
            if (bestRank == 0) throw new IllegalArgumentException("A font without letters");
            map = best; mapFormat = bestRank == 2 ? 12 : 4;
        } catch (IndexOutOfBoundsException cut) { throw new IllegalArgumentException("Unreadable font", cut); }
    }

    private int u8(int at) { return data.get(at) & 0xff; }
    private int u16(int at) { return data.getShort(at) & 0xffff; }
    private int table(String name) {
        Integer at = tables.get(name);
        if (at == null) throw new IllegalArgumentException("A font without " + name);
        return at;
    }

    int glyph(int character) {
        try {
            if (mapFormat == 12) {
                int low = 0, high = data.getInt(map + 12) - 1;
                while (low <= high) {
                    int middle = (low + high) >>> 1, group = map + 16 + middle * 12;
                    if (character < data.getInt(group)) high = middle - 1;
                    else if (character > data.getInt(group + 4)) low = middle + 1;
                    else return data.getInt(group + 8) + character - data.getInt(group);
                }
                return 0;
            }
            if (character > 0xffff) return 0;
            int twice = u16(map + 6), ends = map + 14, starts = ends + twice + 2, deltas = starts + twice, offsets = deltas + twice;
            for (int i = 0; i < twice; i += 2) {
                if (character > u16(ends + i)) continue;
                int first = u16(starts + i), offset = u16(offsets + i);
                if (character < first) return 0;
                if (offset == 0) return character + u16(deltas + i) & 0xffff;
                int found = u16(offsets + i + offset + (character - first) * 2);
                return found == 0 ? 0 : found + u16(deltas + i) & 0xffff;
            }
            return 0;
        } catch (IndexOutOfBoundsException cut) { return 0; }
    }

    int advance(int glyph) {
        try { return u16(hmtx + Math.min(Math.max(glyph, 0), wideMetrics - 1) * 4); } catch (IndexOutOfBoundsException cut) { return 0; }
    }

    synchronized List<double[]> outline(int glyph) {
        List<double[]> known = outlines.get(glyph);
        if (known != null) return known;
        List<double[]> made = new ArrayList<>();
        parts = points = 0;
        try { read(glyph, 0, made); } catch (IndexOutOfBoundsException cut) { made.clear(); }
        if (outlines.size() < 4096) outlines.put(glyph, made);
        return made;
    }

    private void read(int glyph, int depth, List<double[]> into) {
        if (glyph < 0 || glyph >= glyphs || depth > MAX_DEPTH || ++parts > MAX_PARTS) return;
        int from = longOffsets ? data.getInt(loca + glyph * 4) : u16(loca + glyph * 2) * 2;
        int to = longOffsets ? data.getInt(loca + glyph * 4 + 4) : u16(loca + glyph * 2 + 2) * 2;
        if (to <= from) return;
        int at = glyf + from, contours = data.getShort(at);
        at += 10;
        if (contours < 0) { compose(at, depth, into); return; }
        if (contours == 0) return;
        int count = u16(at + (contours - 1) * 2) + 1;
        if ((points += count) > MAX_POINTS) return;
        int ends = at;
        at += contours * 2;
        at += 2 + u16(at);
        int[] flags = new int[count], x = new int[count], y = new int[count];
        for (int i = 0; i < count; ) {
            int flag = u8(at++), repeat = (flag & 8) != 0 ? u8(at++) : 0;
            for (; repeat >= 0 && i < count; repeat--) flags[i++] = flag;
        }
        at = coordinates(at, flags, x, 2, 16);
        coordinates(at, flags, y, 4, 32);
        for (int i = 0, first = 0; i < contours; i++) {
            int last = u16(ends + i * 2);
            if (last >= count) return;
            if (last - first >= 2) into.add(flat(flags, x, y, first, last - first + 1));
            first = last + 1;
        }
    }

    private int coordinates(int at, int[] flags, int[] into, int small, int same) {
        int value = 0;
        for (int i = 0; i < flags.length; i++) {
            if ((flags[i] & small) != 0) { int step = u8(at++); value += (flags[i] & same) != 0 ? step : -step; }
            else if ((flags[i] & same) == 0) { value += data.getShort(at); at += 2; }
            into[i] = value;
        }
        return at;
    }

    private void compose(int at, int depth, List<double[]> into) {
        int flags;
        do {
            flags = u16(at);
            int glyph = u16(at + 2);
            at += 4;
            double dx = 0, dy = 0, a = 1, b = 0, c = 0, d = 1;
            boolean words = (flags & 1) != 0;
            if ((flags & 2) != 0) { dx = words ? data.getShort(at) : data.get(at); dy = words ? data.getShort(at + 2) : data.get(at + 1); }
            at += words ? 4 : 2;
            if ((flags & 8) != 0) { a = d = data.getShort(at) / 16384.0; at += 2; }
            else if ((flags & 0x40) != 0) { a = data.getShort(at) / 16384.0; d = data.getShort(at + 2) / 16384.0; at += 4; }
            else if ((flags & 0x80) != 0) {
                a = data.getShort(at) / 16384.0; b = data.getShort(at + 2) / 16384.0;
                c = data.getShort(at + 4) / 16384.0; d = data.getShort(at + 6) / 16384.0; at += 8;
            }
            List<double[]> part = new ArrayList<>();
            read(glyph, depth + 1, part);
            for (double[] line : part) {
                for (int i = 0; i < line.length; i += 2) {
                    double x = line[i], y = line[i + 1];
                    line[i] = a * x + c * y + dx; line[i + 1] = b * x + d * y + dy;
                }
                into.add(line);
            }
        } while ((flags & 0x20) != 0 && parts <= MAX_PARTS);
    }

    private static double[] flat(int[] flags, int[] x, int[] y, int first, int count) {
        double[] line = new double[count * 10 + 4];
        int length = 0, start = 0;
        while (start < count && (flags[first + start] & 1) == 0) start++;
        double px, py;
        if (start == count) { start = 0; px = (x[first] + x[first + count - 1]) / 2.0; py = (y[first] + y[first + count - 1]) / 2.0; start = -1; }
        else { px = x[first + start]; py = y[first + start]; }
        line[length++] = px; line[length++] = py;
        double startX = px, startY = py;
        boolean curved = false;
        double cx = 0, cy = 0;
        for (int step = 1; step <= count + 1; step++) {
            boolean closing = step == count + 1 || start >= 0 && step == count;
            int i = first + Math.floorMod(start + step, count);
            boolean on = closing || (flags[i] & 1) != 0;
            double nx = closing ? startX : x[i], ny = closing ? startY : y[i];
            if (curved) {
                double ex = on ? nx : (cx + nx) / 2, ey = on ? ny : (cy + ny) / 2;
                for (int part = 1; part <= 4; part++) {
                    double t = part / 4.0, u = 1 - t;
                    line[length++] = u * u * px + 2 * u * t * cx + t * t * ex; line[length++] = u * u * py + 2 * u * t * cy + t * t * ey;
                }
                px = ex; py = ey;
            } else if (on) { line[length++] = nx; line[length++] = ny; px = nx; py = ny; }
            curved = !on;
            if (curved) { cx = nx; cy = ny; }
            if (closing) break;
        }
        return java.util.Arrays.copyOf(line, length);
    }
}
