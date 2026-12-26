package android.graphics;

import android.os.Parcel;
import android.os.Parcelable;

public final class Rect implements Parcelable {
    public int left, top, right, bottom;

    public Rect() {}
    public Rect(int left, int top, int right, int bottom) { set(left, top, right, bottom); }
    public Rect(Rect other) { if (other != null) set(other); }

    public void set(int left, int top, int right, int bottom) {
        this.left = left; this.top = top; this.right = right; this.bottom = bottom;
    }
    public void set(Rect other) { set(other.left, other.top, other.right, other.bottom); }
    public void setEmpty() { set(0, 0, 0, 0); }

    public final int width() { return right - left; }
    public final int height() { return bottom - top; }
    public final int getWidth() { return width(); }
    public final int getHeight() { return height(); }
    public final int centerX() { return (left + right) >> 1; }
    public final int centerY() { return (top + bottom) >> 1; }
    public final float exactCenterX() { return (left + right) * 0.5f; }
    public final float exactCenterY() { return (top + bottom) * 0.5f; }
    public final boolean isEmpty() { return left >= right || top >= bottom; }

    public void offset(int x, int y) { set(left + x, top + y, right + x, bottom + y); }
    public void offsetTo(int x, int y) { set(x, y, x + width(), y + height()); }
    public void inset(int x, int y) { set(left + x, top + y, right - x, bottom - y); }
    public void inset(int l, int t, int r, int b) { set(left + l, top + t, right - r, bottom - b); }

    public boolean contains(int x, int y) { return !isEmpty() && x >= left && x < right && y >= top && y < bottom; }
    public boolean contains(int l, int t, int r, int b) { return !isEmpty() && left <= l && top <= t && right >= r && bottom >= b; }
    public boolean contains(Rect other) { return contains(other.left, other.top, other.right, other.bottom); }
    public boolean intersects(int l, int t, int r, int b) { return left < r && l < right && top < b && t < bottom; }
    public static boolean intersects(Rect one, Rect two) { return one.intersects(two.left, two.top, two.right, two.bottom); }
    public boolean intersect(int l, int t, int r, int b) {
        if (!intersects(l, t, r, b)) return false;
        set(Math.max(left, l), Math.max(top, t), Math.min(right, r), Math.min(bottom, b));
        return true;
    }
    public boolean intersect(Rect other) { return intersect(other.left, other.top, other.right, other.bottom); }
    public boolean setIntersect(Rect one, Rect two) {
        if (!intersects(one, two)) return false;
        set(Math.max(one.left, two.left), Math.max(one.top, two.top), Math.min(one.right, two.right), Math.min(one.bottom, two.bottom));
        return true;
    }
    public void union(int l, int t, int r, int b) {
        if (l >= r || t >= b) return;
        if (isEmpty()) set(l, t, r, b);
        else set(Math.min(left, l), Math.min(top, t), Math.max(right, r), Math.max(bottom, b));
    }
    public void union(Rect other) { union(other.left, other.top, other.right, other.bottom); }
    public void union(int x, int y) { set(Math.min(left, x), Math.min(top, y), Math.max(right, x), Math.max(bottom, y)); }
    public void sort() { set(Math.min(left, right), Math.min(top, bottom), Math.max(left, right), Math.max(top, bottom)); }

    public String flattenToString() { return left + " " + top + " " + right + " " + bottom; }
    public static Rect unflattenFromString(String text) {
        String[] edges = text == null ? new String[0] : text.trim().split("\\s+");
        if (edges.length != 4) return null;
        try { return new Rect(Integer.parseInt(edges[0]), Integer.parseInt(edges[1]), Integer.parseInt(edges[2]), Integer.parseInt(edges[3])); }
        catch (NumberFormatException unreadable) { return null; }
    }
    public String toShortString() { return "[" + left + "," + top + "][" + right + "," + bottom + "]"; }
    public String toShortString(StringBuilder into) { into.setLength(0); return into.append(toShortString()).toString(); }

    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel out, int flags) { out.writeInt(left); out.writeInt(top); out.writeInt(right); out.writeInt(bottom); }
    public void readFromParcel(Parcel in) { set(in.readInt(), in.readInt(), in.readInt(), in.readInt()); }
    public static final Parcelable.Creator<Rect> CREATOR = new Parcelable.Creator<>() {
        @Override public Rect createFromParcel(Parcel in) { Rect made = new Rect(); made.readFromParcel(in); return made; }
        @Override public Rect[] newArray(int size) { return new Rect[size]; }
    };

    @Override public boolean equals(Object value) {
        return value instanceof Rect other && left == other.left && top == other.top && right == other.right && bottom == other.bottom;
    }
    @Override public int hashCode() { return 31 * (31 * (31 * left + top) + right) + bottom; }
    @Override public String toString() { return "Rect(" + left + ", " + top + " - " + right + ", " + bottom + ")"; }
}
