# Soras

<p align="center"><img src="docs/images/soras-main.png" width="560" alt="Soras for Mac"></p>

<p align="center"><img src="docs/images/soras-demo.gif" width="720" alt="Connecting, moving the pointer out and back in, ending the session"></p>

An app that shows the PC stream your Android phone receives on a Mac connected to it by USB.
The video is never compressed again, so you get exactly the quality the PC sent, with almost no added latency.

안드로이드 스마트폰으로 받은 PC 화면 스트림을 USB로 연결한 Mac 화면에 띄우는 앱입니다.
영상을 다시 압축하지 않아서 PC가 보낸 화질 그대로, 지연도 거의 늘지 않습니다.

```
[ PC: Apollo ]
        │  Wi-Fi · mobile data (Tailscale etc. work as usual)
        ▼
[ Android phone: Soras ]   ← the phone uses the data
        │  USB cable
        ▼
[ Mac: Soras ]                      ← the Mac decodes the video itself
```

## Why · 왜 만들었나

### English

- I'm not sure how it is in other countries, but in Korea, where I live, mobile plans cap tethering (hotspot) data separately even when the data itself is "unlimited". Streaming PC games to a laptop over a hotspot runs out fast.
- You can stream on the phone and mirror its screen to the Mac with scrcpy, but the phone compresses the video a second time, which lowers quality and adds latency.
- Soras **passes the compressed video the phone receives from the PC straight to the Mac over USB.** The data is used by the phone app, so tethering limits don't apply, and with no re-encoding the quality and latency stay as they are.

### 한국어

- 해외의 사정은 정확히 모르겠습니다만 제가 사는 한국의 요금제는 데이터가 "무제한"이어도 테더링(핫스팟) 데이터는 따로 제한합니다. 노트북으로 PC 게임을 스트리밍하면 금방 막힙니다.
- 휴대폰으로 스트리밍하고 그 화면을 scrcpy로 Mac에 미러링하는 방법도 있습니다. 하지만 영상을 휴대폰이 한 번 더 압축하기 때문에 화질이 떨어지고 지연이 커집니다.
- Soras는 휴대폰이 PC에서 받은 **압축된 영상을 그대로 USB로 Mac에 넘깁니다.** 데이터는 휴대폰 앱이 쓰므로 테더링 제한에 걸리지 않고, 재압축이 없으므로 화질과 지연이 그대로입니다.

## Features · 주요 기능

### English

- The PC's picture on the Mac, untouched (AV1, HEVC or H.264, hardware decoding)
- Control the PC with the Mac's keyboard, mouse and gamepads
- Automatic mouse switching: the pointer moves between the Mac and the PC across the picture's edges (advanced settings: per edge, only while holding ⌘, push to cross, and more)
- Split screen, borderless full screen, and resolutions that use the area around the notch
- Change all of the phone app's settings from the Mac (shown in the Mac's language)
- Streaming statistics, a control center, and clipboard sharing
- Phone screen mirroring with scrcpy
- Korean, English, German, Spanish, Japanese, Chinese (Simplified and Traditional)

### 한국어

- PC 화면을 Mac에 그대로 띄우기 (AV1·HEVC·H.264, 하드웨어 디코딩)
- Mac 키보드·마우스·게임패드로 PC 조작
- 마우스 자동 전환: 포인터가 화면 가장자리로 드나들며 Mac과 PC를 오갑니다 (위치별 설정, ⌘ 누른 채로만, 밀어서 드나들기 등 고급 설정)
- 화면 분할, 테두리 없는 전체 화면, 노치 주변까지 쓰는 해상도
- Mac에서 휴대폰 앱의 설정 전체를 바꾸기 (Mac의 언어로 표시)
- 스트리밍 상태 표시, 제어 센터, 클립보드 공유
- scrcpy로 휴대폰 화면 미러링
- 한국어, 영어, 독일어, 스페인어, 일본어, 중국어(간체·번체)

## Requirements · 필요한 것

| | |
|---|---|
| Mac | Apple Silicon Mac, macOS 26 or later<br>Apple Silicon Mac, macOS 26 이상 |
| Phone · 휴대폰 | Android phone (arm64), USB 2.0 or faster data cable<br>Android 휴대폰(arm64), USB 2.0 이상 데이터 케이블 |
| PC | Windows gaming PC with [Apollo](https://github.com/ClassicOldSong/Apollo) installed<br>[Apollo](https://github.com/ClassicOldSong/Apollo)가 설치된 Windows 게임 PC |

### English

- **Codecs**: since 1.0.1, HEVC and H.264 are supported as well as AV1. AV1 is the default, but hardware AV1 decoding needs an M3 or later Mac. On an M1 or M2 Mac, or with a PC GPU that can't encode AV1, choose HEVC or H.264 in **Settings › Video Settings** of Soras on the phone.
- **On the PC, Soras works only with [Apollo](https://github.com/ClassicOldSong/Apollo).** Sunshine is not supported. Soras asks the PC for exactly the Mac screen's resolution and refresh rate (e.g. 3456×2234, 120 Hz), and only Apollo's virtual display can create a display like that.

### 한국어

- **코덱**: 1.0.1부터 AV1 말고도 HEVC·H.264를 지원합니다. 기본 코덱은 AV1이지만 AV1 하드웨어 디코딩은 M3 이상 Mac에서만 됩니다. M1·M2 Mac이나 AV1 인코딩이 안 되는 PC 그래픽카드라면 휴대폰 Soras의 **설정 › 비디오 설정**에서 HEVC나 H.264를 골라 주세요.
- **PC 쪽은 [Apollo](https://github.com/ClassicOldSong/Apollo)에서만 동작합니다.** Sunshine은 지원하지 않습니다. Soras는 PC에 Mac 화면과 똑같은 해상도·주사율을 요청하는데(예: 3456×2234, 120Hz), 이렇게 맞춘 화면은 Apollo의 가상 디스플레이로만 만들 수 있습니다.

## Apollo setup · Apollo 설정

### English

The virtual display driver that comes with the Apollo installer (SudoVDA) must be installed and enabled. Then turn on one of the following.

- **In Soras on the phone**: turn on **Settings › Video Settings › Use Virtual Display**.
- **In Apollo**: in the web UI (`https://localhost:47990`) › **PIN** › **Device Management**, choose the phone and
  - turn on **Always create virtual display** ("Always create a virtual display when connecting from this device.").
  - leave **Display Mode Override** empty. Empty, it matches the resolution and refresh rate Soras asks for ("Leave blank for auto matching.").

Leave **Resolution** and **Refresh rate** under **Configuration › Audio/Video › Advanced display device options** at their defaults.
- Resolution: "Use resolution provided by the client (default)"
- Refresh rate: "Use FPS value provided by the client (default)"

### 한국어

Apollo 설치 프로그램에 들어 있는 가상 디스플레이 드라이버(SudoVDA)가 설치·활성화돼 있어야 합니다. 그다음 아래 둘 중 하나를 켜 주세요.

- **휴대폰 Soras에서**: **설정 › 비디오 설정 › 가상 디스플레이 사용**을 켜 주세요.
- **Apollo에서**: 웹 설정 화면(`https://localhost:47990`) › **PIN** › **Device Management**에서 휴대폰을 골라
  - **Always create virtual display** ("Always create a virtual display when connecting from this device.")를 켜 주세요.
  - **Display Mode Override**는 비워 두세요. 비워 두면 Soras가 요청한 해상도와 주사율에 자동으로 맞춥니다 ("Leave blank for auto matching.").

**Configuration › Audio/Video › Advanced display device options**의 **Resolution**과 **Refresh rate**는 기본값 그대로 두세요.
- Resolution: "Use resolution provided by the client (default)"
- Refresh rate: "Use FPS value provided by the client (default)"

## Installation · 설치

### English

Download the two files from [Releases](../../releases). Details are in `docs/INSTALL.md`.

1. **Mac**: open `Soras-<version>-mac-arm64.dmg` and drag Soras into the Applications folder.
   - The first time, click **System Settings › Privacy & Security › Open Anyway**.
2. **Phone**: install `Soras-<version>-android-arm64.apk`.
3. Turn on **USB debugging** on the phone. The Mac needs it to talk to the phone over USB.
   - Tap **Build number** 7 times in **Settings › About phone › Software information** to turn on Developer options (menu names differ a little between phones).
   - Turn on **USB debugging** in **Settings › Developer options**.
   - If you can't find them, turn on Mac connection mode in step 4: Soras takes you to each screen in turn and comes back by itself once both are on.
4. In Soras on the phone, add and pair your PC, then turn on **Settings › Mac connection › Mac connection mode**.
   - **PCs can only be added and paired in the Soras phone app.** The Mac app shows the PCs saved on the phone.
   - On the same Wi-Fi the PC shows up by itself. If it doesn't, or you connect over Tailscale, tap **+** and enter the PC's IP address (its Tailscale IP when using Tailscale).
   - Enter the PIN shown on the phone in the **PIN** tab of Apollo's web UI to pair.
5. Connect the Mac and the phone with the cable. When the phone asks **"Allow USB debugging?"**, check **Always allow from this computer** and tap **Allow**.
6. In Soras on the Mac, click **Connect with Soras for Android**.

### 한국어

[릴리스](../../releases)에서 두 파일을 받아 주세요. 자세한 방법은 `docs/INSTALL.md`에 있습니다.

1. **Mac**: `Soras-<버전>-mac-arm64.dmg`를 열고 Soras를 Applications 폴더로 끌어다 놓아 주세요.
   - 처음 실행할 때는 **시스템 설정 › 개인정보 보호 및 보안 › 그래도 열기**를 눌러 주세요.
2. **휴대폰**: `Soras-<버전>-android-arm64.apk`를 설치해 주세요.
3. 휴대폰에서 **USB 디버깅**을 켜 주세요. Mac이 USB로 휴대폰과 통신하려면 꼭 필요합니다.
   - **설정 › 휴대전화 정보 › 소프트웨어 정보**에서 **빌드번호**를 7번 눌러 개발자 옵션을 켜 주세요(기종에 따라 메뉴 이름이 조금 다릅니다).
   - **설정 › 개발자 옵션**에서 **USB 디버깅**을 켜 주세요.
   - 어디인지 모르겠으면 4번에서 Mac 연결 모드를 켜면 Soras가 해당 화면으로 차례로 데려가고, 다 켜지면 저절로 돌아옵니다.
4. 휴대폰 Soras에서 PC를 추가하고 페어링한 뒤, **설정 › Mac 연결 › Mac 연결 모드**를 켜 주세요.
   - **PC 추가와 페어링은 휴대폰 Soras 앱에서만 할 수 있습니다.** Mac 앱에서는 휴대폰에 등록된 PC만 보입니다.
   - 같은 Wi-Fi에 있으면 PC가 자동으로 나타납니다. 안 보이거나 Tailscale로 연결하면 **+** 버튼을 눌러 PC의 IP 주소(Tailscale이면 Tailscale IP)를 직접 입력해 주세요.
   - 휴대폰에 나온 PIN을 Apollo 웹 설정 화면의 **PIN** 탭에 입력하면 페어링됩니다.
5. 케이블로 Mac과 휴대폰을 연결해 주세요. 휴대폰에 **"USB 디버깅을 허용하시겠습니까?"**가 뜨면 **이 컴퓨터에서 항상 허용**을 체크하고 **허용**을 눌러 주세요.
6. Mac의 Soras에서 **Android Soras와 연결**을 눌러 주세요.

## FAQ · 자주 묻는 질문

### English

**When is the Windows version coming?**\
It is planned for release within this year.

**Is there an iPhone version?**\
Because of open-source license rules, I'm rebuilding Soras from the host up. The goal is to release it within 2027.

### 한국어

**Windows 버전은 언제 나오나요?**\
올해 안으로 출시할 예정입니다.

**iPhone 버전은 없나요?**\
오픈소스 규정 때문에 호스트부터 다시 만들고 있습니다. 2027년 안에 출시하는 것을 목표로 하고 있습니다.

## Building from source · 직접 빌드하기

### English

- **Mac app**: needs Xcode.
  ```bash
  cd selucid && ./build.sh
  ```
- **Android app**: build it in the [Android repository](https://github.com/Maroso0321/soras-android) with JDK 17 and the Android SDK.
  ```bash
  ./gradlew assembleNonRoot_gameRelease
  ```
- Apps you build yourself don't have the release signing key, so they come out unsigned (Android) or ad-hoc signed (Mac). Sign the Android app with your own key to install it. Because the signature differs, it won't install over the released Soras; uninstall that first.

### 한국어

- **Mac 앱**: Xcode가 필요합니다. 명령은 위와 같습니다.
- **Android 앱**: [Android 저장소](https://github.com/Maroso0321/soras-android)에서 JDK 17과 Android SDK로 빌드합니다. 명령은 위와 같습니다.
- 직접 빌드한 앱은 배포된 Soras의 서명 키가 없어서 서명 없이 만들어집니다. 설치하려면 자기 키로 서명해 주세요. 이렇게 만든 앱은 배포된 Soras 위에 덮어 설치되지 않으니, 기존 앱을 지우고 설치해 주세요.

## License and open source · 라이선스와 사용한 오픈소스

### English

Soras is licensed under **GPLv3** (`LICENSE`). It is built on the projects below; the full list is in `THIRD_PARTY_NOTICES.md`. Soras is an independent personal project and is not affiliated with any of them.

### 한국어

Soras는 **GPLv3**입니다(`LICENSE`). 아래 프로젝트를 바탕으로 만들었고, 전체 목록은 `THIRD_PARTY_NOTICES.md`에 있습니다. Soras는 아래 프로젝트들과 관계없는 개인 프로젝트입니다.

- [Moonlight macOS Enhanced](https://github.com/skyhua0224/moonlight-macos-enhanced) (the Mac app's streaming part · Mac 앱의 스트리밍 부분)
- [Artemis](https://github.com/ClassicOldSong/moonlight-android) / [Moonlight for Android](https://github.com/moonlight-stream/moonlight-android) (the Android app · Android 앱)
- [scrcpy](https://github.com/Genymobile/scrcpy) (phone screen mirroring · 휴대폰 화면 미러링)
