package com.missingems.honbako.runtime;

import com.googlecode.d2j.dex.Dex2jar;
import com.googlecode.d2j.reader.MultiDexFileReader;
import com.googlecode.d2j.reader.BaseDexFileReader;
import com.googlecode.d2j.reader.Op;
import com.googlecode.d2j.Method;
import com.googlecode.d2j.node.*;
import com.googlecode.d2j.node.insn.*;
import com.googlecode.d2j.visitors.DexFileVisitor;
import com.googlecode.dex2jar.tools.BaksmaliBaseDexExceptionHandler;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;
import net.dongliu.apk.parser.ApkFile;
import suwayomi.tachidesk.manga.impl.util.BytecodeEditor;

public final class ApkConversionProbe {
    public static void main(String[] args) throws Exception {
        Path apk = Paths.get(args[0]).toAbsolutePath();
        Path output = Paths.get(args[1]).toAbsolutePath();
        if (!Files.isRegularFile(apk) || Files.size(apk) > 16 * 1024 * 1024) throw new IllegalArgumentException("Unexpected probe APK");
        if (Files.exists(output)) throw new IllegalArgumentException("Refusing to overwrite an existing converted JAR");
        String manifest;
        try (ApkFile parsed = new ApkFile(apk.toFile())) { manifest = parsed.getManifestXml(); }
        if (manifest == null || manifest.isBlank()) throw new IllegalArgumentException("APK manifest could not be decoded");
        BaksmaliBaseDexExceptionHandler errors = new BaksmaliBaseDexExceptionHandler();
        BaseDexFileReader original = MultiDexFileReader.open(Files.readAllBytes(apk));
        DexFileNode dex = new DexFileNode();
        original.accept(dex);
        int restored = ApkConverter.restoreInlinedObjectConstructors(dex);
        BaseDexFileReader normalized = new BaseDexFileReader() {
            public int getDexVersion() { return original.getDexVersion(); }
            public List<String> getClassNames() { return dex.clzs.stream().map(type -> type.className).toList(); }
            public void accept(DexFileVisitor visitor) { dex.accept(visitor); }
            public void accept(DexFileVisitor visitor, int flags) { dex.accept(visitor); }
            public void accept(DexFileVisitor visitor, int index, int flags) { dex.clzs.get(index).accept(visitor); }
        };
        Dex2jar.from(normalized)
            .withExceptionHandler(errors).reUseReg(false).topoLogicalSort()
            .skipDebug(true).optimizeSynchronized(false).printIR(false)
            .noCode(false).skipExceptions(false).dontSanitizeNames(true)
            .computeFrames(true).to(output);
        if (errors.hasException()) {
            errors.dump(output.resolveSibling(output.getFileName() + ".conversion-errors.txt"), new String[0]);
            throw new IllegalStateException("Dex2jar reported a translation error; generated stubs are not accepted");
        }
        BytecodeEditor.INSTANCE.fixAndroidClasses(output);
        Map<String, byte[]> resources = new LinkedHashMap<>();
        try (ZipFile archive = new ZipFile(apk.toFile())) {
            for (ZipEntry item : Collections.list(archive.entries())) {
                String name = item.getName();
                if (item.isDirectory() || name.equals("AndroidManifest.xml") || name.endsWith(".dex")) continue;
                String upper = name.toUpperCase(Locale.ROOT);
                if (upper.startsWith("META-INF/") && (upper.endsWith(".RSA") || upper.endsWith(".DSA")
                    || upper.endsWith(".EC") || upper.endsWith(".SF") || upper.endsWith("MANIFEST.MF"))) continue;
                if (name.startsWith("/") || name.contains("..") || item.getSize() > 8 * 1024 * 1024) throw new IllegalArgumentException("Unsafe APK resource");
                try (var input = archive.getInputStream(item)) { resources.put(name, input.readAllBytes()); }
            }
        }
        resources.put("AndroidManifest.xml", manifest.getBytes(StandardCharsets.UTF_8));
        try (FileSystem archive = FileSystems.newFileSystem(output)) {
            for (Map.Entry<String, byte[]> item : resources.entrySet()) {
                Path target = archive.getPath("/" + item.getKey());
                if (target.getParent() != null) Files.createDirectories(target.getParent());
                Files.write(target, item.getValue());
            }
        }
        System.out.println("Converted actual APK DEX to an unsigned JAR; translation errors: zero; restored R8 constructor calls: "
            + restored + "; signature verification: not performed");
    }
}
