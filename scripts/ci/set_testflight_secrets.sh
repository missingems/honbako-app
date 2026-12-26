#!/bin/bash
set -euo pipefail
[ $# -eq 1 ] || { echo "usage: $0 OWNER/NAME" >&2; exit 64; }
repository=$1
here=$(cd "$(dirname "$0")/../.." && pwd)
gh api "repos/$repository/environments/testflight" > /dev/null \
    || { echo "Make the testflight environment first: see docs/TESTFLIGHT.md" >&2; exit 1; }
put() { gh secret set "$1" --repo "$repository" --env testflight > /dev/null && echo "  $1 is set."; }

ask() {
    local answer
    if [ "${3:-}" = hidden ]; then read -rsp "$2: " answer; echo; else read -rp "$2: " answer; fi
    [ -n "$answer" ] || { echo "  $1 left as it is."; return 0; }
    printf '%s' "$answer" | put "$1"
}

ask_file() {
    local answer
    read -rp "$2: " answer
    [ -n "$answer" ] || { echo "  $1 left as it is."; return 0; }
    answer=${answer/#\~/$HOME}
    answer=${answer//\\ / }
    answer=${answer%"${answer##*[! ]}"}
    [ -s "$answer" ] || { echo "No such file: $answer" >&2; exit 1; }
    if [ "${3:-}" = base64 ]; then base64 -i "$answer" | put "$1"; else put "$1" < "$answer"; fi
}

echo "Files can be dragged into this window."
ask_file ASC_KEY_P8 "App Store Connect key, the .p8 file"
ask ASC_KEY_ID "Its key ID"
ask ASC_ISSUER_ID "The issuer ID above the keys" hidden
ask_file APPLE_DEVELOPMENT_P12_BASE64 "Apple Development certificate, the .p12 file" base64
ask APPLE_DEVELOPMENT_P12_PASSWORD "Its password" hidden
ask APPLE_TEAM_ID "Apple team ID"
ask TESTFLIGHT_GROUP "Internal testers' group"
accounts="$here/Honbako/LocalAccounts.xcconfig"
if [ -s "$accounts" ]; then put LOCAL_ACCOUNTS < "$accounts"; else ask_file LOCAL_ACCOUNTS "LocalAccounts.xcconfig"; fi

parts=$(gh variable get BUILD_PARTS_REPOSITORY --repo "$repository")
read -rp "Make a new read-only key for $parts? (y/n) " answer
if [ "$answer" = y ]; then
    folder=$(mktemp -d)
    trap 'rm -rf "$folder"' EXIT
    ssh-keygen -q -t ed25519 -N "" -C "TestFlight workflow" -f "$folder/key"
    gh repo deploy-key add "$folder/key.pub" --repo "$parts" --title "TestFlight workflow" > /dev/null
    put BUILD_PARTS_KEY < "$folder/key"
fi
echo "Done."
