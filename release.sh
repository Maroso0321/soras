#!/bin/bash
# Makes the files for a GitHub release, into dist/release/<version>/:
#   Soras-<v>-mac-arm64.dmg        the Mac app (drag into Applications)
#   Soras-<v>-android-arm64.apk    the Android app, signed with the release key (~/.selenite)
#   SHA256SUMS.txt                   checksums of the two
#   LICENSE.txt, THIRD_PARTY_NOTICES.md, INSTALL.md
# Needs: Xcode (Mac app), the Android SDK and JDK 17 (APK), and the signing keys in ~/.selenite
# (never in the repository). The version is the one in selucid/build.sh (VERSION=).
set -e
cd "$(dirname "$0")"
ROOT=$PWD
V=$(grep -m1 '^VERSION=' selucid/build.sh | cut -d= -f2)
OUT="$ROOT/dist/release/$V"
[ -f "$HOME/.selenite/keystore.properties" ] || { echo "release signing key missing (~/.selenite/keystore.properties)"; exit 1; }
grep -q "versionName \"$V\"" artemis/app/build.gradle || { echo "artemis/app/build.gradle: versionName is not $V"; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"

echo "== Mac app $V"
(cd selucid && ./build.sh)
TMP=$(mktemp -d)
cp -R selucid/Soras.app "$TMP/"
ln -s /Applications "$TMP/Applications"
hdiutil create -volname "Soras $V" -srcfolder "$TMP" -fs HFS+ -format UDZO -ov "$OUT/Soras-$V-mac-arm64.dmg" >/dev/null
rm -rf "$TMP"

echo "== Android app $V"
(cd artemis && ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk} \
  JAVA_HOME=${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home} \
  ./gradlew -q assembleNonRoot_gameRelease)
cp artemis/app/build/outputs/apk/nonRoot_game/release/app-nonRoot_game-arm64-v8a-release.apk "$OUT/Soras-$V-android-arm64.apk"
# the APK must carry the release signature (an unsigned or debug-signed one would not update the installed app)
BT=$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/build-tools/* | tail -1)
JAVA_HOME=${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home} \
  "$BT/apksigner" verify --print-certs "$OUT/Soras-$V-android-arm64.apk" | grep -q "CN=Selenite" \
  || { echo "APK is not signed with the release key"; exit 1; }

cp LICENSE "$OUT/LICENSE.txt"
cp THIRD_PARTY_NOTICES.md docs/INSTALL.md "$OUT/"
(cd "$OUT" && shasum -a 256 Soras-* > SHA256SUMS.txt)
echo "== done: $OUT"
ls -lh "$OUT"
