# Third-party notices / 사용한 오픈소스

Soras is built on the open-source projects below. Each keeps its own copyright and license.
Soras itself is distributed under the **GNU General Public License v3.0** (see `LICENSE`),
because the Mac app and the Android app are both derived from GPLv3 programs.

Soras는 아래 오픈소스 프로젝트를 바탕으로 만들었습니다. 각 프로젝트의 저작권과 라이선스는 그대로 유지됩니다.
Mac 앱과 Android 앱이 모두 GPLv3 프로그램을 바탕으로 하므로, Soras 전체도 **GPLv3**로 배포합니다(`LICENSE`).

## Source code / 소스 코드

| Part | Where the complete source is |
|---|---|
| Soras for Mac (this repository) | this repository: `selucid/` (Soras's own code), `selucid/moonlight/selucid.patch` + `selucid/moonlight/ko.lproj` (changes to Moonlight macOS Enhanced 1.3.9) |
| Soras for Android | the Android repository linked in the release notes (a fork of Artemis, branch `soras`) |

Building: `selucid/build.sh` (Mac, needs Xcode) and `./gradlew assembleNonRoot_gameRelease` in the Android repository.

## Mac app (Soras.app)

| Component | License | Source |
|---|---|---|
| Moonlight macOS Enhanced 1.3.9 (SkyHua and contributors), modified | GPL-3.0 | https://github.com/skyhua0224/moonlight-macos-enhanced |
| ↳ its own upstreams: moonlight-macos, moonlight-ios, moonlight-common-c and others | GPL-3.0 and others | listed in the app's `Contents/Resources/ThirdPartyLicenses.json` and in Moonlight macOS Enhanced's `ACKNOWLEDGEMENTS.md` |
| Sparkle (inside Moonlight macOS Enhanced; Soras turns its update check off) | MIT | https://github.com/sparkle-project/Sparkle |
| scrcpy server 5.0.1 (Genymobile), unchanged | Apache-2.0 | https://github.com/Genymobile/scrcpy |
| adb, from the scrcpy 5.0.1 release (Android Open Source Project) | Apache-2.0 | https://android.googlesource.com/platform/packages/modules/adb |

The scrcpy license text is also in the app: `Contents/Resources/scrcpy-LICENSE.txt`.
Soras's own picture-and-input code for scrcpy (`selucid/scrcpy*.swift`) is a new implementation, not scrcpy's client.

## Android app (Soras APK)

| Component | License | Source |
|---|---|---|
| Artemis (ClassicOldSong and contributors), modified | GPL-3.0 | https://github.com/ClassicOldSong/moonlight-android |
| ↳ Moonlight for Android (Moonlight Game Streaming Project) | GPL-3.0 | https://github.com/moonlight-stream/moonlight-android |
| ↳ moonlight-common-c and the other libraries Artemis uses | see the Android repository's own notices | |

## Names and trademarks / 이름과 상표

"Moonlight", "Artemis", "scrcpy", "Sunshine" and "Apollo" are the names of their projects.
Soras is an independent project and is not endorsed by any of them.
Mac, macOS and Apple Silicon are trademarks of Apple Inc.; Android is a trademark of Google LLC.
