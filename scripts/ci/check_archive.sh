#!/bin/bash
set -euo pipefail
apps=("$1"/Products/Applications/*.app)
app=${apps[0]}
runtime="$2/runtime/bundle"
stop() { echo "::error::$1"; exit 1; }

rights=$(codesign -d --entitlements - --xml "$app" 2>/dev/null)
for right in aps-environment com.apple.developer.icloud-services com.apple.security.application-groups; do
    [[ "$rights" == *"$right"* ]] || stop "The archive is missing $right"
done
for file in honbako-extension-bridge.jar honbako-extension-deps.jar jre/lib/modules; do
    cmp -s "$runtime/$file" "$app/$file" || stop "The extension runtime's $file is missing or different"
done
for file in SOURCES.txt openjdk/LICENSE patches; do
    [ -e "$app/JavaRuntimeLicenses/$file" ] || stop "The runtime's licences are missing $file"
done
for name in HonbakoRevenueCatAPIKey GADApplicationIdentifier HonbakoAdUnitID; do
    value=$(/usr/libexec/PlistBuddy -c "Print :$name" "$app/Info.plist" 2>/dev/null || true)
    [ -n "$value" ] || stop "$name is missing"
    [[ "$value" != *3940256099942544* ]] || stop "$name is Google's test account"
done
[ -z "$(find "$app" -name '*.xcconfig' -o -name '*.p8' -o -name '*.p12')" ] || stop "A settings or key file is inside the app"
echo "The archive has its rights, the extension runtime with its licences, and its accounts."
