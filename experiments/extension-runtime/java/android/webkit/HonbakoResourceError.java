package android.webkit;

public final class HonbakoResourceError extends WebResourceError {
    private final String description;
    public HonbakoResourceError(String description) { this.description = description; }
    @Override public int getErrorCode() { return WebViewClient.ERROR_UNKNOWN; }
    @Override public CharSequence getDescription() { return description; }
}
