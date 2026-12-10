# Moonlight 한국어 번역 규칙

`ko.lproj/Localizable.strings`는 Moonlight macOS Enhanced의 화면 글자를 한국어로 옮긴 것이다.
Soras(Android 앱)의 한국어(`artemis/app/src/main/res/values-ko/strings.xml`)와 같은 톤, 같은 용어를 쓴다.
검사: `python3 selucid/moonlight/strings_tool.py check moonlight-enhanced`

## 문체

- **문장은 합니다체**: "~합니다", "~됩니다", "~할 수 있습니다". 지시·안내는 "~하세요". 질문은 "~하시겠습니까?".
  해요체("~해요", "~돼요", "~예요", "~네요", "~죠")는 쓰지 않는다. 반말("~한다", "~해")도 쓰지 않는다.
- **제목·버튼·메뉴·항목 이름은 명사구**: "해상도", "PC 삭제", "로그 내보내기…". 마침표를 붙이지 않는다.
  동작 버튼은 macOS 식 명사형("복사하기"는 메뉴 표준 항목에만, 그 밖에는 "복사", "추가", "삭제", "취소").
- **상태 표시는 짧게**: "~됨", "~ 중", "~ 중…", "~할 수 없음", "~하지 못함". 예: "페어링됨", "연결 중…", "오프라인".
- **실패·오류 문장**: "~하지 못했습니다", "~할 수 없습니다". 원인을 아는 문장은 원인 먼저, 할 일을 뒤에.
- 원문에 마침표가 있으면 붙이고 없으면 붙이지 않는다. 느낌표는 원문에 있을 때만.
- "당신", "귀하"는 쓰지 않는다. 주어는 생략하거나 "이 Mac", "호스트"처럼 대상을 적는다.
- 뜻을 바꾸는 의역, 원문에 없는 설명 추가, 원문 내용 생략 금지. 짧고 정확하게.
- 영어와 중국어 원문이 서로 다르면(개발자의 원문은 중국어일 때가 많다) 화면에서의 쓰임에 맞는 쪽을 따른다.
  뜻이 모호하면 소스에서 그 키가 쓰이는 곳을 찾아 확인한다(`grep -rn '"키"' moonlight-enhanced/Limelight`).

## 그대로 두는 것

- 형식 지정자: `%@ %d %lu %ld %.1f %1$@ %%` 등은 종류와 개수를 그대로. 어순 때문에 순서가 바뀌어야 하면
  **모든** 지정자를 위치 지정(`%1$@`, `%2$d`)으로 바꾼다. 되도록 순서를 유지하는 문장으로 쓴다.
- 줄바꿈(`\n`)의 개수와 위치, 말줄임표 `…`(U+2026), 가운뎃점 `·`, 화살표, 괄호, 앞뒤 공백.
- 단위와 숫자: `ms`, `Hz`, `FPS`, `Mbps`, `kbps`, `dB`, `%`. 숫자와 단위 사이 공백은 원문대로.
- 고유 이름과 약어: Moonlight, Sunshine, Apollo, Foundation Sunshine, GameStream, CoreHID, AppKit, GameController,
  Metal, MetalFX, VideoToolbox, AWDL, Wi-Fi, Bluetooth, USB, USB/IP, HID, MFi, DualSense, DualShock, Xbox, Magic Mouse,
  HDR, SDR, EDR, AV1, HEVC, H.264, H.265, YUV 4:4:4, VSync, ProMotion, PIN, IP, IPv4, IPv6, UDP, TCP, STUN, UPnP,
  Wake-on-LAN, EQ, UI, GPU, CPU, macOS, Mac, PC, Dock, Finder, Sparkle, GitHub.
- 키 이름, 코드에 나오는 값·식별자, 파일 이름, 경로.

## 조사

- 지정자 뒤 조사는 두 꼴을 함께 적는다: `%@을(를)`, `%@이(가)`, `%@은(는)`, `%@와(과)`, `%@(으)로`.
  문장을 바꿔 조사를 피할 수 있으면 그쪽이 낫다("%@ 연결 중…", "%@ 종료 중…").

## 용어

| 영어 | 한국어 |
|---|---|
| Host | 호스트 |
| Client | 클라이언트 |
| Stream (명사) / Streaming | 스트림 / 스트리밍 |
| Start / Stop streaming | 스트리밍 시작 / 중지 |
| Session | 세션 |
| Pair / Paired / Unpair | 페어링 / 페어링됨 / 페어링 해제 |
| Connect / Disconnect / Reconnect | 연결 / 연결 끊기 / 다시 연결 |
| Connection / Route | 연결 / 경로 |
| Online / Offline | 온라인 / 오프라인 |
| Wake | 깨우기 |
| Quit App (호스트의 앱) | 앱 종료 |
| Resolution | 해상도 |
| Frame Rate / FPS | 프레임 속도 / FPS |
| Refresh Rate | 주사율 |
| Bitrate | 비트레이트 |
| Latency / Delay | 지연 시간 |
| Frame Pacing | 프레임 페이싱 |
| Codec / Decoder / Encoder | 코덱 / 디코더 / 인코더 |
| Hardware / Software decoding | 하드웨어 / 소프트웨어 디코딩 |
| Packet loss / Jitter | 패킷 손실 / 지터 |
| Display | 디스플레이 |
| Virtual Display | 가상 디스플레이 |
| Full Screen / Windowed / Borderless | 전체 화면 / 윈도우 / 테두리 없는 윈도우 |
| Window | 윈도우 |
| Overlay | 오버레이 |
| Performance stats | 성능 통계 |
| Audio / Sound | 오디오 / 소리 |
| Volume | 볼륨 |
| Microphone | 마이크 |
| Surround | 서라운드 |
| Controller / Gamepad | 컨트롤러 / 게임패드 |
| Rumble / Vibration | 진동 |
| Touchpad (컨트롤러) / Trackpad (Mac) | 터치패드 / 트랙패드 |
| Mouse / Pointer / Cursor | 마우스 / 포인터 / 커서 |
| Scroll / Wheel | 스크롤 / 휠 |
| Keyboard / Shortcut | 키보드 / 단축키 |
| Clipboard | 클립보드 |
| Settings / Preferences | 설정 |
| Profile | 프로필 |
| Default / Reset | 기본값 / 초기화 |
| Custom | 사용자 설정 |
| Auto / Automatic | 자동 |
| Recommended | 권장 |
| Advanced | 고급 |
| Compatibility | 호환성 |
| Legacy | 레거시 |
| Enable / Disable (동작) | 켜기 / 끄기 |
| Enabled / Disabled (상태) | 켜짐 / 꺼짐 |
| On / Off | 켬 / 끔 |
| Supported / Unsupported | 지원됨 / 지원되지 않음 |
| Available / Unavailable | 사용 가능 / 사용할 수 없음 |
| Permission / Allow | 권한 / 허용 |
| Log / Debug log | 로그 / 디버그 로그 |
| Diagnostics | 진단 |
| Warning / Error / Info | 경고 / 오류 / 정보 |
| Export / Import | 내보내기 / 가져오기 |
| Search | 검색 |
| Refresh | 새로고침 |
| Update | 업데이트 |
| Artwork / Box art | 아트워크 / 박스 아트 |
| Sidebar / Toolbar | 사이드바 / 도구 막대 |
| Fallback | 대체 (문맥에 따라 "~로 대신 사용") |
| Runtime | 런타임 |
| Path (입력 경로 등) | 경로 |
| Passthrough | 패스스루 |
| Forward (USB 등) | 전달 |
| Low latency / Smooth | 낮은 지연 / 부드러움 |

macOS 시스템 화면 이름은 한국어 macOS 표기를 따른다: System Settings → 시스템 설정, Privacy & Security → 개인정보 보호 및 보안,
Input Monitoring → 입력 모니터링, Accessibility → 손쉬운 사용, Local Network → 로컬 네트워크, Microphone → 마이크,
Screen Recording → 화면 기록, Bluetooth → Bluetooth, Game Mode → 게임 모드, Do Not Disturb → 방해금지 모드.

## Mac 표준 메뉴

macOS 한국어의 표준 메뉴 이름을 그대로 쓴다.

| 영어 | 한국어 |
|---|---|
| About %@ | %@에 관하여 |
| Preferences… / Settings… | 설정… |
| Services | 서비스 |
| Hide %@ / Hide Others / Show All | %@ 가리기 / 기타 가리기 / 모두 보기 |
| Quit %@ | %@ 종료 |
| File / Edit / View / Window / Help | 파일 / 편집 / 보기 / 윈도우 / 도움말 |
| Undo / Redo | 실행 취소 / 실행 복귀 |
| Cut / Copy / Paste / Delete / Select All | 오려두기 / 복사하기 / 붙여넣기 / 삭제 / 전체 선택 |
| Paste and Match Style | 붙여넣고 스타일 일치시키기 |
| Find / Find… / Find Next / Find Previous | 찾기 / 찾기… / 다음 찾기 / 이전 찾기 |
| Find and Replace… / Use Selection for Find / Jump to Selection | 찾기 및 대치… / 선택 부분으로 찾기 / 선택 부분으로 이동 |
| Spelling and Grammar / Show Spelling and Grammar | 맞춤법 및 문법 / 맞춤법 및 문법 보기 |
| Check Document Now / Check Spelling While Typing | 지금 문서 검사 / 입력하는 동안 맞춤법 검사 |
| Check Grammar With Spelling / Correct Spelling Automatically | 맞춤법과 함께 문법 검사 / 자동으로 맞춤법 수정 |
| Substitutions / Show Substitutions | 대치 / 대치 보기 |
| Smart Copy/Paste / Smart Quotes / Smart Dashes / Smart Links | 스마트 복사/붙여넣기 / 스마트 인용 / 스마트 대시 / 스마트 링크 |
| Data Detectors / Text Replacement | 데이터 인식 / 텍스트 대치 |
| Transformations / Make Upper Case / Make Lower Case / Capitalize | 변환 / 대문자로 만들기 / 소문자로 만들기 / 첫 글자를 대문자로 |
| Speech / Start Speaking / Stop Speaking | 말하기 / 말하기 시작 / 말하기 중지 |
| Minimize / Zoom / Bring All to Front | 최소화 / 확대/축소 / 모두 앞으로 가져오기 |
| Enter Full Screen / Exit Full Screen | 전체 화면 시작 / 전체 화면 종료 |
| Close / Close Window | 닫기 / 윈도우 닫기 |
| Toggle Sidebar | 사이드바 켬/끔 |
| OK / Cancel / Yes / No / Done / Apply / Later | 확인 / 취소 / 예 / 아니요 / 완료 / 적용 / 나중에 |
| Add / Remove / Delete / Edit / Save / Open / Copy | 추가 / 제거 / 삭제 / 편집 / 저장 / 열기 / 복사 |
| Appearance: Match System / Light / Dark | 화면 모드: 시스템 설정과 일치 / 라이트 / 다크 |

## 묶어서 번역한 뒤 맞춘 것 (2026-12-09)

- Discovery(mDNS 등으로 호스트를 찾는 일) → **탐색**, Search(검색창) → 검색, Probe → 프로브 / 확인.
- Helper(AWDL helper 등) → **도우미**. Built-in → **내장**(내장 값). Third-party → **서드파티**.
- Big Screen → **큰 화면**(큰 화면 모드). Floating ball → 플로팅 볼. Control Center → 제어 센터.
- Desktop → **데스크톱**. 단, macOS 기능 이름은 macOS 표기대로("데스크탑 Space").
- Appearance(라이트/다크) → 화면 모드, Screen Mode(전체 화면/윈도우) → **화면 표시 모드**.
- Customize Home → 홈 화면 사용자화. Report rate → 보고율. Cadence → (프레임) 주기. Key frame → 키 프레임.
- 시간 단위 s → "초"("%@초 후 다시 시도"). ms, Hz, fps, kbps, nits는 그대로.
- 문장 안에서 다른 설정 항목의 이름을 가리킬 때는 작은따옴표: ‘자동’, ‘시스템 단축키 캡처’. 그 이름은 해당 항목의 번역과 글자까지 같아야 한다.
  사용자가 지은 이름(%@)을 감싸는 따옴표는 원문 그대로(“%@”).
- 켜고 끄는 Toggle은 "켬/끔", 두 상태를 오가는 Toggle은 "전환".
- **macOS의 권한 목록에서 앱을 찾으라고 하는 문장만 "Selucid"**(시스템 설정에 보이는 이름이 Selucid라서). 그 밖에는 원문대로 "Moonlight".
- 앱 메뉴의 "Hide Moonlight" / "Quit Moonlight"도 **Selucid 가리기 / Selucid 종료**(메뉴 막대에 보이는 앱 이름이 Selucid라서).

## 화면으로 확인하며 고친 것 (2026-12-09)

- 이제부터 고칠 곳은 **`ko.lproj/Localizable.strings` 한 파일**이다. 처음 번역할 때 쓴 JSON 묶음은 임시 폴더에 있었고 남기지 않았다.
  (`strings_tool.py merge`는 그 묶음으로 파일을 새로 쓰는 명령이라, 다시 돌리면 손으로 고친 문구가 사라진다.)
  고친 뒤에는 `python3 moonlight/strings_tool.py check ../moonlight-enhanced`로 검사한다(`build.sh`도 빌드 전에 검사한다).
- Moonlight가 스토리보드에만 적어 둔 메뉴 "Close Stream Window"는 영어·중국어 파일에 키가 없어 어느 언어에서도 영어로 나왔다.
  한국어 파일 맨 끝에 직접 넣었다("스트림 윈도우 닫기").
- 권한 안내 창: 제목이 길어 "…"로 잘리고 설명도 한 줄에서 잘렸다(영어도 설명은 잘림). 문구를 줄이지 않고 화면 쪽을 고쳤다
  (`selucid.patch`의 `SettingsHostingController.swift`: 제목은 한 줄에 맞게 작아지고, 설명은 필요한 만큼 줄을 씀).
