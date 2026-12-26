package android.content.res;

import android.util.DisplayMetrics;

public class Resources {
    private static final Resources SYSTEM = new Resources();

    private Resources() {}

    public static Resources getSystem() { return SYSTEM; }
    public DisplayMetrics getDisplayMetrics() { return new DisplayMetrics(); }
    public Configuration getConfiguration() { return new Configuration(); }
}
