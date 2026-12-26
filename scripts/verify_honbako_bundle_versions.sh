#!/bin/zsh
set -euo pipefail

if (( $# < 2 )); then
  print -u2 "usage: $0 <xcarchive|app|ipa|export dir> <version> [build]"
  exit 64
fi

target=${1%/}
want_version=$2
want_build=${3:-}
plistbuddy=/usr/libexec/PlistBuddy
workdir=""
trap '[[ -n $workdir ]] && rm -rf "$workdir"' EXIT

read_key() { $plistbuddy -c "Print :$2" "$1" 2>/dev/null || print -- "<missing>"; }

if [[ -d $target && $target != *.xcarchive && $target != *.app ]]; then
  ipas=("$target"/*.ipa(N))
  (( ${#ipas} == 1 )) || { print -u2 "FAIL: expected one .ipa in $target, found ${#ipas}"; exit 1; }
  target=${ipas[1]}
fi

case $target in
  *.xcarchive)
    apps=("$target"/Products/Applications/*.app(N))
    ;;
  *.ipa)
    workdir=$(mktemp -d "${TMPDIR:-/tmp}/honbako-ipa.XXXXXX")
    unzip -q "$target" 'Payload/*' -d "$workdir"
    apps=("$workdir"/Payload/*.app(N))
    ;;
  *.app)
    apps=("$target")
    ;;
  *)
    print -u2 "FAIL: $target is not an .xcarchive, .app, .ipa or export folder"
    exit 1
    ;;
esac

(( ${#apps} == 1 )) || { print -u2 "FAIL: expected one .app in $target, found ${#apps}"; exit 1; }
app=${apps[1]}
app_version=$(read_key "$app/Info.plist" CFBundleShortVersionString)
app_build=$(read_key "$app/Info.plist" CFBundleVersion)
failures=0

print "${app:t}: $app_version ($app_build)"
if [[ $app_version != "$want_version" ]]; then
  print -u2 "FAIL: app version is $app_version, expected $want_version"
  (( ++failures ))
fi
if [[ -n $want_build && $app_build != "$want_build" ]]; then
  print -u2 "FAIL: app build is $app_build, expected $want_build"
  (( ++failures ))
fi

if [[ $target == *.xcarchive ]]; then
  archived=$(read_key "$target/Info.plist" ApplicationProperties:CFBundleShortVersionString)
  if [[ $archived != "$app_version" ]]; then
    print -u2 "FAIL: archive records version $archived, app has $app_version"
    (( ++failures ))
  fi
fi

extensions=("$app"/**/*.appex(N/))
for appex in $extensions; do
  version=$(read_key "$appex/Info.plist" CFBundleShortVersionString)
  build=$(read_key "$appex/Info.plist" CFBundleVersion)
  print "  ${appex#$app/}: $version ($build)"
  if [[ $version != "$app_version" || $build != "$app_build" ]]; then
    print -u2 "FAIL: ${appex:t} is $version ($build), app is $app_version ($app_build)"
    (( ++failures ))
  fi
done

if (( failures )); then
  print -u2 "$failures version check(s) failed"
  exit 1
fi
print "OK: app and ${#extensions} extension(s) are $app_version ($app_build)"
