#!/bin/bash
# Fetches the Moonlight that Selucid.app is built around: moonlight-macos-enhanced, as released
# (github.com/skyhua0224/moonlight-macos-enhanced, GPLv3), into ../moonlight-enhanced-release/.
# It is used as it is: building it from source needs Xcode. To move to another version, change
# VERSION and SHA256 (shasum -a 256 of the arm64 .dmg) and delete ../moonlight-enhanced-release.
set -e
VERSION=1.3.9
SHA256=35c0f21ea5aa22e9e4bdd1c6bb0c22342c561bef26233a149669f023b165af3c
DMG=Moonlight-macOS-Enhanced-arm64.dmg
cd "$(dirname "$0")"
DIR=../moonlight-enhanced-release
mkdir -p "$DIR"
if [ -d "$DIR/MoonlightEnhanced.app" ] && [ "$(cat "$DIR/.version" 2>/dev/null)" = "$VERSION" ]; then exit 0; fi
if [ ! -f "$DIR/$DMG" ] || ! echo "$SHA256  $DIR/$DMG" | shasum -a 256 -c - >/dev/null 2>&1; then
  echo "Moonlight $VERSION 받는 중…"
  curl -fsSL -o "$DIR/$DMG" "https://github.com/skyhua0224/moonlight-macos-enhanced/releases/download/v$VERSION/$DMG"
fi
echo "$SHA256  $DIR/$DMG" | shasum -a 256 -c - >/dev/null || { echo "Moonlight: 받은 파일이 기대한 것과 다릅니다 ($DIR/$DMG)"; exit 1; }
MNT=$(mktemp -d)
hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DIR/$DMG" >/dev/null
rm -rf "$DIR/MoonlightEnhanced.app"
cp -R "$MNT/MoonlightEnhanced.app" "$DIR/"
hdiutil detach "$MNT" >/dev/null 2>&1
rmdir "$MNT" 2>/dev/null || true
echo "$VERSION" > "$DIR/.version"
