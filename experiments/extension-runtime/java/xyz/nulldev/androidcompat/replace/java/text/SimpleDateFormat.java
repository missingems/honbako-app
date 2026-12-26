package xyz.nulldev.androidcompat.replace.java.text;

import java.util.Locale;

public class SimpleDateFormat extends java.text.SimpleDateFormat {
    public SimpleDateFormat() {}
    public SimpleDateFormat(String pattern) { super(pattern); }
    public SimpleDateFormat(String pattern, Locale locale) { super(pattern, locale); }
    public SimpleDateFormat(String pattern, java.text.DateFormatSymbols symbols) { super(pattern, symbols); }
}
