package android.os;

import java.util.Locale;

public final class LocaleList {
    private final Locale[] locales;

    public LocaleList(Locale... locales) { this.locales = locales.clone(); }

    public static LocaleList getDefault() { return new LocaleList(Locale.getDefault()); }
    public static LocaleList getAdjustedDefault() { return getDefault(); }
    public static LocaleList getEmptyLocaleList() { return new LocaleList(); }
    public Locale get(int index) { return index >= 0 && index < locales.length ? locales[index] : null; }
    public int size() { return locales.length; }
    public boolean isEmpty() { return locales.length == 0; }
}
