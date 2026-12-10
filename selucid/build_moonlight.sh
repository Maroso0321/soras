#!/bin/bash
# Builds the Moonlight that Selucid.app is built around: moonlight-macos-enhanced
# (github.com/skyhua0224/moonlight-macos-enhanced, GPLv3), from its source in ../moonlight-enhanced,
# with Selucid's changes on top:
#   moonlight/selucid.patch   changes to Moonlight's own code (so far: Korean as a language of its own)
#   moonlight/ko.lproj        the Korean texts (rules: moonlight/KOREAN.md, check: moonlight/strings_tool.py)
# Result: ../moonlight-enhanced/build/dd/Build/Products/Release/MoonlightEnhanced.app (arm64, not signed;
# build.sh signs the finished Selucid.app).
# Needs Xcode (xcodebuild), and for the first run Homebrew's meson, ninja and nasm (dav1d).
# To move to another Moonlight version: change VERSION, delete ../moonlight-enhanced, and remake the patch
# if it no longer applies (git -C ../moonlight-enhanced diff -- . ":!Limelight/Version.xcconfig" > moonlight/selucid.patch;
# the build itself raises the number in Version.xcconfig, which is not one of our changes).
set -e
VERSION=1.3.9
cd "$(dirname "$0")"
HERE=$PWD
SRC=../moonlight-enhanced
OUT="$SRC/build/dd/Build/Products/Release/MoonlightEnhanced.app"
mkdir -p build

# 1. The source, at the version above
if [ ! -d "$SRC/.git" ]; then
  echo "Moonlight $VERSION 소스 받는 중…"
  git clone --quiet --recursive --depth 1 --branch "v$VERSION" \
    https://github.com/skyhua0224/moonlight-macos-enhanced.git "$SRC"
fi

# 2. What it is built with (as Moonlight's README says): FFmpeg, Opus and SDL2 as released for it
#    (Xcode checks their signature), dav1d and libcrypto from source by Moonlight's own scripts
if [ ! -d "$SRC/xcframeworks/FFmpeg.xcframework" ]; then
  echo "Moonlight 라이브러리 받는 중…"
  ZIP=$(mktemp -d)/xcframeworks.zip
  curl -fsSL -o "$ZIP" "https://github.com/coofdy/moonlight-mobile-deps/releases/download/latest/moonlight-apple-xcframeworks.zip"
  unzip -o -q "$ZIP" -d "$SRC/xcframeworks/"
  rm -f "$ZIP"
fi
if [ ! -f "$SRC/xcframeworks/dav1d/lib/libdav1d.a" ]; then
  for tool in meson ninja nasm; do
    command -v $tool >/dev/null || { echo "$tool 이(가) 없습니다: brew install meson ninja nasm"; exit 1; }
  done
fi
(cd "$SRC" && scripts/build_dav1d.sh >/dev/null && scripts/build_openssl.sh >/dev/null) \
  || { echo "dav1d / OpenSSL 빌드 실패 ($SRC/scripts/build_dav1d.sh, build_openssl.sh 를 직접 실행해 보세요)"; exit 1; }

# 3. Selucid's changes: the patch (once), and the Korean texts (every time)
if git -C "$SRC" apply --check "$HERE/moonlight/selucid.patch" 2>/dev/null; then
  git -C "$SRC" apply "$HERE/moonlight/selucid.patch"
elif ! git -C "$SRC" apply --reverse --check "$HERE/moonlight/selucid.patch" 2>/dev/null; then
  echo "moonlight/selucid.patch 가 이 Moonlight 소스에 맞지 않습니다"; exit 1
fi
python3 moonlight/strings_tool.py check "$SRC" > build/korean.log || { tail -20 build/korean.log; echo "한국어 번역 검사 실패 (build/korean.log)"; exit 1; }
mkdir -p "$SRC/Limelight/macOS/ko.lproj"
cp moonlight/ko.lproj/*.strings "$SRC/Limelight/macOS/ko.lproj/"

# The plain Moonlight app this builds is only a part for Selucid, never an app of its own: macOS must not
# know it as one (it once opened it by itself, and its updater then offered to replace it with a newer
# Moonlight). Its update keys are gone from its Info.plist (selucid.patch), and it is taken off macOS's app list.
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
forget_plain_app() {
  [ -d "$OUT" ] || return 0
  "$LSREG" -u "$OUT" >/dev/null 2>&1 || true
  "$LSREG" -u "$OUT/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app" >/dev/null 2>&1 || true
}
trap forget_plain_app EXIT

# 4. Build, unless nothing has changed since the last build
STAMP=$( { echo "$VERSION"; cat moonlight/selucid.patch moonlight/ko.lproj/*.strings; git -C "$SRC" diff -- . ':!Limelight/Version.xcconfig'; } | shasum -a 256 | cut -d' ' -f1)
if [ -d "$OUT" ] && [ "$(cat build/moonlight.stamp 2>/dev/null)" = "$STAMP" ]; then exit 0; fi
echo "Moonlight $VERSION 빌드 중… (처음에는 몇 분 걸립니다)"
(cd "$SRC" && xcodebuild -project Moonlight.xcodeproj -scheme "Moonlight for macOS" -configuration Release \
  -derivedDataPath build/dd -destination "platform=macOS,arch=arm64" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build) > build/moonlight.log 2>&1 \
  || { grep -E "error:|BUILD FAILED" build/moonlight.log | head -20; echo "Moonlight 빌드 실패 (build/moonlight.log)"; exit 1; }
[ -d "$OUT" ] || { echo "Moonlight 빌드 결과가 없습니다: $OUT"; exit 1; }
echo "$STAMP" > build/moonlight.stamp
