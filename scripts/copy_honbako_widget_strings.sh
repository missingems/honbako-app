#!/bin/sh
set -eu

HONBAKO_TRANSLATION_SOURCE="${SRCROOT}/Honbako/App/Resources/Localization"
HONBAKO_RESOURCE_DESTINATION="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
case "${HONBAKO_RESOURCE_DESTINATION}/" in
    *.appex/*) ;;
    *) echo "Honbako widget localization destination must be an assembled app extension." >&2; exit 1 ;;
esac
for HONBAKO_LOCALE in en ja zh-Hans zh-Hant fr; do
    mkdir -p "${HONBAKO_RESOURCE_DESTINATION}/${HONBAKO_LOCALE}.lproj"
    /usr/bin/plutil -convert binary1 -o "${HONBAKO_RESOURCE_DESTINATION}/${HONBAKO_LOCALE}.lproj/Localizable.strings" "${HONBAKO_TRANSLATION_SOURCE}/${HONBAKO_LOCALE}.lproj/Localizable.strings"
done
for HONBAKO_LOCALE in en fr; do
    /usr/bin/plutil -convert binary1 -o "${HONBAKO_RESOURCE_DESTINATION}/${HONBAKO_LOCALE}.lproj/Localizable.stringsdict" "${HONBAKO_TRANSLATION_SOURCE}/${HONBAKO_LOCALE}.lproj/Localizable.stringsdict"
done
