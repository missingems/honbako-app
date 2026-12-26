package app.cash.quickjs;

import com.missingems.honbako.runtime.AndroidMain;
import java.io.Closeable;

public final class QuickJs implements Closeable {
    private QuickJs() {}
    public static QuickJs create() { throw AndroidMain.noBrowser(); }

    public Object evaluate(String source) { throw AndroidMain.noBrowser(); }
    public Object evaluate(String source, String fileName) { throw AndroidMain.noBrowser(); }
    public byte[] compile(String source, String fileName) { throw AndroidMain.noBrowser(); }
    public Object execute(byte[] compiled) { throw AndroidMain.noBrowser(); }
    public <T> void set(String name, Class<T> type, T instance) { throw AndroidMain.noBrowser(); }
    @Override public void close() {}
}
