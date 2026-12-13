#!/usr/bin/env bash
# Lokaler Build-Einstieg für Apple Silicon; keine Änderung an REDHome-Freigaben.
set -euo pipefail
fail() { echo "FEHLER: $*" >&2; exit 1; }
usage() {
  echo "Aufruf: bash scripts/redhome-simulator.sh prepare | build|run|test <Simulator-UUID>"
  echo "prepare erzeugt Frameworks und Xcode-Projekt; run installiert und startet; test sammelt XCUITest-Bilder."
}
action="${1:-}"
case "$action" in
  -h|--help) usage; exit 0 ;;
  prepare) [[ $# -eq 1 ]] || { usage; exit 2; } ;;
  build|run|test)
    [[ $# -eq 2 && "$2" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]] || { usage; exit 2; }
    udid="$2" ;;
  *) usage >&2; exit 2 ;;
esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export PATH="$HOME/.cargo/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || fail "Apple Silicon macOS erforderlich"
for tool in git xcodebuild xcrun xcodegen cmake rustup cargo rustc python3 swiftc shasum; do
  command -v "$tool" >/dev/null || fail "$tool fehlt im PATH; lokal bereitstellen"
done
export JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 21)}"
[[ -x "$JAVA_HOME/bin/java" ]] || fail "JDK 21 fehlt"
"$JAVA_HOME/bin/java" -version 2>&1 | grep -E 'version "21([.]|")' >/dev/null || fail "JDK 21 erforderlich"
for target in aarch64-apple-darwin aarch64-apple-ios-sim; do
  rustup target list --installed | grep -Fxq "$target" || fail "Rust-Ziel fehlt: $target"
done
xcrun metal --version >/dev/null 2>&1 || fail "Metal-Toolchain lokal bereitstellen: bash scripts/ensure-metal-toolchain.sh"
if [[ "$action" != prepare ]]; then
  xcrun simctl list -j devices available | python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
if not any("iOS" in runtime and x["udid"].lower()==sys.argv[1].lower() and x.get("isAvailable") for runtime,devices in d.items() for x in devices):
    sys.exit("iOS-Simulator nicht verfügbar")
' "$udid"
fi
revision="$(git rev-parse --short=12 HEAD)"
if ! git diff --quiet HEAD -- || [[ -n "$(git ls-files --others --exclude-standard)" ]]; then
  revision="$revision-dirty"
fi
echo "REDBIT_BUILD_REVISION=$revision"
df -h "$ROOT"
export BBT_IOS_NATIVE_VARIANT=simulator
export BBT_IOS_FRAMEWORK_CACHE_DIR="${BBT_IOS_FRAMEWORK_CACHE_DIR:-$HOME/.cache/bbt-bit/ios-frameworks}"
mkdir -p "$BBT_IOS_FRAMEWORK_CACHE_DIR"
lock="$BBT_IOS_FRAMEWORK_CACHE_DIR/.redhome-simulator.lock"
mkdir "$lock" 2>/dev/null || fail "Simulator-Build bereits aktiv; bei Absturz Lock lokal prüfen"
trap 'rmdir "$lock"' EXIT
# Keine Installation von Tools oder globalen Änderungen am Rechner.
python3 scripts/verify-automix-model-sources.py
bash scripts/check-network-errors.sh
bash scripts/ci-ios-native-cache.sh kotlin
bash scripts/ci-ios-native-cache.sh rust
for framework in RedBitShared NativeCoreFFI; do
  python3 -c '
import plistlib,sys
with open(sys.argv[1],"rb") as f: libs=plistlib.load(f)["AvailableLibraries"]
if not any(x.get("SupportedPlatform")=="ios" and x.get("SupportedPlatformVariant")=="simulator" and "arm64" in x["SupportedArchitectures"] for x in libs):
    sys.exit("arm64 Simulator-Slice fehlt: "+sys.argv[1])
' "AppleApp/Frameworks/$framework.xcframework/Info.plist"
done
test -s AppleApp/Generated/NativeCore.swift
xcodegen generate --spec AppleApp/project.yml
test -d AppleApp/RedBit.xcodeproj
if [[ "$action" == prepare ]]; then echo "REDBIT_PREPARE_OK"; exit 0; fi

output="$ROOT/build/redhome-simulator"
mkdir -p "$output"
result="$(mktemp -d "$output/run.XXXXXXXX")"
derived="$output/DerivedData"
printf '%s\n' "$revision" > "$result/revision.txt"
echo "REDBIT_RESULT_DIR=$result"
args=(-project AppleApp/RedBit.xcodeproj -scheme RedBit -configuration Debug -sdk iphonesimulator -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$derived" -resultBundlePath "$result/Test.xcresult" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILATION_CACHE_ENABLE_CACHING=YES "REDBIT_BUILD_REVISION=$revision")
boot() {
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b
}
if [[ "$action" == test ]]; then
  boot
  status=0
  xcodebuild "${args[@]}" test 2>&1 | tee "$result/xcodebuild.log" || status=$?
  if [[ -d "$result/Test.xcresult" ]]; then
    mkdir -p "$result/screenshots"
    xcrun xcresulttool export attachments --path "$result/Test.xcresult" --output-path "$result/screenshots" || echo "WARNUNG: Testanhänge fehlen" >&2
    xcrun xcresulttool get test-results summary --path "$result/Test.xcresult" --compact > "$result/summary.json" || echo "WARNUNG: Testübersicht fehlt" >&2
  fi
  xcrun simctl io "$udid" screenshot "$result/last-screen.png" || echo "WARNUNG: Simulatorbild fehlt" >&2
  exit "$status"
fi
xcodebuild "${args[@]}" build 2>&1 | tee "$result/xcodebuild.log"
app="$derived/Build/Products/Debug-iphonesimulator/RedBit.app"
test -d "$app"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")" == com.babat.bbtbit ]] || fail "Falsche Bundle-ID"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :RedBitRevision' "$app/Info.plist")" == "$revision" ]] || fail "Falsche Build-Revision"
if [[ "$action" == run ]]; then
  boot
  # Kein Löschen, kein Reset, keine Installation auf physischen Geräten.
  xcrun simctl install "$udid" "$app"
  xcrun simctl launch "$udid" com.babat.bbtbit
  xcrun simctl io "$udid" screenshot "$result/last-screen.png"
fi
echo "REDBIT_BUILD_OK=$app"
