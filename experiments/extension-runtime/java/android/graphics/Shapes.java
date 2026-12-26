package android.graphics;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

final class Shapes {
    private static final int ROWS = 4;

    private Shapes() {}

    static double[] round(double left, double top, double right, double bottom, double rx, double ry) {
        rx = Math.max(0, Math.min(rx, (right - left) / 2)); ry = Math.max(0, Math.min(ry, (bottom - top) / 2));
        if (rx == 0 || ry == 0) return new double[]{left, top, right, top, right, bottom, left, bottom};
        int steps = 8, length = 0;
        double[] line = new double[4 * (steps + 1) * 2];
        for (int corner = 0; corner < 4; corner++) {
            double cx = corner == 0 || corner == 3 ? left + rx : right - rx, cy = corner < 2 ? top + ry : bottom - ry;
            for (int i = 0; i <= steps; i++) {
                double turn = Math.PI + (corner + (double) i / steps) * Math.PI / 2;
                line[length++] = cx + Math.cos(turn) * rx; line[length++] = cy + Math.sin(turn) * ry;
            }
        }
        return line;
    }

    static List<double[]> stroke(List<double[]> lines, double width) {
        double radius = width / 2;
        int sides = radius < 4 ? 8 : 16;
        double[] cos = new double[sides], sin = new double[sides];
        for (int i = 0; i < sides; i++) { cos[i] = Math.cos(2 * Math.PI * i / sides) * radius; sin[i] = Math.sin(2 * Math.PI * i / sides) * radius; }
        List<double[]> made = new ArrayList<>();
        for (double[] line : lines) for (int i = 0; i < line.length; i += 2) {
            int next = (i + 2) % line.length;
            double x = line[i], y = line[i + 1], dx = line[next] - x, dy = line[next + 1] - y, length = Math.hypot(dx, dy);
            if (length < 1e-9) continue;
            double nx = -dy / length * radius, ny = dx / length * radius;
            made.add(new double[]{x - nx, y - ny, x + dx - nx, y + dy - ny, x + dx + nx, y + dy + ny, x + nx, y + ny});
            int last = (i - 2 + line.length) % line.length;
            double bx = x - line[last], by = y - line[last + 1], before = Math.hypot(bx, by), turned = bx * dy - by * dx;
            if (before > 1e-9 && bx * dx + by * dy > 0.96 * before * length) {
                double ox = -by / before * radius, oy = bx / before * radius;
                if (turned > 0) made.add(new double[]{x, y, x - ox, y - oy, x - nx, y - ny});
                else if (turned < 0) made.add(new double[]{x, y, x + nx, y + ny, x + ox, y + oy});
                continue;
            }
            double[] corner = new double[sides * 2];
            for (int k = 0; k < sides; k++) { corner[k * 2] = x + cos[k]; corner[k * 2 + 1] = y + sin[k]; }
            made.add(corner);
        }
        return made;
    }

    interface Row { void paint(int y, int first, int end, float[] covered); }

    static void fill(List<double[]> lines, int width, int height, Row row) {
        int count = 0;
        for (double[] line : lines) count += line.length / 2;
        double[] x = new double[count], slope = new double[count];
        long[] order = new long[count];
        int[] to = new int[count]; byte[] turn = new byte[count];
        int edges = 0;
        for (double[] line : lines) for (int i = 0; i < line.length; i += 2) {
            int next = (i + 2) % line.length;
            double x0 = line[i], y0 = line[i + 1] * ROWS - 0.5, x1 = line[next], y1 = line[next + 1] * ROWS - 0.5;
            if (!Double.isFinite(x0 + y0 + x1 + y1)) return;
            byte way = 1;
            if (y0 > y1) { double swap = x0; x0 = x1; x1 = swap; swap = y0; y0 = y1; y1 = swap; way = -1; }
            int first = (int) Math.max(0, Math.ceil(y0)), last = (int) Math.min((double) height * ROWS, Math.ceil(y1));
            if (first >= last) continue;
            slope[edges] = (x1 - x0) / (y1 - y0); x[edges] = x0 + (first - y0) * slope[edges];
            to[edges] = last; turn[edges] = way;
            order[edges] = (long) first << 32 | edges; edges++;
        }
        Arrays.sort(order, 0, edges);
        int[] active = new int[edges];
        float[] covered = new float[width + 1];
        int live = 0, waiting = 0, low = width, high = 0;
        for (int y = edges == 0 ? 0 : (int) (order[0] >> 32); y < height * ROWS && (live > 0 || waiting < edges); y++) {
            while (waiting < edges && order[waiting] >> 32 <= y) active[live++] = (int) order[waiting++];
            int kept = 0;
            for (int i = 0; i < live; i++) if (to[active[i]] > y) active[kept++] = active[i];
            live = kept;
            for (int i = 1; i < live; i++) {
                int edge = active[i], at = i;
                while (at > 0 && x[active[at - 1]] > x[edge]) { active[at] = active[at - 1]; at--; }
                active[at] = edge;
            }
            int inside = 0;
            double start = 0;
            for (int i = 0; i < live; i++) {
                int edge = active[i], before = inside;
                inside += turn[edge];
                if (before == 0) start = x[edge];
                else if (inside == 0) {
                    double left = Math.max(0, start), right = Math.min(width, x[edge]);
                    if (right > left) {
                        int first = (int) left, last = (int) right;
                        if (first == last) covered[first] += (float) (right - left) / ROWS;
                        else {
                            covered[first] += (float) (first + 1 - left) / ROWS;
                            for (int pixel = first + 1; pixel < last; pixel++) covered[pixel] += 1f / ROWS;
                            covered[last] += (float) (right - last) / ROWS;
                        }
                        low = Math.min(low, first); high = Math.max(high, Math.min(width, last + 1));
                    }
                }
                x[edge] += slope[edge];
            }
            if (y % ROWS == ROWS - 1 || y == height * ROWS - 1 || live == 0 && waiting == edges) {
                if (low < high) { row.paint(y / ROWS, low, high, covered); Arrays.fill(covered, low, Math.min(covered.length, high + 1), 0); }
                low = width; high = 0;
            }
        }
    }
}
