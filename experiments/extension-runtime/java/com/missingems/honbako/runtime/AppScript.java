package com.missingems.honbako.runtime;

import java.io.IOException;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

public final class AppScript implements AutoCloseable {
    private static final Set<AppScript> OPEN = ConcurrentHashMap.newKeySet();
    private static final int MAX_OPEN = 8;

    public static final class Failed extends Exception {
        Failed(String message, Throwable cause) { super(message, cause); }
    }

    private record Bound(Class<?> type, Object instance) {}
    private final Object engine;
    private final Map<String, Bound> bound = new ConcurrentHashMap<>();
    private volatile boolean closed;

    public AppScript() {
        try { engine = AppHost.ask("open").get("id"); }
        catch (IOException refused) { throw new IllegalStateException(refused.getMessage(), refused); }
        OPEN.add(this);
        if (OPEN.size() <= MAX_OPEN) return;
        close();
        throw new IllegalStateException("Too many scripts open");
    }

    static void closeAll() { for (AppScript script : OPEN) script.close(); }

    public synchronized Object evaluate(String source) throws Failed {
        if (closed) throw new IllegalStateException("The script engine is closed");
        try {
            Map<String, Object> reply = AppHost.ask("run", "id", engine, "source", source);
            while (reply.get("call") instanceof Map<?, ?> call) {
                Object answer = null; String error = null;
                try { answer = call(call); } catch (Throwable failure) { error = String.valueOf(failure.getMessage()); }
                reply = AppHost.ask("answer", "id", engine, "value", plain(answer), "failure", error);
            }
            return value(reply.get("value"));
        } catch (IOException failure) { throw new Failed(failure.getMessage(), failure); }
    }

    public void bind(String name, Class<?> type, Object instance) {
        List<String> methods = new ArrayList<>();
        for (Method method : type.getMethods()) methods.add(method.getName());
        bound.put(name, new Bound(type, instance));
        try { AppHost.ask("bind", "id", engine, "name", name, "methods", methods); }
        catch (IOException refused) { throw new IllegalStateException(refused.getMessage(), refused); }
    }

    private Object call(Map<?, ?> call) throws Throwable {
        Bound target = bound.get(call.get("name"));
        List<?> given = (List<?>) call.get("arguments");
        if (target != null) for (Method method : target.type.getMethods()) {
            if (!method.getName().equals(call.get("method")) || method.getParameterCount() > given.size()) continue;
            return invoke(method, target.instance, given.stream().map(AppScript::value).toList());
        }
        throw new NoSuchMethodException(String.valueOf(call.get("method")));
    }

    static Object invoke(Method method, Object target, List<?> given) throws Throwable {
        Class<?>[] types = method.getParameterTypes();
        Object[] arguments = new Object[types.length];
        for (int i = 0; i < types.length; i++) arguments[i] = as(i < given.size() ? given.get(i) : null, types[i]);
        method.setAccessible(true);
        try { return method.invoke(target, arguments); }
        catch (InvocationTargetException failure) { throw failure.getCause() == null ? failure : failure.getCause(); }
    }

    private static Object as(Object value, Class<?> type) {
        if (type == String.class) return value == null || value instanceof String ? value : value instanceof Number || value instanceof Boolean ? value.toString() : null;
        if (type == boolean.class || type == Boolean.class) return Boolean.TRUE.equals(value);
        Number number = value instanceof Number n ? n : 0;
        if (type == int.class || type == Integer.class) return number.intValue();
        if (type == long.class || type == Long.class) return number.longValue();
        if (type == double.class || type == Double.class) return number.doubleValue();
        if (type == float.class || type == Float.class) return number.floatValue();
        if (type == String[].class && value instanceof List<?> list) return list.stream().map(String::valueOf).toArray(String[]::new);
        if (type == Object[].class && value instanceof List<?> list) return list.toArray();
        return type.isInstance(value) ? value : null;
    }

    private static Object value(Object value) {
        if (value instanceof Map<?, ?> number && number.get("n") instanceof String text) {
            double parsed = switch (text) { case "nan" -> Double.NaN; case "inf" -> Double.POSITIVE_INFINITY; case "-inf" -> Double.NEGATIVE_INFINITY; default -> Double.parseDouble(text); };
            if (parsed == Math.rint(parsed) && Math.abs(parsed) <= Integer.MAX_VALUE) return (int) parsed;
            return parsed;
        }
        return value instanceof List<?> list ? list.stream().map(AppScript::value).toArray() : value;
    }

    private static Object plain(Object value) {
        if (value instanceof Object[] list) { List<Object> items = new ArrayList<>(); for (Object item : list) items.add(plain(item)); return items; }
        return value == null || value instanceof Number || value instanceof Boolean ? value : value.toString();
    }

    @Override public void close() {
        if (closed) return;
        closed = true;
        OPEN.remove(this);
        try { AppHost.ask("close", "id", engine); } catch (IOException ignored) {}
    }
}
