#!/bin/sh
set -eu
dest="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
mkdir -p "$dest/Licenses"
for text in LICENSE ADDITIONAL-PERMISSION.md THIRD-PARTY-LICENSES.txt; do
    cp "${SRCROOT}/$text" "$dest/Licenses/$text"
done
rm -rf "$dest/lib/lib" "$dest/lib/conf"
rmdir "$dest/lib" 2>/dev/null || true
if [ "${HONBAKO_JAVA_ON_DEVICE:-${HONBAKO_JAVA_EXTENSIONS:-NO}}" != YES ] || [ "${PLATFORM_NAME}" != iphoneos ]; then
    rm -rf "$dest/jre" "$dest/JavaRuntimeLicenses" \
           "$dest/honbako-extension-bridge.jar" "$dest/honbako-extension-deps.jar"
    exit 0
fi
bundle="${HONBAKO_JAVA_RUNTIME:-}/bundle"
for item in jre/lib/modules jre/lib/options.default jre/lib/security/cacerts licenses/SOURCES.txt \
            honbako-extension-bridge.jar honbako-extension-deps.jar; do
    if [ ! -e "$bundle/$item" ]; then
        echo "error: Java runtime file missing: $bundle/$item. Run Tools/java-extensions/prepare.sh." >&2
        exit 1
    fi
done
rsync -a --delete "$bundle/jre/" "$dest/jre/"
rsync -a --delete "$bundle/licenses/" "$dest/JavaRuntimeLicenses/"
rsync -a "$bundle/honbako-extension-bridge.jar" "$bundle/honbako-extension-deps.jar" "$dest/"
