package android.os;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;

public final class SystemClock {
    private static final long START = System.nanoTime();

    private SystemClock() {}

    public static void sleep(long ms) {
        try { Thread.sleep(ms); } catch (InterruptedException ignored) { Thread.currentThread().interrupt(); }
    }
    public static boolean setCurrentTimeMillis(long millis) { return false; }
    public static long uptimeMillis() { return (System.nanoTime() - START) / 1_000_000L; }
    public static long elapsedRealtime() { return uptimeMillis(); }
    public static long elapsedRealtimeNanos() { return System.nanoTime() - START; }
    public static long currentThreadTimeMillis() { return uptimeMillis(); }
    public static long currentThreadTimeMicro() { return (System.nanoTime() - START) / 1_000L; }
    public static long currentTimeMicro() { return System.currentTimeMillis() * 1_000L; }
    public static long currentNetworkTimeMillis() { return System.currentTimeMillis(); }
    public static Clock uptimeMillisClock() { return clock(SystemClock::uptimeMillis); }
    public static Clock uptimeClock() { return uptimeMillisClock(); }
    public static Clock elapsedRealtimeClock() { return uptimeMillisClock(); }
    public static Clock currentNetworkTimeClock() { return Clock.systemUTC(); }

    private static Clock clock(java.util.function.LongSupplier millis) {
        return new Clock() {
            @Override public ZoneOffset getZone() { return ZoneOffset.UTC; }
            @Override public Clock withZone(java.time.ZoneId zone) { return this; }
            @Override public Instant instant() { return Instant.ofEpochMilli(millis.getAsLong()); }
        };
    }
}
