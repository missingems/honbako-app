package com.missingems.honbako.runtime;

import java.io.File;
import java.io.FileDescriptor;
import java.io.FilePermission;
import java.net.InetAddress;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.file.Files;
import java.nio.file.LinkPermission;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.security.Permission;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collection;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.PropertyPermission;
import java.util.Set;

public final class ExtensionSandbox {
    private static final String REQUESTED = System.getProperty("honbako.sandbox", "off");
    private static volatile Manager manager;
    private static volatile boolean failed;
    private static final ArrayDeque<String> DENIALS = new ArrayDeque<>();

    private static volatile List<String> blockedSites = List.of();
    private static final java.util.concurrent.atomic.AtomicLong DENIED = new java.util.concurrent.atomic.AtomicLong();
    private static volatile Denied lastDenied;

    private ExtensionSandbox() {}

    public static final class Denied extends SecurityException {
        public final String kind;
        Denied(String kind, String detail) {
            super("Honbako doesn't allow this (" + kind + "): " + detail);
            this.kind = kind;
        }
    }

    static final class Loader extends URLClassLoader {
        static { ClassLoader.registerAsParallelCapable(); }
        final Path jar;
        final Path realJar;
        final Path data;
        final String scope;
        private static final String[] REFUSED = {
            "java.lang.ProcessBuilder", "java.lang.Process", "java.lang.ProcessHandle", "java.lang.foreign.",
            "java.lang.instrument.", "java.net.URLClassLoader", "java.rmi.", "javax.naming.", "javax.tools.",
            "javax.script.", "dalvik.system.", "sun.misc.Unsafe", "jdk.internal.", "sun.reflect.", "jdk.jshell.",
            "com.missingems.honbako.runtime.", "com.missingems.honbako.relay.", "android.webkit.HonbakoResourceError",
        };

        Loader(Path jar, Path data, String scope, ClassLoader parent) throws Exception {
            super(new URL[]{jar.toUri().toURL()}, parent);
            this.scope = scope;
            this.jar = jar;
            this.realJar = real(jar);
            this.data = data;
        }

        @Override protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
            for (String refused : REFUSED) {
                if (refused.endsWith(".") ? name.startsWith(refused) : name.equals(refused) || name.startsWith(refused + "$"))
                    throw new ClassNotFoundException(name + " isn't available to extensions");
            }
            return super.loadClass(name, resolve);
        }
    }

    static synchronized void install() {
        if (manager != null || failed || !(REQUESTED.equals("enforce") || REQUESTED.equals("report"))) return;
        try {
            Manager created = new Manager(REQUESTED.equals("enforce"));
            try {
                if (java.security.Security.getProperty("networkaddress.cache.ttl") == null)
                    java.security.Security.setProperty("networkaddress.cache.ttl", "30");
            } catch (Throwable ignored) {}
            System.setSecurityManager(created);
            manager = created;
        } catch (Throwable error) {
            failed = true;
        }
    }

    static String status() {
        if (failed) return "unavailable";
        Manager current = manager;
        return current == null ? "off" : current.enforce ? "enforce" : "report";
    }

    static boolean unavailable() { return failed; }

    public static String describe() {
        return "{\"status\":\"" + status() + "\",\"refused\":" + DENIED.get() + ",\"recent\":" + recentDenials().stream()
            .map(line -> "\"" + line.replace("\\", "/").replace("\"", "'") + "\"").collect(java.util.stream.Collectors.joining(",", "[", "]")) + "}";
    }

    static boolean requested() { return REQUESTED.equals("enforce") || REQUESTED.equals("report"); }

    static long denialCount() { return DENIED.get(); }
    static Denied lastDenial() { return lastDenied; }

    private static final StackWalker WALKER = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE);

    static Loader callingExtension() {
        return WALKER.walk(frames -> frames.map(frame -> frame.getDeclaringClass().getClassLoader())
            .filter(loader -> loader instanceof Loader).map(loader -> (Loader) loader).findFirst().orElse(null));
    }

    static List<String> recentDenials() {
        synchronized (DENIALS) { return new ArrayList<>(DENIALS); }
    }

    static Path dataFolder(String packageName) {
        String root = System.getProperty("honbako.sandbox.data");
        Path base = root == null || root.isBlank()
            ? Paths.get(System.getProperty("java.io.tmpdir"), "honbako-extension-data") : Paths.get(root);
        String safe = packageName.matches("[A-Za-z0-9._-]{1,200}") && !packageName.startsWith(".") ? packageName : "package-" + Integer.toHexString(packageName.hashCode());
        Path folder = base.resolve(safe).toAbsolutePath().normalize();
        try { Files.createDirectories(folder.resolve("files")); Files.createDirectories(folder.resolve("cache")); }
        catch (Exception ignored) {}
        return folder;
    }

    static void setBlockedSites(Collection<?> blocked) {
        List<String> sites = new ArrayList<>();
        if (blocked != null) for (Object site : blocked) {
            if (!(site instanceof String) || sites.size() >= 4096) continue;
            String host = host((String) site);
            if (host.length() >= 4 && host.length() <= 512) sites.add(host);
        }
        if (!sites.equals(blockedSites)) blockedSites = List.copyOf(sites);
    }

    static List<String> blockedSites() { return blockedSites; }

    static Denied refusal(String rawHost) {
        String host = host(rawHost);
        if (host.isEmpty()) return null;
        InetAddress literal = literal(host);
        if (literal != null) {
            if (!isPublic(literal) && !(loopbackAllowed() && literal.isLoopbackAddress()))
                return new Denied("privateAddress", host);
            return null;
        }
        for (String site : blockedSites)
            if (host.equals(site) || host.endsWith("." + site)) return new Denied("blockedSite", host);
        if (host.equals("localhost") || host.endsWith(".localhost") || host.endsWith(".local") || host.endsWith(".internal")) {
            if (!loopbackAllowed()) return new Denied("privateAddress", host);
        }
        return null;
    }

    public static void checkRequest(String host) {
        Manager current = manager;
        if (current == null) return;
        Denied refusal = refusal(host);
        if (refusal != null) current.deny(refusal.kind, host);
    }

    private static boolean loopbackAllowed() { return "allow".equals(System.getProperty("honbako.sandbox.loopback")); }

    private static String host(String value) {
        if (value == null) return "";
        String host = value.trim().toLowerCase(Locale.ROOT);
        if (host.startsWith("[") && host.endsWith("]")) host = host.substring(1, host.length() - 1);
        while (host.endsWith(".")) host = host.substring(0, host.length() - 1);
        return host;
    }

    private static InetAddress literal(String host) {
        boolean v6 = host.indexOf(':') >= 0;
        if (!v6 && !host.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}")) return null;
        try { return InetAddress.getByName(host); } catch (Exception error) { return null; }
    }

    static boolean isPublic(InetAddress address) {
        if (address.isLoopbackAddress() || address.isAnyLocalAddress() || address.isLinkLocalAddress()
                || address.isSiteLocalAddress() || address.isMulticastAddress()) return false;
        byte[] raw = address.getAddress();
        if (raw.length == 4) {
            int first = raw[0] & 0xff, second = raw[1] & 0xff;
            if (first == 0 || first >= 240) return false;
            if (first == 100 && second >= 64 && second <= 127) return false;
            if (first == 192 && second == 0 && (raw[2] & 0xff) == 0) return false;
        } else if (raw.length == 16) {
            if ((raw[0] & 0xfe) == 0xfc) return false;
            boolean mapped = true;
            for (int i = 0; i < 10; i++) mapped &= raw[i] == 0;
            if (mapped && (raw[10] & 0xff) == 0xff && (raw[11] & 0xff) == 0xff) {
                try { return isPublic(InetAddress.getByAddress(java.util.Arrays.copyOfRange(raw, 12, 16))); }
                catch (Exception error) { return false; }
            }
        }
        return true;
    }

    private static Path real(Path path) {
        try { return path.toRealPath(); } catch (Exception error) { return path.toAbsolutePath().normalize(); }
    }

    @SuppressWarnings("removal")
    private static final class Manager extends SecurityManager {
        final boolean enforce;
        private final ThreadLocal<Boolean> checking = new ThreadLocal<>();
        private final List<Path> readRoots = new ArrayList<>();
        private final List<Path> writeRoots = new ArrayList<>();
        private final Set<Path> readFiles = new LinkedHashSet<>();

        Manager(boolean enforce) {
            this.enforce = enforce;
            root(readRoots, System.getProperty("java.home"));
            root(readRoots, System.getProperty("java.io.tmpdir"));
            root(writeRoots, System.getProperty("java.io.tmpdir"));
            for (String entry : System.getProperty("java.class.path", "").split(File.pathSeparator)) {
                if (entry.isBlank()) continue;
                if (new File(entry).isDirectory()) root(readRoots, entry); else file(entry);
            }
            for (String device : new String[]{"/dev/urandom", "/dev/random", "/dev/null"}) file(device);
            file(System.getProperty("jdk.net.hosts.file"));
        }

        private static void root(List<Path> roots, String path) {
            if (path == null || path.isBlank()) return;
            Path given = Paths.get(path).toAbsolutePath().normalize();
            roots.add(given);
            Path resolved = real(given);
            if (!resolved.equals(given)) roots.add(resolved);
        }

        private void file(String path) {
            if (path == null || path.isBlank()) return;
            Path given = Paths.get(path).toAbsolutePath().normalize();
            readFiles.add(given);
            readFiles.add(real(given));
        }

        private Loader extension() {
            for (Class<?> type : getClassContext()) {
                ClassLoader loader = type.getClassLoader();
                if (loader instanceof Loader) return (Loader) loader;
            }
            return null;
        }

        private boolean extensionInitiated() {
            for (Class<?> type : getClassContext()) {
                if (type == Manager.class || type == SecurityManager.class || type == System.class || type == Runtime.class
                        || type == Thread.class) continue;
                ClassLoader loader = type.getClassLoader();
                if (loader instanceof Loader) return true;
                if (ClassLoader.class.isAssignableFrom(type)) continue;
                String name = type.getName();
                if (name.startsWith("java.lang.reflect.") || name.startsWith("jdk.internal.reflect.")
                        || name.startsWith("java.lang.invoke.") || name.startsWith("java.security.AccessController")) continue;
                return false;
            }
            return false;
        }

        private void checkInitiator(String kind, String detail) {
            if (checking.get() != null) return;
            checking.set(Boolean.TRUE);
            try { if (extensionInitiated()) deny(kind, detail); }
            finally { checking.remove(); }
        }

        private boolean javaIsInitializing() {
            return WALKER.walk(frames -> {
                var iterator = frames.iterator();
                while (iterator.hasNext()) {
                    StackWalker.StackFrame frame = iterator.next();
                    ClassLoader loader = frame.getDeclaringClass().getClassLoader();
                    if (loader instanceof Loader) return false;
                    if ((loader == null || loader == ClassLoader.getPlatformClassLoader()) && frame.getMethodName().equals("<clinit>")) return true;
                }
                return false;
            });
        }

        private void deny(String kind, String detail) {
            String line = kind + ": " + (detail.length() > 300 ? detail.substring(0, 300) : detail);
            synchronized (DENIALS) {
                if (DENIALS.size() >= 32) DENIALS.removeFirst();
                DENIALS.addLast(line);
            }
            Denied denied = new Denied(kind, detail);
            lastDenied = denied;
            DENIED.incrementAndGet();
            if (enforce) throw denied;
        }

        private boolean within(List<Path> roots, Path path) {
            for (Path root : roots) if (path.startsWith(root)) return true;
            return false;
        }

        private boolean allowed(String name, Loader loader, boolean writing) {
            Path path;
            try { path = Paths.get(name).toAbsolutePath().normalize(); } catch (Exception error) { return false; }
            Path data = loader.data, realData = real(loader.data);
            for (int pass = 0; pass < 2; pass++) {
                boolean inside = path.startsWith(data) || path.startsWith(realData)
                    || within(writing ? writeRoots : readRoots, path)
                    || (!writing && (path.equals(loader.jar) || path.equals(loader.realJar) || readFiles.contains(path)));
                if (!inside) return false;
                if (pass == 1 || !Files.exists(path, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return true;
                Path resolved = real(path);
                if (resolved.equals(path)) return true;
                path = resolved;
            }
            return true;
        }

        private void checkFile(String name, boolean writing) {
            if (name == null || checking.get() != null) return;
            checking.set(Boolean.TRUE);
            try {
                Loader loader = extension();
                if (loader != null && !allowed(name, loader, writing) && !javaIsInitializing())
                    deny("file", (writing ? "write " : "read ") + name);
            } finally { checking.remove(); }
        }

        @Override public void checkRead(String file) { checkFile(file, false); }
        @Override public void checkRead(String file, Object context) { checkFile(file, false); }
        @Override public void checkRead(FileDescriptor descriptor) {}
        @Override public void checkWrite(String file) { checkFile(file, true); }
        @Override public void checkWrite(FileDescriptor descriptor) {}
        @Override public void checkDelete(String file) { checkFile(file, true); }

        @Override public void checkExec(String command) { deny("process", command); }
        @Override public void checkExit(int status) { deny("exit", Integer.toString(status)); }
        @Override public void checkLink(String library) { checkInitiator("code", "native library " + library); }
        @Override public void checkCreateClassLoader() { checkInitiator("code", "class loader"); }
        @Override public void checkSetFactory() { checkInitiator("code", "factory"); }
        @Override public void checkPackageAccess(String name) {}
        @Override public void checkPackageDefinition(String name) {}
        @Override public void checkPropertiesAccess() { checkInitiator("code", "properties"); }
        @Override public void checkPropertyAccess(String key) {}
        @Override public void checkAccess(Thread thread) {}
        @Override public void checkAccess(ThreadGroup group) {}

        @Override public void checkConnect(String host, int port) {
            if (checking.get() != null) return;
            Denied refusal = refusal(host);
            if (refusal != null) deny(refusal.kind, host);
        }
        @Override public void checkConnect(String host, int port, Object context) { checkConnect(host, port); }
        @Override public void checkListen(int port) { deny("network", "listen " + port); }
        @Override public void checkAccept(String host, int port) { deny("network", "accept " + host); }
        @Override public void checkMulticast(InetAddress address) { deny("network", "multicast"); }

        @Override public void checkPermission(Permission permission, Object context) { checkPermission(permission); }

        @Override public void checkPermission(Permission permission) {
            if (permission instanceof RuntimePermission) {
                String name = permission.getName();
                if (name.equals("setSecurityManager")) { deny("code", name); return; }
                if (name.startsWith("exitVM")) { deny("exit", name); return; }
                if (name.equals("createClassLoader") || name.startsWith("loadLibrary.") || name.equals("setFactory")
                        || name.equals("shutdownHooks") || name.equals("setIO") || name.equals("manageProcess")
                        || name.equals("setDefaultUncaughtExceptionHandler")) checkInitiator("code", name);
                return;
            }
            if (permission instanceof FilePermission) {
                String actions = permission.getActions();
                if (actions.contains("execute")) { deny("process", permission.getName()); return; }
                checkFile(permission.getName(), actions.contains("write") || actions.contains("delete"));
                return;
            }
            if (permission instanceof LinkPermission) { checkInitiator("file", "link"); return; }
            if (permission instanceof PropertyPermission) {
                String name = permission.getName();
                if (permission.getActions().contains("write") && !name.equals("*")
                        && (name.startsWith("honbako.") || name.startsWith("java.") || name.startsWith("jdk.")
                            || name.startsWith("javax.net.") || name.startsWith("user.") || name.startsWith("sun.")))
                    checkInitiator("code", "property " + name);
                return;
            }
        }
    }
}
