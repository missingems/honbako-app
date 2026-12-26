package app.cash.quickjs;

import com.missingems.honbako.runtime.AppScript;
import java.io.Closeable;
import java.nio.charset.StandardCharsets;

public final class QuickJs implements Closeable {
    private final AppScript script;

    public QuickJs() { script = new AppScript(); }
    public static QuickJs create() { return new QuickJs(); }

    public Object evaluate(String source) { return evaluate(source, "?"); }
    public Object evaluate(String source, String fileName) {
        try { return script.evaluate(source); }
        catch (AppScript.Failed failure) { throw new QuickJsException(failure.getMessage(), failure); }
    }
    public byte[] compile(String source, String fileName) { return source.getBytes(StandardCharsets.UTF_8); }
    public Object execute(byte[] compiled) { return evaluate(new String(compiled, StandardCharsets.UTF_8)); }
    public <T> void set(String name, Class<T> type, T instance) {
        if (!type.isInterface()) throw new UnsupportedOperationException("Only interfaces can be bound. Received: " + type);
        script.bind(name, type, instance);
    }
    @Override public void close() { script.close(); }
}
