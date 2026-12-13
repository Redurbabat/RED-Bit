#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/scripts"
cp "$ROOT/scripts/ci-ios-native-cache.sh" "$ROOT/scripts/redhome-simulator.sh" "$tmp/scripts/"
cd "$tmp"
bash -n scripts/ci-ios-native-cache.sh
bash -n scripts/redhome-simulator.sh
bash scripts/redhome-simulator.sh --help
if bash scripts/redhome-simulator.sh run invalid; then exit 5; fi
mkdir -p tools shared native-core
for t in xcodebuild java rustc cargo; do printf '#!/usr/bin/env bash\necho fixture\n' > "tools/$t"; done
printf '#!/usr/bin/env bash\nshift 2\nexec sha256sum "$@"\n' > tools/shasum
cat > scripts/build-shared-framework.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p AppleApp/Frameworks/RedBitShared.xcframework
printf '%s\n' "$CONFIG" > AppleApp/Frameworks/RedBitShared.xcframework/config
EOF
cat > scripts/build-native-core.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p AppleApp/Frameworks/NativeCoreFFI.xcframework AppleApp/Generated
printf '%s\n' "$NATIVE_TARGETS" > AppleApp/Frameworks/NativeCoreFFI.xcframework/targets
echo fixture > AppleApp/Generated/NativeCore.swift
EOF
chmod +x tools/* scripts/*.sh
export PATH="$PWD/tools:$PATH" JAVA_HOME="$PWD/tools" BBT_IOS_FRAMEWORK_CACHE_DIR="$PWD/cache"
git init -q
git add scripts
for kind in kotlin rust; do
  BBT_IOS_NATIVE_VARIANT=device bash scripts/ci-ios-native-cache.sh "$kind" | grep "BBT_NATIVE_CACHE_MISS=$kind"
  BBT_IOS_NATIVE_VARIANT=simulator bash scripts/ci-ios-native-cache.sh "$kind" | grep "BBT_NATIVE_CACHE_MISS=$kind"
  BBT_IOS_NATIVE_VARIANT=simulator bash scripts/ci-ios-native-cache.sh "$kind" | grep "BBT_NATIVE_CACHE_HIT=$kind"
done
grep -Fx debug AppleApp/Frameworks/RedBitShared.xcframework/config
grep -Fx 'aarch64-apple-darwin aarch64-apple-ios-sim' AppleApp/Frameworks/NativeCoreFFI.xcframework/targets
for kind in kotlin rust; do
  BBT_IOS_NATIVE_VARIANT=device bash scripts/ci-ios-native-cache.sh "$kind" | grep "BBT_NATIVE_CACHE_HIT=$kind"
done
grep -Fx release AppleApp/Frameworks/RedBitShared.xcframework/config
grep -Fx 'aarch64-apple-darwin aarch64-apple-ios' AppleApp/Frameworks/NativeCoreFFI.xcframework/targets
if BBT_IOS_NATIVE_VARIANT=wrong bash scripts/ci-ios-native-cache.sh rust; then exit 6; fi
echo REDHOME_FIXTURE_OK
