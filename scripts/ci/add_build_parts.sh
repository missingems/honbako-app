#!/bin/bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
parts=$(cd "$1" && pwd)
jdk=$2
case "$parts" in *" "*) echo "The folder can't have a space in its name" >&2; exit 2 ;; esac

(cd "$parts" && shasum -a 256 -c SHA256SUMS --quiet)

(cd "$parts/pictures" && find . -type f) | while IFS= read -r picture; do
    [ -f "$repo/$picture" ] || { echo "No such picture here: $picture" >&2; exit 1; }
    cp "$parts/pictures/$picture" "$repo/$picture"
done

runtime="$parts/runtime"
: > "$runtime/bundle/honbako-extension-bridge.jar"
sh "$repo/Tools/java-extensions/prepare.sh" --bridge-only --out "$runtime" --jdk "$jdk"
cat > "$repo/Honbako/LocalJavaExtensions.xcconfig" <<CONFIG
HONBAKO_JAVA_EXTENSIONS = YES
HONBAKO_EXTERNAL_SOURCES = YES
HONBAKO_JAVA_RUNTIME = $runtime
ENABLE_DEBUG_DYLIB = NO
CONFIG
echo "The pictures and the extension runtime are in."
