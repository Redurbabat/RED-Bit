#!/usr/bin/env bash
# Prüft FullFrameArtwork (Player-Cover im Originalformat) ohne Simulator und ohne Netzwerk.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun swiftc -module-cache-path "$out/cache" -o "$out/artwork-verify" \
  "$repo/AppleApp/Sources/UI/FullFrameArtwork.swift" \
  "$repo/scripts/artwork-verify/main.swift"
"$out/artwork-verify"
