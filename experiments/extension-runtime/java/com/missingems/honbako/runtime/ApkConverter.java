package com.missingems.honbako.runtime;

import com.googlecode.d2j.Method;
import com.googlecode.d2j.dex.BaseDexExceptionHandler;
import com.googlecode.d2j.dex.Dex2jar;
import com.googlecode.d2j.node.DexClassNode;
import com.googlecode.d2j.node.DexFileNode;
import com.googlecode.d2j.node.DexMethodNode;
import com.googlecode.d2j.node.insn.DexStmtNode;
import com.googlecode.d2j.node.insn.MethodStmtNode;
import com.googlecode.d2j.node.insn.TypeStmtNode;
import com.googlecode.d2j.reader.Op;
import com.googlecode.d2j.visitors.DexFileVisitor;
import com.googlecode.d2j.reader.BaseDexFileReader;
import com.googlecode.d2j.reader.MultiDexFileReader;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;
import javax.xml.parsers.DocumentBuilderFactory;
import net.dongliu.apk.parser.parser.BinaryXmlParser;
import net.dongliu.apk.parser.parser.XmlStreamer;
import net.dongliu.apk.parser.parser.XmlTranslator;
import net.dongliu.apk.parser.struct.xml.Attribute;
import net.dongliu.apk.parser.struct.xml.XmlCData;
import net.dongliu.apk.parser.struct.xml.XmlNamespaceEndTag;
import net.dongliu.apk.parser.struct.xml.XmlNamespaceStartTag;
import net.dongliu.apk.parser.struct.xml.XmlNodeEndTag;
import net.dongliu.apk.parser.struct.xml.XmlNodeStartTag;
import net.dongliu.apk.parser.struct.resource.ResourceTable;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.commons.ClassRemapper;
import org.objectweb.asm.commons.SimpleRemapper;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;

public final class ApkConverter {
    static final String ANDROID = "http://schemas.android.com/apk/res/android";
    private static final long MAX_APK_BYTES = 32L * 1024 * 1024;
    private static final int MAX_ENTRIES = 8192;
    private static final int MAX_MANIFEST_BYTES = 1024 * 1024;
    private static final int MAX_ASSET_BYTES = 8 * 1024 * 1024;
    private static final long MAX_ASSETS_TOTAL = 32L * 1024 * 1024;
    private static final int MAX_CLASSES = 32_768;
    private static final String[] METADATA = {
        "tachiyomi.extension.class", "tachiyomix.extensionLib", "tachiyomi.extension.nsfw", "tachiyomix.name",
        "tachiyomi.extension.factory"};
    private static final Pattern FLOAT_VALUE = Pattern.compile("\\{4:(\\d{1,10})\\}");
    private static final Map<String, String> REPLACED_CLASSES = Map.of(
        "java/text/SimpleDateFormat", "xyz/nulldev/androidcompat/replace/java/text/SimpleDateFormat");

    private ApkConverter() {}

    public static Map<String, Object> convert(Path apk, Path output) throws Exception {
        long started = System.nanoTime();
        apk = apk.toAbsolutePath().normalize();
        output = output.toAbsolutePath().normalize();
        if (Files.isSymbolicLink(apk) || !Files.isRegularFile(apk) || Files.size(apk) <= 0 || Files.size(apk) > MAX_APK_BYTES)
            throw new IllegalArgumentException("A bounded local APK is required");
        if (!output.getFileName().toString().endsWith(".jar") || Files.isSymbolicLink(output) || Files.isDirectory(output)
                || output.getParent() == null || !Files.isDirectory(output.getParent()))
            throw new IllegalArgumentException("outputPath must be a .jar file in an existing folder");
        byte[] apkBytes = Files.readAllBytes(apk);
        if (apkBytes.length > MAX_APK_BYTES) throw new IllegalArgumentException("APK exceeds byte limit");

        byte[] binaryManifest = null;
        Map<String, byte[]> assets = new TreeMap<>();
        try (ZipFile archive = new ZipFile(apk.toFile())) {
            List<? extends ZipEntry> entries = Collections.list(archive.entries());
            if (entries.size() > MAX_ENTRIES) throw new IllegalArgumentException("APK has too many entries");
            long assetBytes = 0;
            for (ZipEntry item : entries) {
                String name = item.getName();
                if (item.isDirectory()) continue;
                if (name.equals("AndroidManifest.xml")) {
                    binaryManifest = read(archive, item, MAX_MANIFEST_BYTES);
                } else if (name.startsWith("assets/")) {
                    if (name.contains("..") || name.contains("\\") || name.contains("//") || name.indexOf('\0') >= 0)
                        throw new IllegalArgumentException("Unsafe APK asset path");
                    byte[] data = read(archive, item, MAX_ASSET_BYTES);
                    assetBytes += data.length;
                    if (assetBytes > MAX_ASSETS_TOTAL) throw new IllegalArgumentException("APK assets exceed byte limit");
                    assets.put(name, data);
                }
            }
        }
        if (binaryManifest == null) throw new IllegalArgumentException("APK has no AndroidManifest.xml");
        String manifest = decodeManifest(binaryManifest);
        Map<String, String> identity = readManifest(manifest);
        String pkg = identity.get("package");
        String entry = identity.get("tachiyomi.extension.class");
        if (pkg == null || pkg.isBlank()) throw new IllegalArgumentException("APK manifest has no package");
        if (entry == null || entry.isBlank()) throw new IllegalArgumentException("Not a Tachiyomi extension: no tachiyomi.extension.class");
        long decoded = System.nanoTime();

        List<String> failedMethods = new ArrayList<>();
        BaseDexExceptionHandler errors = new BaseDexExceptionHandler() {
            @Override public void handleFileException(Exception error) {
                throw new IllegalStateException("dex2jar could not read this APK: " + error, error);
            }
            @Override public void handleMethodTranslateException(Method method, DexMethodNode node, org.objectweb.asm.MethodVisitor visitor, Exception error) {
                if (failedMethods.size() < 16) failedMethods.add(method.getOwner() + "->" + method.getName() + method.getDesc());
                else if (failedMethods.size() == 16) failedMethods.add("...");
                super.handleMethodTranslateException(method, node, visitor, error);
            }
        };
        BaseDexFileReader original = MultiDexFileReader.open(apkBytes);
        int[] restored = {0};
        BaseDexFileReader reader = new BaseDexFileReader() {
            private DexFileNode file;
            private DexFileNode file(int flags) {
                if (file == null) {
                    file = new DexFileNode();
                    original.accept(file, flags);
                    restored[0] = restoreInlinedObjectConstructors(file);
                }
                return file;
            }
            @Override public int getDexVersion() { return original.getDexVersion(); }
            @Override public List<String> getClassNames() { return original.getClassNames(); }
            @Override public void accept(DexFileVisitor visitor) { accept(visitor, 0); }
            @Override public void accept(DexFileVisitor visitor, int flags) {
                visitor.visitDexFileVersion(file(flags).dexVersion);
                file(flags).accept(visitor);
            }
            @Override public void accept(DexFileVisitor visitor, int index, int flags) {
                visitor.visitDexFileVersion(file(flags).dexVersion);
                file(flags).clzs.get(index).accept(visitor);
            }
        };
        ByteArrayOutputStream translated = new ByteArrayOutputStream(Math.min(apkBytes.length * 4, 8 * 1024 * 1024));
        Dex2jar.from(reader)
            .withExceptionHandler(errors).reUseReg(false).topoLogicalSort()
            .skipDebug(true).optimizeSynchronized(false).printIR(false)
            .noCode(false).skipExceptions(false).dontSanitizeNames(true)
            .computeFrames(true).doTranslate(translated);
        long translatedAt = System.nanoTime();

        Map<String, byte[]> translatedClasses = new LinkedHashMap<>();
        try (DataInputStream stream = new DataInputStream(new ByteArrayInputStream(translated.toByteArray()))) {
            while (stream.available() > 0) {
                byte[] name = new byte[boundedLength(stream.readInt(), 4096)];
                stream.readFully(name);
                byte[] data = new byte[boundedLength(stream.readInt(), 16 * 1024 * 1024)];
                stream.readFully(data);
                String internalName = new String(name, StandardCharsets.UTF_8);
                if (internalName.startsWith("/") || internalName.contains("..")) throw new IllegalStateException("Unsafe class name");
                if (translatedClasses.put(internalName, data) != null) throw new IllegalStateException("Duplicate class " + internalName);
                if (translatedClasses.size() > MAX_CLASSES) throw new IllegalStateException("APK has too many classes");
            }
        }
        Hierarchy hierarchy = new Hierarchy(translatedClasses);
        Map<String, byte[]> classes = new TreeMap<>();
        int minimumVersion = Integer.MAX_VALUE;
        for (Map.Entry<String, byte[]> item : translatedClasses.entrySet()) {
            byte[] fixed = fixAndroidClass(item.getValue(), hierarchy);
            minimumVersion = Math.min(minimumVersion, classVersion(fixed));
            classes.put(item.getKey() + ".class", fixed);
        }
        if (classes.isEmpty()) throw new IllegalStateException("APK contains no classes");

        Path temporary = Files.createTempFile(output.getParent(), "." + output.getFileName(), ".partial");
        try {
            try (OutputStream file = Files.newOutputStream(temporary); ZipOutputStream jar = new ZipOutputStream(file)) {
                put(jar, "AndroidManifest.xml", manifest.getBytes(StandardCharsets.UTF_8));
                for (Map.Entry<String, byte[]> item : classes.entrySet()) put(jar, item.getKey(), item.getValue());
                for (Map.Entry<String, byte[]> item : assets.entrySet()) put(jar, item.getKey(), item.getValue());
            }
            Files.move(temporary, output, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } finally {
            Files.deleteIfExists(temporary);
        }
        long finished = System.nanoTime();

        Map<String, Object> result = new LinkedHashMap<>();
        result.put("package", pkg);
        result.put("versionName", identity.get("versionName"));
        result.put("extensionLibrary", identity.get("tachiyomix.extensionLib"));
        result.put("entryClass", entry.startsWith(".") ? pkg + entry : entry);
        result.put("nsfw", "1".equals(identity.get("tachiyomi.extension.nsfw")));
        result.put("classes", classes.size());
        result.put("restoredConstructorCalls", restored[0]);
        result.put("untranslatedMethods", failedMethods);
        result.put("assets", assets.size());
        result.put("classVersion", minimumVersion);
        result.put("outputPath", output.toString());
        result.put("bytes", Files.size(output));
        result.put("seconds", (finished - started) / 1e9);
        result.put("timings", Map.of("manifest", (decoded - started) / 1e9, "dex2jar", (translatedAt - decoded) / 1e9,
            "fixAndWrite", (finished - translatedAt) / 1e9));
        return result;
    }

    static String decodeManifest(byte[] binary) {
        BinaryXmlParser parser = new BinaryXmlParser(ByteBuffer.wrap(binary), new ResourceTable());
        parser.setLocale(Locale.ROOT);
        XmlTranslator translator = new XmlTranslator();
        parser.setXmlStreamer(new XmlStreamer() {
            @Override public void onStartTag(XmlNodeStartTag tag) {
                for (Attribute attribute : tag.getAttributes().values()) {
                    Matcher raw = FLOAT_VALUE.matcher(String.valueOf(attribute.getValue()));
                    if (raw.matches()) attribute.setValue(Float.toString(Float.intBitsToFloat((int) Long.parseLong(raw.group(1)))));
                }
                translator.onStartTag(tag);
            }
            @Override public void onEndTag(XmlNodeEndTag tag) { translator.onEndTag(tag); }
            @Override public void onCData(XmlCData data) { translator.onCData(data); }
            @Override public void onNamespaceStart(XmlNamespaceStartTag tag) { translator.onNamespaceStart(tag); }
            @Override public void onNamespaceEnd(XmlNamespaceEndTag tag) { translator.onNamespaceEnd(tag); }
        });
        parser.parse();
        String xml = translator.getXml();
        if (xml == null || xml.isBlank()) throw new IllegalArgumentException("APK manifest could not be decoded");
        return xml;
    }

    static Map<String, String> readManifest(String xml) throws Exception {
        DocumentBuilderFactory parser = DocumentBuilderFactory.newInstance();
        parser.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true);
        parser.setFeature("http://xml.org/sax/features/external-general-entities", false);
        parser.setFeature("http://xml.org/sax/features/external-parameter-entities", false);
        parser.setNamespaceAware(true);
        parser.setXIncludeAware(false);
        parser.setExpandEntityReferences(false);
        Element root = parser.newDocumentBuilder().parse(new ByteArrayInputStream(xml.getBytes(StandardCharsets.UTF_8))).getDocumentElement();
        Map<String, String> values = new LinkedHashMap<>();
        values.put("package", root.getAttribute("package"));
        values.put("versionName", root.getAttributeNS(ANDROID, "versionName"));
        NodeList metadata = root.getElementsByTagName("meta-data");
        for (int i = 0; i < metadata.getLength(); i++) {
            Element item = (Element) metadata.item(i);
            String name = item.getAttributeNS(ANDROID, "name");
            for (String wanted : METADATA) if (wanted.equals(name)) values.put(name, item.getAttributeNS(ANDROID, "value"));
        }
        return values;
    }

    private static byte[] fixAndroidClass(byte[] data, Hierarchy hierarchy) {
        ClassReader reader = new ClassReader(data);
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_FRAMES) {
            @Override protected String getCommonSuperClass(String first, String second) { return hierarchy.commonSuperClass(first, second); }
        };
        ClassVisitor versionCheck = new ClassVisitor(Opcodes.ASM9, writer) {
            @Override public void visit(int version, int access, String name, String signature, String superName, String[] interfaces) {
                if ((version & 0xFFFF) < Opcodes.V1_6) throw new IllegalStateException("dex2jar produced pre-Java 6 class " + name);
                super.visit(version, access, name, signature, superName, interfaces);
            }
        };
        reader.accept(new ClassRemapper(versionCheck, new SimpleRemapper(REPLACED_CLASSES)), ClassReader.SKIP_FRAMES);
        return writer.toByteArray();
    }

    private static final class Hierarchy {
        private static final String[] UNKNOWN = {null, "false"};
        private final Map<String, String[]> types = new HashMap<>();

        Hierarchy(Map<String, byte[]> classes) {
            for (Map.Entry<String, byte[]> item : classes.entrySet()) types.put(item.getKey(), header(item.getValue()));
        }

        private static String[] header(byte[] data) {
            ClassReader reader = new ClassReader(data);
            return new String[]{reader.getSuperName(), Boolean.toString((reader.getAccess() & Opcodes.ACC_INTERFACE) != 0)};
        }

        private String[] lookup(String name) {
            return types.computeIfAbsent(name, missing -> {
                ClassLoader loader = ApkConverter.class.getClassLoader();
                try (InputStream input = loader == null ? ClassLoader.getSystemResourceAsStream(missing + ".class")
                        : loader.getResourceAsStream(missing + ".class")) {
                    return input == null ? UNKNOWN : header(input.readNBytes(4 * 1024 * 1024));
                } catch (IOException | RuntimeException error) {
                    return UNKNOWN;
                }
            });
        }

        String commonSuperClass(String first, String second) {
            if (first.equals(second)) return first;
            if (Boolean.parseBoolean(lookup(first)[1]) || Boolean.parseBoolean(lookup(second)[1])) return "java/lang/Object";
            Set<String> ancestors = new HashSet<>();
            for (String type = first; type != null && ancestors.add(type); type = lookup(type)[0]) {}
            Set<String> seen = new HashSet<>();
            for (String type = second; type != null && seen.add(type); type = lookup(type)[0])
                if (ancestors.contains(type)) return type;
            return "java/lang/Object";
        }
    }

    static int restoreInlinedObjectConstructors(DexFileNode file) {
        Map<String, DexClassNode> types = new HashMap<>();
        for (DexClassNode type : file.clzs) types.put(type.className, type);
        Set<String> restored = new HashSet<>();
        int count = 0;
        for (DexClassNode owner : file.clzs) {
            if (owner.methods == null) continue;
            for (DexMethodNode method : new ArrayList<>(owner.methods)) {
                if (method.codeNode == null) continue;
                boolean constructor = method.method.getName().equals("<init>");
                int thisRegister = method.codeNode.totalRegister - registers(method.method.getParameterTypes()) - 1;
                Map<Integer, String> allocated = new HashMap<>();
                List<DexStmtNode> code = method.codeNode.stmts;
                for (int index = 0; index < code.size(); index++) {
                    DexStmtNode statement = code.get(index);
                    if (statement instanceof TypeStmtNode && statement.op == Op.NEW_INSTANCE) {
                        allocated.put(((TypeStmtNode) statement).a, ((TypeStmtNode) statement).type);
                        continue;
                    }
                    if (!(statement instanceof MethodStmtNode)) continue;
                    MethodStmtNode invocation = (MethodStmtNode) statement;
                    Method target = invocation.method;
                    if ((statement.op != Op.INVOKE_DIRECT && statement.op != Op.INVOKE_DIRECT_RANGE)
                            || !target.getName().equals("<init>") || invocation.args.length == 0) continue;
                    int receiver = invocation.args[0];
                    String expected = allocated.remove(receiver);
                    if (expected == null && constructor && receiver == thisRegister && !target.getOwner().equals(owner.className))
                        expected = owner.superClass;
                    if (expected == null || expected.equals(target.getOwner())) continue;
                    if (!isAncestor(target.getOwner(), expected, types)) continue;
                    String[] parameters = target.getParameterTypes();
                    if (!canRestore(expected, target.getOwner(), parameters, types, restored)) continue;
                    restore(expected, target.getOwner(), parameters, types, restored);
                    code.set(index, new MethodStmtNode(statement.op, invocation.args, new Method(expected, "<init>", parameters, "V")));
                    count++;
                }
            }
        }
        return count;
    }

    private static int registers(String[] parameters) {
        return Arrays.stream(parameters).mapToInt(type -> type.equals("J") || type.equals("D") ? 2 : 1).sum();
    }

    private static boolean isAncestor(String ancestor, String type, Map<String, DexClassNode> types) {
        Set<String> seen = new HashSet<>();
        for (DexClassNode current = types.get(type); current != null && seen.add(current.className); current = types.get(current.superClass))
            if (ancestor.equals(current.superClass)) return true;
        return false;
    }

    private static String key(String type, String[] parameters) { return type + "(" + String.join("", parameters) + ")"; }

    private static boolean hasConstructor(DexClassNode type, String[] parameters) {
        return type.methods != null && type.methods.stream().anyMatch(candidate ->
            candidate.method.getName().equals("<init>") && Arrays.equals(candidate.method.getParameterTypes(), parameters));
    }

    private static boolean canRestore(String type, String ancestor, String[] parameters, Map<String, DexClassNode> types, Set<String> restored) {
        for (String current = type; !current.equals(ancestor); current = types.get(current).superClass) {
            if (restored.contains(key(current, parameters))) continue;
            if (hasConstructor(types.get(current), parameters)) return false;
        }
        return true;
    }

    private static void restore(String type, String ancestor, String[] parameters, Map<String, DexClassNode> types, Set<String> restored) {
        for (String current = type; !current.equals(ancestor); current = types.get(current).superClass) {
            if (!restored.add(key(current, parameters))) continue;
            DexClassNode node = types.get(current);
            int total = 1 + registers(parameters);
            int[] arguments = new int[total];
            for (int register = 0; register < total; register++) arguments[register] = register;
            DexMethodNode synthetic = new DexMethodNode(0x0001, new Method(current, "<init>", parameters, "V"));
            synthetic.visitCode().visitRegister(total);
            synthetic.codeNode.visitMethodStmt(total > 5 ? Op.INVOKE_DIRECT_RANGE : Op.INVOKE_DIRECT, arguments,
                new Method(node.superClass, "<init>", parameters, "V"));
            synthetic.codeNode.visitStmt0R(Op.RETURN_VOID);
            if (node.methods == null) node.methods = new ArrayList<>();
            node.methods.add(synthetic);
        }
    }

    private static int classVersion(byte[] data) { return ((data[6] & 0xFF) << 8) | (data[7] & 0xFF); }

    private static int boundedLength(int length, int maximum) throws IOException {
        if (length < 0 || length > maximum) throw new IOException("Unexpected dex2jar output");
        return length;
    }

    private static byte[] read(ZipFile archive, ZipEntry item, int maximum) throws IOException {
        if (item.getSize() > maximum) throw new IOException(item.getName() + " exceeds byte limit");
        try (InputStream input = archive.getInputStream(item)) {
            byte[] data = input.readNBytes(maximum + 1);
            if (data.length > maximum) throw new IOException(item.getName() + " exceeds byte limit");
            return data;
        }
    }

    private static void put(ZipOutputStream jar, String name, byte[] data) throws IOException {
        ZipEntry entry = new ZipEntry(name);
        entry.setTime(315532800000L);
        jar.putNextEntry(entry);
        jar.write(data);
        jar.closeEntry();
    }

    public static void main(String[] args) throws Exception {
        System.out.println(convert(Path.of(args[0]), Path.of(args[1])));
    }
}
