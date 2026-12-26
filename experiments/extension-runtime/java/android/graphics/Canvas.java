package android.graphics;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

public final class Canvas {
    private Bitmap target;
    private double a = 1, b, c, d = 1, e, f;
    private final ArrayDeque<double[]> saved = new ArrayDeque<>();

    public Canvas() {}
    public Canvas(Bitmap bitmap) { target = bitmap; }
    public void setBitmap(Bitmap bitmap) { target = bitmap; a = d = 1; b = c = e = f = 0; saved.clear(); }
    public int getWidth() { return target == null ? 0 : target.width; }
    public int getHeight() { return target == null ? 0 : target.height; }

    public void drawBitmap(Bitmap bitmap, float left, float top, Paint paint) {
        draw(bitmap, 0, 0, bitmap.width, bitmap.height, left, top, left + bitmap.width, top + bitmap.height);
    }
    public void drawBitmap(Bitmap bitmap, Rect from, Rect to, Paint paint) {
        if (from == null) draw(bitmap, 0, 0, bitmap.width, bitmap.height, to.left, to.top, to.right, to.bottom);
        else draw(bitmap, from.left, from.top, from.right, from.bottom, to.left, to.top, to.right, to.bottom);
    }
    public void drawBitmap(Bitmap bitmap, Rect from, RectF to, Paint paint) {
        if (from == null) draw(bitmap, 0, 0, bitmap.width, bitmap.height, to.left, to.top, to.right, to.bottom);
        else draw(bitmap, from.left, from.top, from.right, from.bottom, to.left, to.top, to.right, to.bottom);
    }

    private void draw(Bitmap source, int left, int top, int right, int bottom, double toLeft, double toTop, double toRight, double toBottom) {
        if (source.pixels == null || target.pixels == null) throw new IllegalStateException("Can't use a recycled bitmap");
        if (right <= left || bottom <= top || toRight <= toLeft || toBottom <= toTop) return;
        double sx = (toRight - toLeft) / (right - left), sy = (toBottom - toTop) / (bottom - top);
        double ma = a * sx, mb = b * sx, mc = c * sy, md = d * sy;
        double me = a * (toLeft - left * sx) + c * (toTop - top * sy) + e, mf = b * (toLeft - left * sx) + d * (toTop - top * sy) + f;
        left = Math.max(0, left); top = Math.max(0, top); right = Math.min(source.width, right); bottom = Math.min(source.height, bottom);
        if (right <= left || bottom <= top) return;
        if (ma == 1 && md == 1 && mb == 0 && mc == 0 && Math.abs(me - Math.rint(me)) < 1e-3 && Math.abs(mf - Math.rint(mf)) < 1e-3)
            copy(source, left, top, right, bottom, (int) Math.rint(me), (int) Math.rint(mf));
        else sample(source, left, top, right, bottom, ma, mb, mc, md, me, mf);
    }

    private void copy(Bitmap source, int left, int top, int right, int bottom, int dx, int dy) {
        left = Math.max(left, -dx); top = Math.max(top, -dy);
        right = Math.min(right, target.width - dx); bottom = Math.min(bottom, target.height - dy);
        int count = right - left;
        if (count <= 0) return;
        for (int y = top; y < bottom; y++) {
            int from = source.at(left, y), to = target.at(left + dx, y + dy);
            if (source.opaque) System.arraycopy(source.pixels, from, target.pixels, to, count);
            else for (int i = 0; i < count; i++) target.pixels[to + i] = over(source.pixels[from + i], target.pixels[to + i]);
        }
        if (source.opaque && count == target.width && bottom - top == target.height) target.opaque = true;
    }

    private void sample(Bitmap source, int left, int top, int right, int bottom, double ma, double mb, double mc, double md, double me, double mf) {
        double det = ma * md - mb * mc;
        if (Math.abs(det) < 1e-9) return;
        double minX = Double.MAX_VALUE, minY = Double.MAX_VALUE, maxX = -Double.MAX_VALUE, maxY = -Double.MAX_VALUE;
        for (int corner = 0; corner < 4; corner++) {
            double x = (corner & 1) == 0 ? left : right, y = corner < 2 ? top : bottom;
            double tx = ma * x + mc * y + me, ty = mb * x + md * y + mf;
            minX = Math.min(minX, tx); maxX = Math.max(maxX, tx); minY = Math.min(minY, ty); maxY = Math.max(maxY, ty);
        }
        int x0 = (int) Math.max(0, Math.ceil(minX - 0.5)), x1 = (int) Math.min(target.width, Math.ceil(maxX - 0.5));
        int y0 = (int) Math.max(0, Math.ceil(minY - 0.5)), y1 = (int) Math.min(target.height, Math.ceil(maxY - 0.5));
        double ix = md / det, iy = -mb / det;
        for (int y = y0; y < y1; y++) {
            int to = target.at(x0, y);
            double px = x0 + 0.5 - me, py = y + 0.5 - mf;
            double u = (md * px - mc * py) / det - 0.5, v = (ma * py - mb * px) / det - 0.5;
            for (int x = x0; x < x1; x++, to++, u += ix, v += iy) {
                if (u < left - 0.5 - 1e-6 || v < top - 0.5 - 1e-6 || u >= right - 0.5 + 1e-6 || v >= bottom - 0.5 + 1e-6) continue;
                target.pixels[to] = over(blend(source, u, v, left, top, right - 1, bottom - 1), target.pixels[to]);
            }
        }
    }

    private static int blend(Bitmap source, double u, double v, int left, int top, int lastX, int lastY) {
        int x = (int) Math.floor(u), y = (int) Math.floor(v), fx = (int) ((u - x) * 256), fy = (int) ((v - y) * 256);
        int x0 = Math.max(left, Math.min(x, lastX)), x1 = Math.max(left, Math.min(x + 1, lastX));
        int y0 = Math.max(top, Math.min(y, lastY)), y1 = Math.max(top, Math.min(y + 1, lastY));
        return mix(mix(source.pixels[source.at(x0, y0)], source.pixels[source.at(x1, y0)], fx),
                   mix(source.pixels[source.at(x0, y1)], source.pixels[source.at(x1, y1)], fx), fy);
    }
    private static int mix(int one, int two, int share) {
        if (one == two || share == 0) return one;
        int keep = 256 - share;
        int rb = ((one & 0xff00ff) * keep + (two & 0xff00ff) * share) >>> 8 & 0xff00ff;
        int ag = ((one >>> 8 & 0xff00ff) * keep + (two >>> 8 & 0xff00ff) * share) & 0xff00ff00;
        return ag | rb;
    }
    private static int over(int above, int below) {
        int alpha = above >>> 24;
        if (alpha == 255 || below == 0) return above;
        if (alpha == 0) return below;
        int under = (below >>> 24) * (255 - alpha) / 255, sum = alpha + under;
        int red = ((above >> 16 & 255) * alpha + (below >> 16 & 255) * under) / sum, green = ((above >> 8 & 255) * alpha + (below >> 8 & 255) * under) / sum;
        return sum << 24 | red << 16 | green << 8 | ((above & 255) * alpha + (below & 255) * under) / sum;
    }

    public void drawColor(int color) {
        if (color >>> 24 == 255) { target.eraseColor(color); return; }
        for (int i = target.start, end = i + target.width * target.height; i < end; i++) target.pixels[i] = over(color, target.pixels[i]);
    }
    public void drawRect(Rect area, Paint paint) { drawRect(area.left, area.top, area.right, area.bottom, paint); }
    public void drawRect(RectF area, Paint paint) { drawRect(area.left, area.top, area.right, area.bottom, paint); }
    public void drawRect(float left, float top, float right, float bottom, Paint paint) {
        if (b != 0 || c != 0 || paint.getStyle() != Paint.Style.FILL) {
            shape(List.of(Shapes.round(left, top, right, bottom, 0, 0)), 0, 0, paint);
            return;
        }
        int x0 = (int) Math.max(0, Math.round(a * left + e)), x1 = (int) Math.min(target.width, Math.round(a * right + e)), color = paint.getColor();
        for (int y = (int) Math.max(0, Math.round(d * top + f)), end = (int) Math.min(target.height, Math.round(d * bottom + f)); y < end; y++)
            for (int x = x0, i = target.at(x0, y); x < x1; x++, i++) target.pixels[i] = over(color, target.pixels[i]);
    }
    public void drawRoundRect(RectF area, float rx, float ry, Paint paint) { drawRoundRect(area.left, area.top, area.right, area.bottom, rx, ry, paint); }
    public void drawRoundRect(float left, float top, float right, float bottom, float rx, float ry, Paint paint) {
        if (right > left && bottom > top) shape(List.of(Shapes.round(left, top, right, bottom, rx, ry)), 0, 0, paint);
    }

    public void drawText(char[] text, int index, int count, float x, float y, Paint paint) { drawText(new String(text, index, count), x, y, paint); }
    public void drawText(String text, int start, int end, float x, float y, Paint paint) { drawText(text.substring(start, end), x, y, paint); }
    public void drawText(CharSequence text, int start, int end, float x, float y, Paint paint) { drawText(text.subSequence(start, end).toString(), x, y, paint); }
    public void drawText(String text, float x, float y, Paint paint) {
        List<double[]> letters = new ArrayList<>();
        double width = paint.set(text, letters);
        shape(letters, paint.getTextAlign() == Paint.Align.LEFT ? x : paint.getTextAlign() == Paint.Align.RIGHT ? x - width : x - width / 2, y, paint);
    }

    private void shape(List<double[]> lines, double x, double y, Paint paint) {
        if (target.pixels == null) throw new IllegalStateException("Can't use a recycled bitmap");
        if (paint.getStyle() != Paint.Style.STROKE) fill(lines, x, y, paint.getColor());
        if (paint.getStyle() != Paint.Style.FILL) {
            double width = paint.getStrokeWidth() > 0 ? paint.getStrokeWidth() : 1 / Math.max(1e-6, Math.sqrt(Math.abs(a * d - b * c)));
            fill(Shapes.stroke(lines, width), x, y, paint.getColor());
        }
    }

    private void fill(List<double[]> drawn, double x, double y, int color) {
        List<double[]> placed = new ArrayList<>(drawn.size());
        for (double[] line : drawn) {
            double[] moved = new double[line.length];
            for (int i = 0; i < line.length; i += 2) {
                double px = line[i] + x, py = line[i + 1] + y;
                moved[i] = a * px + c * py + e; moved[i + 1] = b * px + d * py + f;
            }
            placed.add(moved);
        }
        int alpha = color >>> 24;
        Shapes.fill(placed, target.width, target.height, (row, first, end, covered) -> {
            for (int column = first, i = target.at(first, row); column < end; column++, i++) {
                int share = Math.round(Math.min(1, covered[column]) * alpha);
                if (share > 0) target.pixels[i] = over(share << 24 | color & 0xffffff, target.pixels[i]);
            }
        });
    }

    private void apply(double na, double nb, double nc, double nd, double ne, double nf) {
        double pa = a, pb = b, pc = c, pd = d;
        a = pa * na + pc * nb; b = pb * na + pd * nb; c = pa * nc + pc * nd; d = pb * nc + pd * nd;
        e += pa * ne + pc * nf; f += pb * ne + pd * nf;
    }
    public void translate(float dx, float dy) { apply(1, 0, 0, 1, dx, dy); }
    public void scale(float sx, float sy) { apply(sx, 0, 0, sy, 0, 0); }
    public void scale(float sx, float sy, float x, float y) { translate(x, y); scale(sx, sy); translate(-x, -y); }
    public void rotate(float degrees) {
        double turn = Math.toRadians(degrees), sin = degrees % 180 == 0 ? 0 : Math.sin(turn), cos = degrees % 180 != 0 && degrees % 90 == 0 ? 0 : Math.cos(turn);
        apply(cos, sin, -sin, cos, 0, 0);
    }
    public void rotate(float degrees, float x, float y) { translate(x, y); rotate(degrees); translate(-x, -y); }

    public int save() { saved.push(new double[]{a, b, c, d, e, f}); return saved.size(); }
    public int getSaveCount() { return saved.size() + 1; }
    public void restore() {
        if (saved.isEmpty()) throw new IllegalStateException("Nothing to restore");
        double[] last = saved.pop(); a = last[0]; b = last[1]; c = last[2]; d = last[3]; e = last[4]; f = last[5];
    }
    public void restoreToCount(int count) { while (saved.size() >= Math.max(1, count)) restore(); }
    public boolean getClipBounds(Rect bounds) { bounds.set(0, 0, getWidth(), getHeight()); return true; }
}
