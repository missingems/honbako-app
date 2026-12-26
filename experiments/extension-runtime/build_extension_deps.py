import os, subprocess, sys, tempfile, zipfile
src, out = sys.argv[1], sys.argv[2]
java = sys.argv[3] if len(sys.argv) > 3 else "/opt/homebrew/opt/openjdk@27/bin/java"
here = os.path.dirname(os.path.abspath(__file__))
keep = ['kotlin/', 'kotlinx/coroutines/', 'kotlinx/serialization/', 'kotlinx/datetime/', 'okhttp3/', 'okio/', 'org/jsoup/',
        'rx/', 'uy/kohesive/', 'eu/kanade/', 'android/', 'androidx/', 'xyz/nulldev/androidcompat/', 'org/json/',
        'com/fasterxml/jackson/core/', 'com/fasterxml/jackson/databind/', 'com/fasterxml/jackson/annotation/', 'app/cash/', 'suwayomi/tachidesk/manga/impl/util/lang/JsonObjectKt',
        'org/koin/',
        'com/googlecode/d2j/util/Mutf8', 'com/googlecode/dex2jar/tools/Constants',
        'r_styles.ini', 'r_values.ini']
keep_packages = {
    'com/googlecode/d2j', 'com/googlecode/d2j/asm', 'com/googlecode/d2j/converter', 'com/googlecode/d2j/dex',
    'com/googlecode/d2j/node', 'com/googlecode/d2j/node/analysis', 'com/googlecode/d2j/node/insn',
    'com/googlecode/d2j/reader', 'com/googlecode/d2j/util/zip', 'com/googlecode/d2j/visitors',
    'com/googlecode/dex2jar/ir', 'com/googlecode/dex2jar/ir/expr', 'com/googlecode/dex2jar/ir/stmt',
    'com/googlecode/dex2jar/ir/ts', 'com/googlecode/dex2jar/ir/ts/an', 'com/googlecode/dex2jar/ir/ts/array',
    'org/objectweb/asm', 'org/objectweb/asm/commons', 'org/objectweb/asm/signature', 'org/objectweb/asm/tree',
    'net/dongliu/apk/parser/exception', 'net/dongliu/apk/parser/parser', 'net/dongliu/apk/parser/struct',
    'net/dongliu/apk/parser/struct/resource', 'net/dongliu/apk/parser/struct/xml', 'net/dongliu/apk/parser/utils',
    'net/dongliu/apk/parser/utils/xml'}
drop = ['kotlin/reflect/jvm/internal/', 'eu/kanade/tachiyomi/network/NetworkHelper', 'eu/kanade/tachiyomi/network/interceptor/CloudflareInterceptor',
        'android/util/Log.class', 'android/util/Log$', 'android/os/SystemClock.class', 'okhttp3/zstd/', 'okhttp3/brotli/Brotli.class', 'META-INF/versions/']
n, seen = 0, set()
with tempfile.TemporaryDirectory() as scratch:
    staged = os.path.join(scratch, 'staged.jar')
    with zipfile.ZipFile(src) as z, zipfile.ZipFile(staged, 'w', zipfile.ZIP_STORED) as o:
        for info in z.infolist():
            name = info.filename
            if name.endswith('/') or name in seen or any(name.startswith(d) for d in drop): continue
            if not (any(name.startswith(k) for k in keep) or (name.endswith('.class') and name.rsplit('/', 1)[0] in keep_packages)): continue
            o.writestr(name, z.read(name)); seen.add(name); n += 1
    subprocess.run([java, '-cp', src, os.path.join(here, 'host_tests', 'UpgradeLegacyClasses.java'), staged, out], check=True)
with zipfile.ZipFile(out) as z:
    legacy = [i.filename for i in z.infolist() if i.filename.endswith('.class') and int.from_bytes(z.read(i)[6:8], 'big') < 50]
if legacy:
    os.remove(out)
    sys.exit(f"classes the iOS verifier can't check: {legacy[:5]}")
print(n, "entries,", os.path.getsize(out), "bytes")
