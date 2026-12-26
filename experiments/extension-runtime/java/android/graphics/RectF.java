package android.graphics;

public class RectF {
    public float left, top, right, bottom;

    public RectF() {}
    public RectF(float left, float top, float right, float bottom) { set(left, top, right, bottom); }
    public RectF(RectF other) { if (other != null) set(other); }
    public RectF(Rect other) { if (other != null) set(other); }

    public void set(float left, float top, float right, float bottom) {
        this.left = left; this.top = top; this.right = right; this.bottom = bottom;
    }
    public void set(RectF other) { set(other.left, other.top, other.right, other.bottom); }
    public void set(Rect other) { set(other.left, other.top, other.right, other.bottom); }
    public void setEmpty() { set(0, 0, 0, 0); }

    public final float width() { return right - left; }
    public final float height() { return bottom - top; }
    public final float centerX() { return (left + right) / 2; }
    public final float centerY() { return (top + bottom) / 2; }
    public final boolean isEmpty() { return !(left < right && top < bottom); }

    public void offset(float x, float y) { set(left + x, top + y, right + x, bottom + y); }
    public void offsetTo(float x, float y) { set(x, y, x + width(), y + height()); }
    public void inset(float x, float y) { set(left + x, top + y, right - x, bottom - y); }

    public boolean contains(float x, float y) { return !isEmpty() && x >= left && x < right && y >= top && y < bottom; }
    public boolean contains(float l, float t, float r, float b) { return !isEmpty() && left <= l && top <= t && right >= r && bottom >= b; }
    public boolean contains(RectF other) { return contains(other.left, other.top, other.right, other.bottom); }
    public boolean intersects(float l, float t, float r, float b) { return left < r && l < right && top < b && t < bottom; }
    public static boolean intersects(RectF one, RectF two) { return one.intersects(two.left, two.top, two.right, two.bottom); }
    public boolean intersect(float l, float t, float r, float b) {
        if (!intersects(l, t, r, b)) return false;
        set(Math.max(left, l), Math.max(top, t), Math.min(right, r), Math.min(bottom, b));
        return true;
    }
    public boolean intersect(RectF other) { return intersect(other.left, other.top, other.right, other.bottom); }

    public boolean setIntersect(RectF one, RectF two) {
        if (!intersects(one, two)) return false;
        set(Math.max(one.left, two.left), Math.max(one.top, two.top), Math.min(one.right, two.right), Math.min(one.bottom, two.bottom));
        return true;
    }
    public void union(float l, float t, float r, float b) {
        if (!(l < r && t < b)) return;
        if (isEmpty()) set(l, t, r, b);
        else set(Math.min(left, l), Math.min(top, t), Math.max(right, r), Math.max(bottom, b));
    }
    public void union(RectF other) { union(other.left, other.top, other.right, other.bottom); }
    public void sort() { set(Math.min(left, right), Math.min(top, bottom), Math.max(left, right), Math.max(top, bottom)); }

    public void round(Rect into) { into.set(Math.round(left), Math.round(top), Math.round(right), Math.round(bottom)); }
    public void roundOut(Rect into) {
        into.set((int) Math.floor(left), (int) Math.floor(top), (int) Math.ceil(right), (int) Math.ceil(bottom));
    }

    @Override public boolean equals(Object value) {
        return value instanceof RectF && left == ((RectF) value).left && top == ((RectF) value).top
            && right == ((RectF) value).right && bottom == ((RectF) value).bottom;
    }
    @Override public int hashCode() { return java.util.Objects.hash(left, top, right, bottom); }
    @Override public String toString() { return "RectF(" + left + ", " + top + ", " + right + ", " + bottom + ")"; }
}
