#!/bin/bash
# Fetches scrcpy (https://github.com/Genymobile/scrcpy, Apache-2.0) for build.sh: the project's own
# release for Apple-silicon Macs. That release runs by itself (its libraries are built in) and comes
# with the server file it puts on the phone, so nothing from Homebrew is needed in the finished app.
# The download is checked against the checksum list published with the release.
# Result: ../scrcpy-release/ (scrcpy, scrcpy-server, icon.png, adb, LICENSE ...), ignored by git.
set -e
cd "$(dirname "$0")"
VERSION=5.0.1
NAME=scrcpy-macos-aarch64-v$VERSION
DEST=../scrcpy-release
BASE=https://github.com/Genymobile/scrcpy/releases/download/v$VERSION

if [ -x "$DEST/scrcpy" ] && [ "$(cat "$DEST/VERSION" 2>/dev/null)" = "$VERSION" ]; then exit 0; fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
echo "fetching scrcpy $VERSION"
curl -fsSL -o "$TMP/$NAME.tar.gz" "$BASE/$NAME.tar.gz"
curl -fsSL -o "$TMP/SHA256SUMS.txt" "$BASE/SHA256SUMS.txt"
WANT=$(awk -v f="$NAME.tar.gz" '$2 == f || $2 == "*" f { print $1 }' "$TMP/SHA256SUMS.txt")
GOT=$(shasum -a 256 "$TMP/$NAME.tar.gz" | awk '{ print $1 }')
if [ -z "$WANT" ] || [ "$WANT" != "$GOT" ]; then
  echo "scrcpy: the download does not match its published checksum"; exit 1
fi
mkdir "$TMP/out"
tar -xzf "$TMP/$NAME.tar.gz" -C "$TMP/out" --strip-components 1
[ -x "$TMP/out/scrcpy" ] && [ -f "$TMP/out/scrcpy-server" ] || { echo "scrcpy: unexpected release contents"; exit 1; }
rm -rf "$DEST"
mv "$TMP/out" "$DEST"
echo "$VERSION" > "$DEST/VERSION"
echo "scrcpy $VERSION -> $DEST"
