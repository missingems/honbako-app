import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.commons.JSRInlinerAdapter;

public final class UpgradeLegacyClasses {
    private static final Map<String, String[]> TYPES = new HashMap<>();

    public static void main(String[] args) throws Exception {
        int upgraded = 0;
        try (ZipFile input = new ZipFile(args[0])) {
            for (ZipEntry entry : Collections.list(input.entries())) {
                if (!entry.getName().endsWith(".class")) continue;
                try (InputStream stream = input.getInputStream(entry)) { remember(stream.readAllBytes()); }
            }
            try (OutputStream file = Files.newOutputStream(Path.of(args[1])); ZipOutputStream output = new ZipOutputStream(file)) {
                output.setLevel(9);
                for (ZipEntry entry : Collections.list(input.entries())) {
                    byte[] data;
                    try (InputStream stream = input.getInputStream(entry)) { data = stream.readAllBytes(); }
                    if (entry.getName().endsWith(".class") && major(data) < Opcodes.V1_6) { data = upgrade(data); upgraded++; }
                    ZipEntry copy = new ZipEntry(entry.getName());
                    copy.setTime(entry.getTime());
                    output.putNextEntry(copy);
                    output.write(data);
                    output.closeEntry();
                }
            }
        }
        System.out.println(upgraded + " classes raised to Java 8");
    }

    private static int major(byte[] data) { return ((data[6] & 0xFF) << 8) | (data[7] & 0xFF); }

    private static void remember(byte[] data) {
        ClassReader reader = new ClassReader(data);
        TYPES.put(reader.getClassName(), new String[]{reader.getSuperName(), Boolean.toString((reader.getAccess() & Opcodes.ACC_INTERFACE) != 0)});
    }

    private static String[] lookup(String name) {
        return TYPES.computeIfAbsent(name, missing -> {
            try (InputStream input = ClassLoader.getSystemResourceAsStream(missing + ".class")) {
                if (input == null) return new String[]{null, "false"};
                ClassReader reader = new ClassReader(input.readAllBytes());
                return new String[]{reader.getSuperName(), Boolean.toString((reader.getAccess() & Opcodes.ACC_INTERFACE) != 0)};
            } catch (IOException error) {
                return new String[]{null, "false"};
            }
        });
    }

    private static byte[] upgrade(byte[] data) {
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_FRAMES) {
            @Override protected String getCommonSuperClass(String first, String second) {
                if (first.equals(second)) return first;
                if (Boolean.parseBoolean(lookup(first)[1]) || Boolean.parseBoolean(lookup(second)[1])) return "java/lang/Object";
                Set<String> ancestors = new HashSet<>();
                for (String type = first; type != null && ancestors.add(type); type = lookup(type)[0]) {}
                for (String type = second; type != null; type = lookup(type)[0]) if (ancestors.contains(type)) return type;
                return "java/lang/Object";
            }
        };
        ClassVisitor raise = new ClassVisitor(Opcodes.ASM9, writer) {
            @Override public void visit(int version, int access, String name, String signature, String superName, String[] interfaces) {
                super.visit(Opcodes.V1_8, access, name, signature, superName, interfaces);
            }
            @Override public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
                return new JSRInlinerAdapter(super.visitMethod(access, name, descriptor, signature, exceptions),
                    access, name, descriptor, signature, exceptions);
            }
        };
        new ClassReader(data).accept(raise, ClassReader.SKIP_FRAMES);
        return writer.toByteArray();
    }
}
