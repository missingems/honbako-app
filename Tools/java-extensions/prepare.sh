#!/bin/sh
set -eu

repo=$(cd "$(dirname "$0")/../.." && pwd)
jvmios=""
bridge_only=""
suwayomi="$HOME/Applications/Suwayomi-Server/bin/Suwayomi-Server.jar"
jdk="/opt/homebrew/opt/openjdk@27"
out="$HOME/Library/Developer/HonbakoJavaRuntime"
modules="java.base,java.desktop,java.logging,java.sql,java.xml,jdk.charsets,jdk.crypto.ec,jdk.localedata,jdk.unsupported,jdk.zipfs"
full_modules="java.base,java.desktop,java.logging,java.management,java.naming,java.net.http,java.prefs,java.scripting,java.sql,java.xml,jdk.charsets,jdk.crypto.ec,jdk.dynalink,jdk.localedata,jdk.management,jdk.unsupported,jdk.zipfs"
while [ $# -gt 0 ]; do
    case "$1" in
        --openj9) jvmios=$2; shift 2 ;;
        --bridge-only) bridge_only=yes; shift ;;
        --full-modules) modules=$full_modules; shift ;;
        --suwayomi) suwayomi=$2; shift 2 ;;
        --jdk) jdk=$2; shift 2 ;;
        --out) out=$2; shift 2 ;;
        --off) rm -f "$repo/Honbako/LocalJavaExtensions.xcconfig"; echo "Java extensions turned off for this checkout."; exit 0 ;;
        *) echo "Unknown option $1" >&2; exit 2 ;;
    esac
done

mkdir -p "$out"
out=$(cd "$out" && pwd)

java="$repo/experiments/extension-runtime/java"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
build_bridge() {
    (cd "$java" && "$jdk/bin/javac" --release 21 -nowarn -d "$work/classes" -cp "$1" @bridge-sources.txt)
    "$jdk/bin/jar" cf "$2" -C "$work/classes" .
}
if [ -n "$bridge_only" ]; then
    bridge="$out/bundle/honbako-extension-bridge.jar"
    [ -f "$bridge" ] || { echo "No runtime in $out yet: run this with --openj9 first" >&2; exit 1; }
    build_bridge "$out/bundle/honbako-extension-deps.jar" "$work/bridge.jar"
    cp -p "$bridge" "$out/honbako-extension-bridge.previous.jar"
    mv -f "$work/bridge.jar" "$bridge"
    echo "Extension bridge refreshed in $out/bundle."
    exit 0
fi
[ -n "$jvmios" ] || { echo "Pass --openj9 <oneechan-runtime/jvm-ios>" >&2; exit 2; }
jvmios=$(cd "$jvmios" && pwd)
src="$jvmios/work/openj9-jdk21"
build="$src/build/ios-aarch64-openj9-release"
macjdk="$src/build/macosx-aarch64-openj9-release/images/jdk"
[ -f "$build/vm/runtime/libj9vm29.dylib" ] || { echo "No OpenJ9 device build: run build-openj9-ios.sh iphoneos in $jvmios" >&2; exit 1; }
[ -x "$macjdk/bin/jlink" ] || { echo "No OpenJ9 macOS build: run build-openj9-macos.sh in $jvmios" >&2; exit 1; }
[ -f "$suwayomi" ] || { echo "Missing Suwayomi Server JAR: $suwayomi (pass --suwayomi)" >&2; exit 1; }
[ -x "$jdk/bin/javac" ] || { echo "Missing a JDK 21 or newer at $jdk (pass --jdk)" >&2; exit 1; }
case "$out" in *" "*) echo "The runtime folder can't contain spaces: $out (pass --out)" >&2; exit 2 ;; esac

python3 -I "$jvmios/prelink-openj9-ios.py" iphoneos "$build" "$out/prelinked" >&2
python3 -I "$repo/Tools/java-extensions/scrub_home_paths.py" "$out/prelinked/libopenj9.a" >&2
mkdir -p "$out/include"
cp -R "$macjdk/include/." "$out/include/"

bundle="$out/bundle"
rm -rf "$bundle"
mkdir -p "$bundle"
"$jvmios/jlink-ios.sh" iphoneos "$bundle/jre" "$modules"
find "$bundle/jre" -type l | while read -r link; do cp -L "$link" "$link.tmp" && mv -f "$link.tmp" "$link"; done

licenses="$bundle/licenses"
mkdir -p "$licenses/openj9" "$licenses/omr" "$licenses/openjdk" "$licenses/libffi" "$licenses/zlib" "$licenses/patches"
cp "$src/openj9/LICENSE" "$src/openj9/NOTICES.md" "$src/openj9/epl-2.0.html" "$licenses/openj9/"
cp "$src/omr/LICENSE" "$src/omr/NOTICE.md" "$licenses/omr/"
cp "$src/LICENSE" "$src/ASSEMBLY_EXCEPTION" "$src/ADDITIONAL_LICENSE_INFO" "$src/openj9-openjdk-notices" "$licenses/openjdk/"
cp "$src/openj9/runtime/libffi/LICENSE" "$licenses/libffi/LICENSE"
sed -n '/^  Copyright (C)/,/^  Jean-loup Gailly/p' "$src/openj9/runtime/include/zlib.h" | sed 's/^  //' > "$licenses/zlib/LICENSE"
{
    echo "Eclipse OpenJ9 $(git -C "$src/openj9" rev-parse HEAD) and Eclipse OMR $(git -C "$src/omr" rev-parse HEAD), used under Apache-2.0."
    echo "OpenJDK class library ibmruntimes/openj9-openjdk-jdk21 $(git -C "$src" rev-parse HEAD), GPLv2 with the Classpath Exception."
    echo "Built with the patches in patches/, from github.com/leros1337/oneechan-runtime jvm-ios/patches/openj9."
} > "$licenses/SOURCES.txt"
cp "$jvmios/patches/openj9/"*.patch "$licenses/patches/"

build_bridge "$suwayomi" "$bundle/honbako-extension-bridge.jar"
python3 "$repo/experiments/extension-runtime/build_extension_deps.py" "$suwayomi" "$bundle/honbako-extension-deps.jar" "$jdk/bin/java"
python3 -I "$repo/experiments/extension-runtime/collect_extension_notices.py" "$suwayomi" "$licenses/extension-libraries"

cat > "$repo/Honbako/LocalJavaExtensions.xcconfig" <<CONFIG
// Written by Tools/java-extensions/prepare.sh. Git-ignored.
HONBAKO_JAVA_EXTENSIONS = YES
// Extensions fetch from third-party sites: only the external-sources variant has them.
HONBAKO_EXTERNAL_SOURCES = YES
HONBAKO_JAVA_RUNTIME = $out
HONBAKO_JAVA_LINK = $(cat "$out/prelinked/link-flags.txt")
// The JDK's natives are found with dlsym in the main executable.
ENABLE_DEBUG_DYLIB = NO
CONFIG
echo "Java runtime ready in $out; device builds of this checkout now include it."
