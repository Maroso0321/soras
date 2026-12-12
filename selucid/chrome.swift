// Selucid chrome: everything Selucid draws over the picture, made with Apple's Liquid Glass
// (SwiftUI glassEffect / GlassEffectContainer, macOS 26+).
//
//   - The window has no title bar. A small grab handle sits at the top centre.
//   - Pointer on the handle  -> the handle grows into the glass control pill
//                               (status, sound, stream settings, the phone app's settings: settings.swift).
//                               Whatever the pill opens is shown
//                               by the pill itself growing into one bigger block of glass.
//   - The stream status display (frame rate, ping, ...) is small glass pills over the picture.
//   - Pointer elsewhere on the top edge -> a glass title bar that fades out downwards,
//                               with glass close / minimize / full screen buttons on the left.
//
// AppKit decides what is shown (pointer position, clicks); SwiftUI only draws the model.

import AppKit
import SwiftUI

// MARK: - Model

enum ChromePanel { case stats, sound, stream, settings }
/// What the control block shows: the pill (with or without a panel under it), or a page that slid in over it
enum ChromePage: Equatable { case root, graph(GraphKind), hud, mouse, mouseAdvanced, clipboard, power }
/// How one page gives way to the next: sliding forward / back, or just fading
enum PageMove { case fade, push, pop }

/// The two live graphs; picking one opens it large
enum GraphKind {
    case fps, mbps
    var title: String { self == .fps ? T("프레임") : T("비트레이트") }
    var unit: String { self == .fps ? "fps" : "Mbps" }
    func text(_ v: Float) -> String { self == .fps ? String(format: "%.0f", v) : String(format: "%.1f", v) }
}

/// One line of the glass notice at the bottom left (request results, hints)
struct Notice: Identifiable, Equatable {
    var id: String
    var symbol: String   // SF Symbol
    var text: String
}
enum WindowAction { case close, minimize, fullscreen }
/// What a click on the picture should do
enum ClickUse { case capture, app, swallow }

/// Live numbers (change about once a second)
struct LiveStats: Equatable {
    var phoneLinked = false, streaming = false
    var phoneV2 = false                        // the phone app knows the pointer's place and clipboard text (a newer one)
    var phoneStreaming = false                 // the phone says a stream is running (even if no picture arrives)
    var width = 0, height = 0, hdr = false
    var fps = 0, mbps = 0.0
    var hasPhone = false
    var pingMs = 0, pingVarMs = 0, hostMs = 0.0, lossPct = 0.0
    // only shown by the more detailed levels of the status display
    var hostMinMs = -1.0, hostMaxMs = -1.0     // -1 = not known
    var received = 0, lost = 0                 // frames in the last second, counted on the phone
    var codec = ""
    var frameKB = 0.0, gapMs = 0.0             // average frame size, longest wait between two frames
    var audioMs = -1                           // sound buffered; -1 = muted
}

/// Settings as the host decided them
struct HostState: Equatable {
    var fullscreen = false
    var hudOn = false
    var muted = false
    var haveConfig = false
    var width = 0, height = 0, fps = 0, kbps = 0, split = 0   // stream settings in use
    var model = 0, sizeInch = 0                               // 0 Pro, 1 Air, 2 Neo, 3 Other
    var splitAllowed = false, splitWidth = 0, splitHeight = 0
    var restartPhase = 0                                      // 0 idle, 1 stopping, 2 reconnecting
}

/// Stream settings the user is picking; nothing is sent until "저장 후 적용"
struct StreamPick: Equatable {
    var ready = false
    var w = 0, h = 0, fps = 60, kbps = 40000, split = 0
    var splitChoice = 1   // remembered while split is off (1 native, 2 half)
}

struct ResOption: Identifiable, Hashable {
    var w: Int, h: Int, label: String
    var id: String { "\(w)x\(h)" }
}

/// One thing the stream status display can show
enum HudItem: String, CaseIterable, Identifiable {
    case res, hdr, codec, fps, mbps, target, frame, gap       // about the picture
    case ping, pingVar, host, hostRange, loss, lost, audio    // about the connection
    var id: String { rawValue }
    var title: String {
        switch self {
        case .res: return T("해상도")
        case .hdr: return "HDR"
        case .codec: return T("코덱")
        case .fps: return T("프레임")
        case .mbps: return T("비트레이트")
        case .target: return T("목표값")
        case .frame: return T("프레임 크기")
        case .gap: return T("프레임 간격")
        case .ping: return T("핑")
        case .pingVar: return T("핑 변동 (±)")
        case .host: return T("호스트 지연")
        case .hostRange: return T("호스트 최소–최대")
        case .loss: return T("손실률")
        case .lost: return T("유실 프레임 수")
        case .audio: return T("소리 버퍼")
        }
    }
    // The levels. "적당하게" is what the status beside the notch always showed;
    // the two above it add what Artemis's own detailed statistics show, as far as the Mac can know it.
    static let simple: Set<HudItem> = [.fps, .ping]
    static let normal: Set<HudItem> = [.res, .hdr, .fps, .mbps, .ping, .pingVar, .host, .loss]
    static let detailed: Set<HudItem> = normal.union([.codec, .target, .lost])
    static let all = Set(allCases)
}

/// How the stream status display looks; kept on this Mac
struct HudConfig: Equatable {
    var level = 1                          // 0 간단하게, 1 적당하게, 2 자세하게, 3 매우 자세하게, 4 사용자 설정
    var custom: Set<HudItem> = HudItem.normal
    var position = 0                       // 0 both sides of the top, 1 top left, 2 top right, 3 bottom left, 4 bottom right
    var blur = 0.15, clear = 0.3           // 0…1: frosting behind the text, how see-through the pill is
    var fontSize = 12.0                    // pt, same as the old status text beside the notch
    /// Liquid Glass behind the text; off = a plain background in a colour of one's own
    var glass = true
    var back = 0, backAlpha = 0.6          // without glass: background colour (index into colors) and how solid it is
    var text = 0                           // text colour (index into colors)

    /// The colours to pick from, like the accent colours in System Settings
    static let colors: [Color] = [
        Color(white: 0.08), Color(white: 0.5), .white,
        Color(red: 0.0, green: 0.48, blue: 1.0), Color(red: 0.6, green: 0.35, blue: 0.75), Color(red: 0.95, green: 0.35, blue: 0.6),
        Color(red: 1.0, green: 0.3, blue: 0.28), Color(red: 1.0, green: 0.55, blue: 0.1), Color(red: 1.0, green: 0.8, blue: 0.0),
        Color(red: 0.3, green: 0.78, blue: 0.3),
    ]
    static var colorNames: [String] { [T("검정"), T("회색"), T("흰색"), T("파랑"), T("보라"), T("분홍"), T("빨강"), T("주황"), T("노랑"), T("초록")] }
    static let textColors = [2, 0, 1, 3, 4, 5, 6, 7, 8, 9]   // white first for the text
    var backColor: Color { HudConfig.colors[min(max(back, 0), HudConfig.colors.count - 1)] }
    var textColor: Color { HudConfig.colors[min(max(HudConfig.textColors[min(max(text, 0), HudConfig.textColors.count - 1)], 0), HudConfig.colors.count - 1)] }

    static var levelNames: [String] { [T("간단하게"), T("적당하게"), T("자세하게"), T("매우 자세하게"), T("사용자 설정")] }
    static var positionNames: [String] { [T("상단 양옆"), T("왼쪽 위"), T("오른쪽 위"), T("왼쪽 아래"), T("오른쪽 아래")] }
    static let fontRange = 9.0...22.0

    var items: Set<HudItem> { [HudItem.simple, HudItem.normal, HudItem.detailed, HudItem.all, custom][min(max(level, 0), 4)] }

    static func load() -> HudConfig {
        let d = UserDefaults.standard
        var c = HudConfig()
        if let v = d.object(forKey: "hudLevel") as? Int, (0...4).contains(v) { c.level = v }
        if let v = d.stringArray(forKey: "hudCustom") { c.custom = Set(v.compactMap(HudItem.init(rawValue:))) }
        if let v = d.object(forKey: "hudPosition") as? Int, (0...4).contains(v) { c.position = v }
        if let v = d.object(forKey: "hudBlur") as? Double { c.blur = min(max(v, 0), 1) }
        if let v = d.object(forKey: "hudClear") as? Double { c.clear = min(max(v, 0), 1) }
        if let v = d.object(forKey: "hudFontSize") as? Double { c.fontSize = min(max(v, fontRange.lowerBound), fontRange.upperBound) }
        if let v = d.object(forKey: "hudGlass") as? Bool { c.glass = v }
        if let v = d.object(forKey: "hudBack") as? Int, colors.indices.contains(v) { c.back = v }
        if let v = d.object(forKey: "hudBackAlpha") as? Double { c.backAlpha = min(max(v, 0), 1) }
        if let v = d.object(forKey: "hudText") as? Int, textColors.indices.contains(v) { c.text = v }
        return c
    }
    func save() {
        let d = UserDefaults.standard
        d.set(level, forKey: "hudLevel"); d.set(custom.map(\.rawValue).sorted(), forKey: "hudCustom")
        d.set(position, forKey: "hudPosition")
        d.set(blur, forKey: "hudBlur"); d.set(clear, forKey: "hudClear"); d.set(fontSize, forKey: "hudFontSize")
        d.set(glass, forKey: "hudGlass"); d.set(back, forKey: "hudBack"); d.set(backAlpha, forKey: "hudBackAlpha"); d.set(text, forKey: "hudText")
    }
}

/// The words of the status display, in four groups
struct HudText: Equatable {
    var picture: [String] = [], pictureMore: [String] = []
    var link: [String] = [], linkMore: [String] = []
    /// Split over both sides of the top: the picture on the left, the connection on the right.
    /// Each side comes in several layouts, from one line to one thing a line; the widest that fits is used.
    static func layouts(_ main: [String], _ more: [String]) -> [[String]] {
        let all = main + more
        guard !all.isEmpty else { return [] }
        var out: [[String]] = [[all.joined(separator: "   ")]]
        func add(_ l: [String]) { if !out.contains(l) { out.append(l) } }
        if !main.isEmpty && !more.isEmpty { add([main.joined(separator: "   "), more.joined(separator: "   ")]) }
        add(stride(from: 0, to: all.count, by: 2).map { all[$0..<min($0 + 2, all.count)].joined(separator: "   ") })
        add(all)
        return out
    }
    var left: [[String]] { HudText.layouts(picture, pictureMore) }
    var right: [[String]] { HudText.layouts(link, linkMore) }
    /// In a corner: one group a line (all on one line while there is little to say)
    var lines: [String] {
        let groups = [picture, link, pictureMore, linkMore].filter { !$0.isEmpty }
        if groups.isEmpty { return [] }   // custom level with nothing ticked
        if groups.reduce(0, { $0 + $1.count }) <= 3 { return [groups.flatMap { $0 }.joined(separator: "   ")] }
        return groups.map { $0.joined(separator: "   ") }
    }
}

/// Last minute of frame rate / bitrate for the graphs (4 samples a second)
final class StatsHistory: ObservableObject {
    static let count = 240
    @Published private(set) var fps: [Float] = []
    @Published private(set) var mbps: [Float] = []
    func add(fps f: Float, mbps m: Float) {
        fps.append(f); mbps.append(m)
        if fps.count > StatsHistory.count { fps.removeFirst(); mbps.removeFirst() }
    }
    func values(_ kind: GraphKind, last n: Int = StatsHistory.count) -> [Float] {
        Array((kind == .fps ? fps : mbps).suffix(n))
    }
}

final class ChromeModel: ObservableObject {
    // what is on screen
    @Published var handleShown = true
    @Published var pillShown = false
    @Published var barShown = false
    @Published var open: ChromePanel? {
        didSet {
            // the phone app's settings are fetched when their panel opens, and let go when it closes
            let now = open == .settings
            if now != (oldValue == .settings) { if now { phone.open() } else { phone.close() } }
        }
    }
    /// Every setting of the phone app, as the phone reports it (the gear button)
    let phone = PhoneSettingsModel()
    /// Size of the picture area; the phone settings take nearly all of it
    @Published var viewSize = CGSize(width: 1200, height: 760)
    /// Height of the notch strip while the window covers it (0 otherwise)
    @Published var topInset: CGFloat = 0
    /// A normal window, not any kind of full screen
    @Published var windowed = true
    /// Full screen is set to be macOS's own kind (the phone's setting; "마우스 자동 전환" cannot work there)
    @Published var macosFullScreen = false
    /// The phone settings have filled in (plain dark, no glass); they drain back to glass before they close
    @Published fileprivate(set) var settingsSolid = false
    /// Width of the pill; the pieces under it are made exactly as wide
    @Published var pillWidth: CGFloat = 340
    /// The window keeps the picture's shape (no bars beside the picture) / takes any shape, with bars.
    /// Kept across launches; main.swift does what it says (`shapeLockChanged`).
    @Published var lockShape: Bool = UserDefaults.standard.object(forKey: "lockShape") as? Bool ?? true {
        didSet {
            guard lockShape != oldValue else { return }
            UserDefaults.standard.set(lockShape, forKey: "lockShape")
            shapeLockChanged(lockShape)
        }
    }
    var shapeLockChanged: (Bool) -> Void = { _ in }
    var solidWork: DispatchWorkItem?
    /// The page the control block shows, and how it should arrive
    @Published private(set) var page = ChromePage.root
    @Published private(set) var move = PageMove.fade
    /// The volume row is out (it sits between the pill and whatever panel is open)
    @Published private(set) var soundOpen = false
    /// Look of the stream status display
    @Published var hud = HudConfig.load() {
        didSet { if hud != oldValue { hud.save(); onHudChanged?() } }
    }
    var onHudChanged: (() -> Void)?
    /// Width of the strip left of the notch while the window covers it (0 = no notch strip)
    @Published var notchSideWidth: CGFloat = 0
    @Published var notices: [Notice] = []
    /// The "really end the session?" question is on screen
    /// The power button's card is up (the name is from when it only asked one question)
    @Published private(set) var confirmEnd = false
    /// Its second page: "really end the session?"
    @Published private(set) var endAsked = false
    /// Back to Selucid's first screen
    var backToStart: () -> Void = {}
    /// Tells the phone to stop streaming and quit the session on the PC
    var endSession: () -> Void = {}
    // numbers
    @Published private(set) var live = LiveStats()
    @Published private(set) var state = HostState()
    @Published var volume: Float = 1
    @Published private(set) var pick = StreamPick()
    let history = StatsHistory()
    var volumeDragging = false

    // where the controls are, in the hosting view's coordinates (origin top-left); set by SwiftUI
    var blockFrame = CGRect.zero, barFrame = CGRect.zero
    /// The green button of the bar (its menu for placing the window comes up when the pointer rests on it)
    var greenFrame = CGRect.zero

    /// (SL_ACT_* type, a, b, c, d, e, f): every change goes through the host's rules
    var request: (Int, Int, Int, Int, Int, Int, Float) -> Void = { _, _, _, _, _, _, _ in }
    var windowAction: (WindowAction) -> Void = { _ in }
    /// The green button's menu: the window goes to that part of the screen
    var windowTile: (WindowTile) -> Void = { _ in }
    /// The settings are on the pill (the control centre, the gear) / off it: the pill keeps only the status,
    /// the sound, full screen and the way out, and the settings are in a window of their own, opened from the
    /// menu bar's "설정" menu (settings.swift: PlainSettings)
    @Published private(set) var pillSettings = UserDefaults.standard.object(forKey: "pillSettings") as? Bool ?? true
    /// The two buttons of the settings as they are drawn on the pill. The same as pillSettings, but for the
    /// moment they are on their way to the menu bar or back from it (main.swift: moveSettings)
    @Published var pillIcons = UserDefaults.standard.object(forKey: "pillSettings") as? Bool ?? true
    /// Where those two buttons are (as blockFrame: in the picture view, from its top left)
    var iconsFrame = CGRect.zero
    /// They are on their way: the pill stays as it is until they have arrived
    @Published var settingsMoving = false
    var pillSettingsChanged: (Bool) -> Void = { _ in }
    /// Shows the move (the buttons fly to the menu bar's "설정", or come back from it). False: it cannot be
    /// shown now (no picture window to be seen, "동작 줄이기"), and the change is made at once.
    var pillSettingsMove: (Bool) -> Bool = { _ in false }
    var openPlainSettings: () -> Void = {}
    func setPillSettings(_ on: Bool) {
        guard on != pillSettings, !settingsMoving else { return }
        UserDefaults.standard.set(on, forKey: "pillSettings")
        if pillSettingsMove(on) { return }
        // (what is open under the pill closes first: none of it has a button any more)
        if !on, open != nil || (page != .root && page != .power) {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { open = nil; page = .root }
        }
        withAnimation(ChromeModel.spring) { pillSettings = on; pillIcons = on }
        pillSettingsChanged(on)
    }
    /// (for the move: the settings are off the pill or on it from now, with nothing shown yet)
    func settlePillSettings(_ on: Bool) {
        pillSettings = on
        pillSettingsChanged(on)
    }
    func showIcons(_ on: Bool) { withAnimation(ChromeModel.wobble) { pillIcons = on } }
    /// The spring of the pill as the two buttons leave it or come back: it wobbles a little as it settles
    static let wobble = Animation.spring(response: 0.46 * SLOW, dampingFraction: 0.52)

    /// How much of the window's height is left for what hangs under `top` points of controls
    /// (the pill, or a page's top row), with a little kept free at the bottom
    func room(under top: CGFloat) -> CGFloat { max(viewSize.height - topInset - 6 - top - 12, 120) }
    /// How wide a page may be: the window's width, less a little on both sides
    var pageRoom: CGFloat { max(viewSize.width - 28, 340) }

    /// Parts of the chrome that take clicks right now
    var interactiveRects: [CGRect] {
        // the question takes every click: one beside it means "no"
        if confirmEnd { return [CGRect(origin: .zero, size: viewSize)] }
        var r: [CGRect] = []
        if pillShown { r.append(blockFrame) }
        if barShown { r.append(barFrame) }
        return r
    }

    func update(live l: LiveStats) { if l != live { live = l } }

    func update(state s: HostState) {
        guard s != state else { return }
        let old = state
        state = s
        // the applied stream settings changed (first report, restart finished): pick from them again
        let applied = [s.width, s.height, s.fps, s.kbps, s.split]
        if s.haveConfig && (!pick.ready || applied != [old.width, old.height, old.fps, old.kbps, old.split]) {
            resetPick()
        }
        if !s.haveConfig { pick.ready = false }
    }

    // MARK: stream settings being picked (same rules as the phone's settings screen)

    func resetPick() {
        pick.ready = true
        pick.w = state.width; pick.h = state.height
        pick.fps = state.fps; pick.kbps = state.kbps
        pick.split = state.split
        if pick.split != 0 { pick.splitChoice = pick.split }
    }

    var canEdit: Bool { live.phoneLinked && state.haveConfig && state.restartPhase == 0 }

    var dirty: Bool {
        guard pick.ready, state.haveConfig else { return false }
        if pick.split != state.split { return true }
        if pick.split == 0 && (pick.w != state.width || pick.h != state.height) { return true }
        return pick.fps != state.fps || pick.kbps != state.kbps
    }

    static func half(_ v: Int) -> Int { Int((Double(v) / 4).rounded()) * 2 }

    var resOptions: [ResOption] {
        var out: [ResOption] = []
        func add(_ w: Int, _ h: Int, _ label: String) {
            if !out.contains(where: { $0.w == w && $0.h == h }) { out.append(ResOption(w: w, h: h, label: label)) }
        }
        var nw = 0, nh = 0, bw = 0, bh = 0   // with the notch strip / below it
        switch state.model {
        case 0: if state.sizeInch == 14 { (nw, nh, bw, bh) = (3024, 1964, 3024, 1890) } else { (nw, nh, bw, bh) = (3456, 2234, 3456, 2160) }
        case 1: if state.sizeInch == 15 { (nw, nh, bw, bh) = (2880, 1864, 2880, 1800) } else { (nw, nh, bw, bh) = (2560, 1664, 2560, 1600) }
        case 2: (nw, nh) = (2408, 1506)
        default: break
        }
        let half = ChromeModel.half
        if bw > 0 {
            add(nw, nh, T("노치까지 (%@x%@) - 권장", "\(nw)", "\(nh)"))
            add(bw, bh, T("노치 제외 (%@x%@) - 권장", "\(bw)", "\(bh)"))
            add(half(nw), half(nh), T("노치까지 50%% (%@x%@)", "\(half(nw))", "\(half(nh))"))
            add(half(bw), half(bh), T("노치 제외 50%% (%@x%@)", "\(half(bw))", "\(half(bh))"))
        } else if nw > 0 {
            add(nw, nh, T("원본 (%@x%@) - 권장", "\(nw)", "\(nh)"))
            add(half(nw), half(nh), T("원본 50%% (%@x%@)", "\(half(nw))", "\(half(nh))"))
        }
        add(3840, 2160, "4K"); add(2560, 1440, "1440p"); add(1920, 1080, "1080p"); add(1280, 720, "720p")
        if state.width > 0 && state.height > 0 { add(state.width, state.height, T("현재 (%@x%@)", "\(state.width)", "\(state.height)")) }
        if pick.w > 0 && pick.h > 0 { add(pick.w, pick.h, "\(pick.w)x\(pick.h)") }
        return out
    }

    /// Same automatic bitrate as Artemis/Moonlight: grows with resolution and with frame rate
    /// (linearly up to 60 FPS, slower above that).
    static func defaultBitrateKbps(_ width: Int, _ height: Int, _ fps: Int) -> Int {
        let pixelVals = [640 * 360, 854 * 480, 1280 * 720, 1920 * 1080, 2560 * 1440, 3840 * 2160]
        let factorVals: [Double] = [1, 2, 5, 10, 20, 40]
        let frameFactor = (fps <= 60 ? Double(fps) : (Double(fps) / 60).squareRoot() * 60) / 30
        let pixels = width * height
        var resFactor = factorVals.last!
        for i in 0..<pixelVals.count where pixels <= pixelVals[i] {
            if i == 0 || pixels == pixelVals[i] { resFactor = factorVals[i] }
            else {
                resFactor = Double(pixels - pixelVals[i - 1]) / Double(pixelVals[i] - pixelVals[i - 1]) *
                            (factorVals[i] - factorVals[i - 1]) + factorVals[i - 1]
            }
            break
        }
        return Int((resFactor * frameFactor).rounded()) * 1000
    }

    /// The size the stream will really have with the current pick
    var pickedSize: (Int, Int) {
        guard pick.split != 0 else { return (pick.w, pick.h) }
        var w = state.splitWidth, h = state.splitHeight
        if pick.split == 2 { w = ChromeModel.half(w); h = ChromeModel.half(h) }
        return (w, h)
    }
    var recommendedKbps: Int { let (w, h) = pickedSize; return ChromeModel.defaultBitrateKbps(w, h, pick.fps) }

    // Like Artemis: a new resolution / frame rate brings its usual bitrate; the slider overrides it.
    func pickResolution(_ w: Int, _ h: Int) { pick.w = w; pick.h = h; pick.kbps = recommendedKbps }
    func pickFps(_ fps: Int) { pick.fps = fps; pick.kbps = recommendedKbps }
    func pickSplit(_ mode: Int) {
        if mode != 0 { pick.splitChoice = mode }
        // turned off: the resolution from before it was turned on comes back (the phone's own recommended
        // one if it was turned on somewhere else)
        if mode == 0, state.split != 0 {
            if let b = UserDefaults.standard.array(forKey: "splitBefore") as? [Int], b.count == 2, b[0] > 0, b[1] > 0 {
                pick.w = b[0]; pick.h = b[1]
            } else if let first = resOptions.first {
                pick.w = first.w; pick.h = first.h
            }
        } else if mode != 0, state.split != 0 {
            pick.w = state.width; pick.h = state.height
        }
        pick.split = mode
        pick.kbps = recommendedKbps
    }
    func pickKbps(_ kbps: Int) { pick.kbps = kbps }
    func applyPick() {
        guard canEdit, dirty else { return }
        if pick.split != 0, state.split == 0 { UserDefaults.standard.set([state.width, state.height], forKey: "splitBefore") }
        if pick.split == 0, state.split != 0 { UserDefaults.standard.removeObject(forKey: "splitBefore") }
        request(5, pick.w, pick.h, pick.fps, pick.kbps, pick.split, 0)
    }

    /// Split screen is on and the picture has the size of half of the screen the window is on now (it has
    /// not, when the stream was started on another screen: a monitor plugged in or taken off since)
    var splitFits: Bool {
        guard state.haveConfig, state.split != 0, state.splitWidth > 0, state.splitHeight > 0 else { return true }
        var w = state.splitWidth, h = state.splitHeight
        if state.split == 2 { w = ChromeModel.half(w); h = ChromeModel.half(h) }
        return abs(w - state.width) <= 2 && abs(h - state.height) <= 2
    }
    /// "지금 화면에 다시 맞추기": the stream starts again at the size of half of this screen (the host
    /// decides that size itself for a split picture), with the usual bitrate of that size
    func refitSplit() {
        guard canEdit, state.split != 0, !splitFits else { return }
        var w = state.splitWidth, h = state.splitHeight
        if state.split == 2 { w = ChromeModel.half(w); h = ChromeModel.half(h) }
        request(5, w, h, state.fps, ChromeModel.defaultBitrateKbps(w, h, state.fps), state.split, 0)
    }

    // MARK: instant settings

    func setHud(_ on: Bool) { request(2, on ? 1 : 0, 0, 0, 0, 0, 0) }
    func setMuted(_ on: Bool) { request(3, on ? 1 : 0, 0, 0, 0, 0, 0) }
    /// final = the slider was let go (gets a card); while dragging it only changes the sound
    func setVolume(_ v: Float, final: Bool) {
        volume = v
        request(4, final ? 1 : 0, 0, 0, 0, 0, v)
    }

    // MARK: text

    static func modelName(_ model: Int) -> String {
        ["MacBook Pro", "MacBook Air", "MacBook Neo"].indices.contains(model)
            ? ["MacBook Pro", "MacBook Air", "MacBook Neo"][model] : T("기타 (외장 모니터 등)")
    }
    var fpsWarning: String? {
        guard state.haveConfig, state.model == 1 || state.model == 2, pick.fps > 60 else { return nil }
        return T("%@ 화면은 60Hz라 60 FPS를 넘는 프레임은 지원하지 않습니다", "\(ChromeModel.modelName(state.model))")
    }
    var applyTitle: String {
        switch state.restartPhase {
        case 1: return T("재시작 중 · 기존 스트림 종료")
        case 2: return T("재시작 중 · 다시 연결")
        default: return T("저장 후 적용")
        }
    }
    var phoneText: String {
        !live.phoneLinked ? T("스마트폰: USB 연결 없음") : live.streaming ? T("스마트폰: 스트리밍 중") : T("스마트폰: 연결됨 (영상 없음)")
    }
    /// Green good, yellow so-so, red bad / no stream (same as the status beside the notch)
    var dotColor: Color {
        if !live.streaming { return .red }
        if live.hasPhone && (live.pingMs > 80 || live.lossPct > 2) { return .red }
        if live.hasPhone && (live.pingMs > 40 || live.lossPct > 0.5) { return .yellow }
        return .green
    }
    var summary: String {
        guard live.streaming else { return live.phoneLinked ? T("영상 기다리는 중…") : T("스마트폰 연결 기다리는 중…") }
        var s = "\(live.width)×\(live.height) · \(live.fps) fps"
        if live.hasPhone { s += " · \(live.pingMs) ms" }
        return s
    }
    /// The status text at its widest for this stream (fps and delay with three digits): the pill keeps
    /// that much room, so it does not change width when the numbers grow
    var summaryWidest: String {
        guard live.streaming else { return summary }
        var s = "\(live.width)×\(live.height) · 888 fps"
        if live.hasPhone { s += " · 888 ms" }
        return s
    }
}

// MARK: - Model: navigation, status display

extension ChromeModel {
    /// Size changes of the control block: quick, with a little bounce
    static let spring = Animation.spring(response: 0.42 * SLOW, dampingFraction: 0.74)
    static let mutedRed = Color(red: 1.0, green: 0.36, blue: 0.33)

    /// A view's way of leaving is fixed when it was last drawn, so the kind of move is set first
    /// and the change itself follows a moment later.
    private func change(_ kind: PageMove, _ body: @escaping () -> Void) {
        if move == kind { withAnimation(ChromeModel.spring, body); return }
        move = kind
        DispatchQueue.main.async { withAnimation(ChromeModel.spring, body) }
    }

    /// The phone settings are what is on screen
    var settingsUp: Bool { open == .settings && page == .root }
    /// What is on screen is a lot of small text (the phone settings, the pointer's advanced settings): it
    /// arrives as glass and then turns plain dark, so that it reads like a normal window
    var solidWanted: Bool { settingsUp || page == .mouseAdvanced }

    /// Anything that takes the phone settings away: their dark drains out first (back to glass),
    /// then the change runs (the piece shrinks back into the pill or turns into another page)
    private func leavingSettings(_ body: @escaping () -> Void) {
        solidWork?.cancel(); solidWork = nil
        guard settingsSolid else { body(); return }
        withAnimation(.easeOut(duration: 0.24 * SLOW)) { settingsSolid = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22 * SLOW, execute: body)
    }
    /// The phone settings just came up as glass: a moment later they fill in with plain dark.
    /// Called from inside the change itself: `change` may run it a moment later (when the kind of move
    /// changes), and asked any earlier the settings would not be up yet.
    private func settleSettings() {
        solidWork?.cancel(); solidWork = nil
        guard solidWanted, !settingsSolid else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.solidWanted else { return }
            withAnimation(.easeInOut(duration: 0.5 * SLOW)) { self.settingsSolid = true }
        }
        solidWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45 * SLOW, execute: w)
    }

    /// Pill button: open that panel under the pill, or close it again
    func toggle(_ p: ChromePanel) {
        let to: ChromePanel? = open == p && page == .root ? nil : p
        leavingSettings {
            self.change(.fade) { self.open = to; self.page = .root; self.settleSettings() }
        }
    }
    /// Slide to a page (a graph opened large, the status display's settings, the power menu), or back
    func go(_ p: ChromePage) {
        guard p != page else { return }
        // (the settings' pages are not on the pill: their window comes up instead)
        if !pillSettings, p != .root, p != .power { openPlainSettings(); return }
        leavingSettings {
            let back = p == .root || (self.page == .mouseAdvanced && p == .mouse)
            self.change(back ? .pop : .push) { self.page = p; self.settleSettings() }
        }
    }
    /// Menu bar: bring the pill out with that panel open
    func reveal(_ p: ChromePanel) {
        if !pillSettings { openPlainSettings(); return }
        if !pillShown { withAnimation(ChromeModel.spring) { pillShown = true } }
        guard open != p || page != .root else { return }
        leavingSettings {
            self.change(.fade) { self.open = p; self.page = .root; self.settleSettings() }
        }
    }
    /// Everything closed, only the pill left
    func collapse(hidePill: Bool = false) {
        leavingSettings {
            self.change(.fade) {
                self.open = nil; self.page = .root; self.soundOpen = false
                if hidePill { self.pillShown = false }
            }
        }
    }
    /// The small button beside the speaker: the block grows a volume row, or takes it back in
    func toggleSound() {
        withAnimation(ChromeModel.spring) { soundOpen.toggle() }
    }
    /// Something is open that stays until it is closed by hand
    var expanded: Bool { open != nil || soundOpen || page != .root || settingsMoving }
    /// Shown as one piece (a page slid in, or the phone app's settings) instead of the pill and pieces under it
    var onePiece: Bool { page != .root || open == .settings }

    /// There is a session to end: the phone is streaming (or at least a picture is arriving) and no restart is under way
    var canEnd: Bool { PREVIEW || (live.phoneLinked && (live.phoneStreaming || live.streaming) && state.restartPhase == 0) }
    /// The power button (and the menu bar's "end the session"): the pill turns into the power menu
    /// (back / end the session / the first screen), like a Control Center module opening.
    func askEnd() {
        guard !confirmEnd else { return }
        if !pillShown { withAnimation(ChromeModel.spring) { pillShown = true } }
        go(.power)
    }
    /// "End the session": only now a card comes up in the middle and asks once more
    func askEndForSure() {
        guard !confirmEnd, canEnd else { return }
        endAsked = true
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { confirmEnd = true }
    }
    func answerEnd(_ yes: Bool) {
        guard confirmEnd else { return }
        withAnimation(.easeOut(duration: 0.18)) { confirmEnd = false }
        if yes && endAsked {
            collapse()
            endSession()
        }
    }
    /// "First screen" in the power menu
    func leaveForStart() {
        confirmEnd = false
        collapse()
        backToStart()
    }

    func setHudLevel(_ level: Int) {
        var h = hud
        if level == 4 && h.level != 4 { h.custom = h.items }   // start from what was shown until now
        h.level = level
        withAnimation(ChromeModel.spring) { hud = h }
    }

    /// Shown while switched on, and while its settings are open (to see what they do)
    var hudShown: Bool { state.hudOn }

    var hudText: HudText {
        let l = live, s = state, on = hud.items
        var t = HudText()
        guard l.streaming else {
            t.picture = [l.phoneLinked ? T("영상 기다리는 중…") : T("연결 기다리는 중…")]
            return t
        }
        // the picture
        var head: [String] = []
        if on.contains(.res) { head.append("\(l.width)×\(l.height)") }
        if on.contains(.hdr), l.hdr { head.append("HDR") }
        if on.contains(.codec), !l.codec.isEmpty { head.append(l.codec) }
        if !head.isEmpty { t.picture.append(head.joined(separator: " · ")) }
        let target = on.contains(.target) && s.haveConfig
        if on.contains(.fps) { t.picture.append(target ? "\(l.fps)/\(s.fps) fps" : "\(l.fps) fps") }
        if on.contains(.mbps) { t.picture.append(String(format: "%.1f", l.mbps) + (target ? "/\(s.kbps / 1000) Mbps" : " Mbps")) }
        if target && !on.contains(.fps) && !on.contains(.mbps) { t.pictureMore.append(T("목표 %@ fps · %@ Mbps", "\(s.fps)", "\(s.kbps / 1000)")) }
        else if target && !on.contains(.fps) { t.pictureMore.append(T("목표 %@ fps", "\(s.fps)")) }
        else if target && !on.contains(.mbps) { t.pictureMore.append(T("목표 %@ Mbps", "\(s.kbps / 1000)")) }
        if on.contains(.frame) { t.pictureMore.append(String(format: T("프레임 %.0f kB"), l.frameKB)) }
        if on.contains(.gap) { t.pictureMore.append(String(format: T("간격 최대 %.1f ms"), l.gapMs)) }
        // the connection (measured on the phone)
        let has = l.hasPhone
        if on.contains(.ping) {
            t.link.append(has ? T("핑 %@ ms", "\(l.pingMs)") + (on.contains(.pingVar) ? " (±\(l.pingVarMs))" : "") : T("핑 –"))
        } else if on.contains(.pingVar) {
            t.link.append(has ? T("핑 변동 ±%@ ms", "\(l.pingVarMs)") : T("핑 변동 –"))
        }
        let range = on.contains(.hostRange) && has && l.hostMinMs >= 0
        if on.contains(.host) {
            t.link.append(has ? String(format: T("호스트 %.1f ms"), l.hostMs) + (range ? String(format: " (%.1f–%.1f)", l.hostMinMs, l.hostMaxMs) : "") : T("호스트 –"))
        } else if range {
            t.link.append(String(format: T("호스트 %.1f–%.1f ms"), l.hostMinMs, l.hostMaxMs))
        }
        if on.contains(.loss) { t.link.append(has ? String(format: T("손실 %.1f%%"), l.lossPct) : T("손실 –")) }
        if on.contains(.lost) { t.linkMore.append(has ? T("유실 %@/%@", "\(l.lost)", "\(l.received + l.lost)") : T("유실 –")) }
        if on.contains(.audio) { t.linkMore.append(l.audioMs < 0 ? T("소리 꺼짐") : T("소리 버퍼 %@ ms", "\(l.audioMs)")) }
        return t
    }
}

// MARK: - Views

struct ChromeRoot: View {
    @ObservedObject var m: ChromeModel
    @Namespace private var ns

    // (made again when the language changes: this view's own texts, and everything under it)
    @ObservedObject var language = Lang.shared
    var body: some View { languageBody.followsLanguage() }

    @ViewBuilder private var languageBody: some View {
        ZStack(alignment: .top) {
            HudLayer(m: m)
            TitleBarView(m: m)
            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 8) {
                    if m.pillShown {
                        ControlStack(m: m, ns: ns)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("chrome")) } action: { m.blockFrame = $0 }
                    } else if m.handleShown {
                        // the handle and the pill share one glass id, so one grows out of the other
                        Color.clear
                            .frame(width: 44, height: 5)
                            .glassEffect(.regular.tint(Color.ink.opacity(0.45)), in: .capsule)
                            .glassEffectID("pill", in: ns)
                    }
                }
            }
            .padding(.top, m.topInset + 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { m.viewSize = $0 }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 10) {
                if !m.notices.isEmpty {
                    NoticeView(lines: m.notices)
                        .transition(.scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity))
                }
                if m.hudShown && m.hud.position == 3 && !m.hudText.lines.isEmpty {
                    HudBlock(lines: m.hudText.lines, dot: m.dotColor, cfg: m.hud)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .padding(m.notices.isEmpty ? 12 : 16)
        }
        .overlay {
            if m.confirmEnd { EndSessionQuestion(m: m) }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: m.notices)
        .animation(.easeInOut(duration: 0.25), value: m.hudShown)
        .animation(ChromeModel.spring, value: m.hud.position)
        .coordinateSpace(name: "chrome")
        .ignoresSafeArea()
    }
}

// MARK: Stream status display

/// One pill (or, with several lines, one block) of the status display: light glass with the text in it
struct HudBlock: View {
    var lines: [String]
    var dot: Color?
    var cfg: HudConfig
    var trailing = false
    var body: some View {
        let f = CGFloat(cfg.fontSize)
        let shape = RoundedRectangle(cornerRadius: f * 1.05, style: .continuous)
        VStack(alignment: trailing ? .trailing : .leading, spacing: f * 0.28) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                HStack(spacing: f * 0.5) {
                    if i == 0, let dot { Circle().fill(dot).frame(width: f * 0.62, height: f * 0.62) }
                    Text(line).lineLimit(1)
                }
            }
        }
        .font(.system(size: f, weight: .medium)).monospacedDigit()
        .foregroundStyle(cfg.glass ? Color.white.opacity(0.9) : cfg.textColor)
        // stays readable with the pill fully see-through
        .shadow(color: .black.opacity(cfg.glass || cfg.backAlpha < 0.5 ? 0.5 : 0), radius: 1.5, y: 0.5)
        .padding(.horizontal, f).padding(.vertical, f * 0.45)
        .background {
            if cfg.glass {
                ZStack {
                    shape.fill(.ultraThinMaterial).opacity(cfg.blur)     // the frosting; the glass itself blurs only lightly
                    Color.clear.glassEffect(.clear, in: shape)
                }
                .opacity(1 - cfg.clear)
            } else {
                shape.fill(cfg.backColor.opacity(cfg.backAlpha))
            }
        }
    }
}

/// The status display at the top (both sides or one corner) or the bottom right; bottom left sits with the notices
struct HudLayer: View {
    @ObservedObject var m: ChromeModel
    var body: some View {
        let cfg = m.hud, pos = cfg.position
        ZStack {
            if m.hudShown && pos != 3 {
                let t = m.hudText
                if pos == 0 {
                    split(t, cfg)
                } else if !t.lines.isEmpty {
                    HudBlock(lines: t.lines, dot: m.dotColor, cfg: cfg, trailing: pos == 2 || pos == 4)
                        .opacity(pos == 1 && m.barShown ? 0 : 1)      // the title bar's buttons go there
                        .padding(.horizontal, 12)
                        .padding(.top, m.topInset > 0 ? 5 : 12).padding(.bottom, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: pos == 1 ? .topLeading : pos == 2 ? .topTrailing : .bottomTrailing)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: m.barShown)
    }

    /// Left and right of the top edge; covering the notch they sit in the strip beside it.
    /// What does not fit on one line goes on more lines below (the pill becomes a block).
    @ViewBuilder private func split(_ t: HudText, _ cfg: HudConfig) -> some View {
        let side = m.notchSideWidth > 0 ? m.notchSideWidth - 20 : nil
        let left = t.left, right = t.right
        // one line sits in the middle of the notch strip; more lines start at the same place and go down
        let f = CGFloat(cfg.fontSize)
        let top = m.topInset > 0 ? max((m.topInset - f * 2.15) / 2, 2) : 10
        HStack(alignment: .top, spacing: 0) {
            fitted(left, dot: m.dotColor, cfg, trailing: false)
                .opacity(m.barShown ? 0 : 1)
                .frame(maxWidth: side ?? .infinity, alignment: .topLeading)
            Spacer(minLength: 8)
            fitted(right, dot: left.isEmpty ? m.dotColor : nil, cfg, trailing: true)
                .frame(maxWidth: side ?? .infinity, alignment: .topTrailing)
        }
        .padding(.horizontal, 10)
        .padding(.top, top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    @ViewBuilder private func fitted(_ layouts: [[String]], dot: Color?, _ cfg: HudConfig, trailing: Bool) -> some View {
        if !layouts.isEmpty {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(layouts.enumerated()), id: \.offset) { _, lines in
                    HudBlock(lines: lines, dot: dot, cfg: cfg, trailing: trailing)
                }
            }
        }
    }
}

/// Glass title bar that fades out downwards + the window buttons
struct TitleBarView: View {
    @ObservedObject var m: ChromeModel
    var body: some View {
        // In a window the bar is 30 pt of glass that fades over the next 34;
        // covering the notch, it fills the notch strip and fades just below it.
        let solid: CGFloat = m.topInset > 0 ? m.topInset : 30
        let height = solid + 34
        ZStack(alignment: .top) {
            if m.barShown {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .glassEffect(.regular, in: .rect)
                    .mask(LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(0.85), location: solid / height * 0.7),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
                HStack(spacing: 12) {
                    TrafficLights(windowed: m.windowed, green: { m.greenFrame = $0 }) { m.windowAction($0) }
                    NameChip()
                    Spacer(minLength: 0)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("chrome")) } action: {
                    // clicks are taken by the buttons and the name block, not by the empty rest of the bar
                    m.barFrame = CGRect(x: 0, y: $0.minY, width: 190, height: $0.height)
                }
                .padding(.horizontal, 14)
                .frame(height: solid + 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

/// Close / minimize / full screen. Plain glass until the pointer comes near; then they take
/// their colours and show their symbols, and go back to glass when it leaves.
struct TrafficLights: View {
    /// A plain window (not covering the screen, not full screen)
    var windowed = true
    /// The window can go full screen at all (the first screen cannot)
    var canFullscreen = true
    /// With the pointer resting on the green button, a menu for placing the window comes up
    /// ("왼쪽 절반", "채우기" …), as macOS has on its own green button (`TileMenu`)
    /// Told where the green button is (in the "chrome" space), for its menu
    var green: ((CGRect) -> Void)? = nil
    var action: (WindowAction) -> Void
    @State private var near = false
    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 9) {
                light(.close, Color(red: 1.0, green: 0.37, blue: 0.34), "xmark", enabled: true)
                light(.minimize, Color(red: 1.0, green: 0.74, blue: 0.18), "minus", enabled: windowed)
                light(.fullscreen, Color(red: 0.16, green: 0.78, blue: 0.25),
                      windowed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left", enabled: canFullscreen)
            }
        }
        // "near" = a margin around the three buttons, without changing where they sit
        .padding(12).contentShape(Rectangle()).onHover { near = $0 }.padding(-12)
        .animation(.easeInOut(duration: 0.2), value: near)
    }
    private func light(_ action: WindowAction, _ color: Color, _ symbol: String, enabled: Bool) -> some View {
        // The colour is painted inside the glass (a glass tint turns grey whenever Selucid is not the active app).
        let c = enabled ? color : Color.gray
        return Button { self.action(action) } label: {
            Image(systemName: symbol)
                .font(.system(size: 7.5, weight: .black))
                .foregroundStyle(.black.opacity(0.6))
                .opacity(near && enabled ? 1 : 0)
                .frame(width: 14, height: 14)
                .background(Circle().fill(LinearGradient(colors: [c.opacity(0.95), c.opacity(0.68)],
                                                         startPoint: .top, endPoint: .bottom))
                                    .opacity(near ? 1 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("chrome")) } action: { if action == .fullscreen { green?($0) } }
        .glassEffect(.regular.interactive(enabled), in: .circle)
    }
}

/// Where the window can be put from the green button's menu
enum WindowTile: Int { case left, right, top, bottom, fill, center, fullScreen }

/// The green button here is drawn by the app, so macOS's menu for placing a window (the one that comes
/// up with the pointer on a window's green button: "화면 왼쪽에 채우기", "채우기" …) had nowhere to come from.
/// (The window's own green button, laid unseen over the drawn one, does not notice the pointer.) So the
/// same choices are in a menu of the app's own, which comes up when the pointer rests on the green button
/// (`ChromeController.pointer`: SwiftUI is not told that the pointer is on a button this near the window's top).
enum TileMenu {
    private final class Target: NSObject {
        var pick: (WindowTile) -> Void = { _ in }
        @objc func picked(_ item: NSMenuItem) { if let t = WindowTile(rawValue: item.tag) { pick(t) } }
    }
    /// at: where the menu's top left corner goes, in `v`
    static func pop(in v: NSView, at: NSPoint, pick: @escaping (WindowTile) -> Void) {
        guard v.window != nil else { return }
        let target = Target()
        target.pick = pick
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ tile: WindowTile, _ title: String, _ symbol: String) {
            let item = NSMenuItem(title: title, action: #selector(Target.picked(_:)), keyEquivalent: "")
            item.target = target
            item.tag = tile.rawValue
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        add(.left, T("왼쪽 절반"), "rectangle.lefthalf.filled")
        add(.right, T("오른쪽 절반"), "rectangle.righthalf.filled")
        add(.top, T("위쪽 절반"), "rectangle.tophalf.filled")
        add(.bottom, T("아래쪽 절반"), "rectangle.bottomhalf.filled")
        menu.addItem(.separator())
        add(.fill, T("채우기"), "rectangle.inset.filled")
        add(.center, T("가운데"), "rectangle.center.inset.filled")
        menu.addItem(.separator())
        add(.fullScreen, T("전체 화면"), "arrow.up.left.and.arrow.down.right")
        menu.popUp(positioning: nil, at: at, in: v)
    }
}

/// The app name on its own flat block of glass, a little more frosted than the bar behind it.
/// Pointer on it: more frosted still. Pressed: it grows a little. (It does nothing yet.)
struct NameChip: View {
    var text = "Soras"
    @State private var hover = false
    var body: some View {
        Button {} label: {
            Text(text).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 11).frame(height: 24)
        }
        .buttonStyle(ChipStyle(hover: hover))
        .onHover { hover = $0 }
    }
}

struct ChipStyle: ButtonStyle {
    var hover: Bool
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            // extra frosting on top of the glass's own blur
            .background(shape.fill(.ultraThinMaterial).opacity(hover ? 0.95 : 0.45))
            .contentShape(shape)
            .glassEffect(.regular.interactive(), in: shape)
            .scaleEffect(configuration.isPressed ? 1.09 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.55), value: configuration.isPressed)
            .animation(.easeInOut(duration: 0.2), value: hover)
    }
}

/// The power button's card, in the middle of the screen. Everything behind it is dimmed and takes no
/// clicks; a click beside the card or Esc closes it.
/// First page: back / end the session / the first screen, under a colourless power sign.
/// "End the session" slides the part under the sign over to the question, and the sign turns red.
struct EndSessionQuestion: View {
    @ObservedObject var m: ChromeModel
    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture { m.answerEnd(false) }
                .transition(.opacity)
            VStack(spacing: 0) {
                Image(systemName: "power")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(ChromeModel.mutedRed.opacity(0.88)))
                    .padding(.bottom, 18)
                Text(T("정말로 세션을 종료하시겠습니까?"))
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.bottom, 16)
                HStack(spacing: 10) {
                    choice(T("세션 종료"), weight: .semibold) { m.answerEnd(true) }
                        .buttonStyle(.glassProminent).tint(ChromeModel.mutedRed)
                    choice(T("취소")) { m.answerEnd(false) }
                        .buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 22).padding(.top, 24).padding(.bottom, 20)
            .frame(width: 348)
            .glassEffect(.regular, in: .rect(cornerRadius: 26))
            .transition(.scale(scale: 0.88).combined(with: .opacity))
            // Esc, whatever has the keyboard
            .background(Button("") { m.answerEnd(false) }.keyboardShortcut(.cancelAction).opacity(0))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choice(_ title: String, weight: Font.Weight = .medium, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: weight)).frame(maxWidth: .infinity).frame(height: 26)
        }
    }
}

/// Request results and hints, bottom left
struct NoticeView: View {
    var lines: [Notice]
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(lines) { l in
                HStack(spacing: 8) {
                    Image(systemName: l.symbol).font(.system(size: 11, weight: .bold)).frame(width: 16)
                    Text(l.text).font(.system(size: 12.5, weight: .medium)).monospacedDigit().lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

// MARK: Control block (the pill and everything it grows into)

/// The pill, and under it what is open. Panels come as separate pieces of glass, one per group of
/// controls (like Control Center); a page (a graph opened large, the status display's settings) and the
/// phone app's settings are one piece instead: the pill and the pieces under it run together into it.
/// All of it is the system's own glass, so it follows the Liquid Glass look picked in System Settings.
struct ControlStack: View {
    @ObservedObject var m: ChromeModel
    var ns: Namespace.ID
    /// How tall the pieces under the pill are (until they have been seen: about)
    @State private var natural: [ChromePanel: CGFloat] = [.stats: 250, .stream: 470]
    var body: some View {
        VStack(spacing: ControlStack.gap) {
            // always the same piece: the pill, or what it grows into (so its size and shape spring from one to the other)
            ControlBlock(m: m).glassEffectID("pill", in: ns)
            if !m.onePiece {
                if m.soundOpen {
                    SoundRow(m: m)
                        .padding(.horizontal, 10).frame(height: 50)
                        .frame(width: m.pillWidth)
                        .glassEffect(.regular, in: .capsule)
                        .glassEffectID("sound", in: ns)
                }
                if let open = m.open, open == .stats || open == .stream {
                    // what the window has left under the pill (and the volume row). The pieces are never cut
                    // off by a small window: if they are taller than that, they scroll under the pill.
                    let room = m.room(under: 40 + ControlStack.gap + (m.soundOpen ? 50 + ControlStack.gap : 0))
                    if (natural[open] ?? 0) > room + 1 {
                        // (glass is not cut off by what it scrolls in: here the pieces are plain, on one
                        // piece of glass that is as tall as the window allows)
                        ScrollView(.vertical) { pieces(open).environment(\.flatPieces, true) }
                            .frame(width: m.pillWidth, height: room)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .glassEffect(.regular, in: .rect(cornerRadius: 22))
                            .glassEffectID("scrolled", in: ns)
                    } else {
                        pieces(open)
                    }
                }
            }
        }
        .fixedSize()
    }
    @ViewBuilder private func pieces(_ open: ChromePanel) -> some View {
        Group {
            if open == .stats { StatsBlocks(m: m, history: m.history, ns: ns) } else { StreamBlocks(m: m, ns: ns) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
            if abs((natural[open] ?? 0) - h) > 0.5 { natural[open] = h }
        }
    }
    static let gap: CGFloat = 8
    /// The pieces need at least this much room
    static let piecesMin: CGFloat = 340
}

/// The pieces under the pill are in a scrolling piece of glass (a small window): they are plain, not glass
private struct FlatPiecesKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var flatPieces: Bool {
        get { self[FlatPiecesKey.self] }
        set { self[FlatPiecesKey.self] = newValue }
    }
}
/// Glass for a piece under the pill; a plain fill where glass cannot be (`flatPieces`)
struct PieceGlass<S: Shape>: ViewModifier {
    @Environment(\.flatPieces) private var flat
    var shape: S
    var interactive = false
    func body(content: Content) -> some View {
        if flat {
            content.background(shape.fill(Color.ink.opacity(0.09)))
        } else {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        }
    }
}
extension View {
    func pieceGlass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        modifier(PieceGlass(shape: shape, interactive: interactive))
    }
    /// The "저장 후 적용" button: glass, or plain where glass cannot be
    @ViewBuilder func applyButton(_ flat: Bool) -> some View {
        if flat { buttonStyle(.borderedProminent) } else { buttonStyle(.glassProminent) }
    }
}

/// What is under a page's top row: as tall as it needs, but no taller than the window has room for.
/// Then it scrolls (so a small window never cuts a page off).
struct FitScroll<Content: View>: View {
    var room: CGFloat
    @State private var height: CGFloat
    private let content: () -> Content
    /// about: how tall it will be, more or less (until it has been measured)
    init(room: CGFloat, about: CGFloat, @ViewBuilder content: @escaping () -> Content) {
        self.room = room
        _height = State(initialValue: about)
        self.content = content
    }
    var body: some View {
        ScrollView(.vertical) {
            content().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                withAnimation(ChromeModel.spring) { height = h }
            }
        }
        .scrollIndicators(height > room + 1 ? .automatic : .never)
        .scrollDisabled(height <= room + 1)
        .frame(height: min(height, room))
    }
}

/// A group of controls on its own piece of glass
struct GlassBlock<Content: View>: View {
    var width: CGFloat
    var radius: CGFloat = 22
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .padding(padding)
            .frame(width: width, alignment: .leading)
            .pieceGlass(.rect(cornerRadius: radius))
    }
}

/// One piece for a page slid in, or for the phone app's settings. The settings are a lot of small text:
/// they arrive as glass and then turn plain dark (no glass, no tint), so they read like a normal window.
struct ControlBlock: View {
    @ObservedObject var m: ChromeModel
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: m.onePiece ? 24 : 20, style: .continuous)
        let solid = m.settingsSolid
        ZStack(alignment: .top) {
            switch m.page {
            case .root: RootPage(m: m).transition(slide)
            case .graph(let kind): GraphPage(m: m, kind: kind).transition(slide)
            case .hud: HudPage(m: m).transition(slide)
            case .mouse: MousePage(m: m).transition(slide)
            case .mouseAdvanced: MouseAdvancedPage(m: m).transition(slide)
            case .clipboard: ClipboardPage(m: m).transition(slide)
            case .power: PowerPage(m: m).transition(slide)
            }
        }
        .background {
            shape.fill(ControlBlock.dark).opacity(solid ? 1 : 0)
        }
        .overlay { shape.strokeBorder(Color.ink.opacity(solid ? 0.09 : 0), lineWidth: 1).allowsHitTesting(false) }
        .clipShape(shape)
        .glassEffect(solid ? .identity : .regular, in: shape)
        .shadow(color: .black.opacity(solid ? 0.45 : 0), radius: 18, y: 6)
        .animation(ChromeModel.spring, value: m.state.hudOn)
    }
    /// What the settings turn into: about the colour tinted glass has over a dark picture
    static let dark = Color.selucidGrey
    private var slide: AnyTransition {
        switch m.move {
        case .fade: return .opacity
        case .push: return .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                       removal: .move(edge: .leading).combined(with: .opacity))
        case .pop: return .asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                      removal: .move(edge: .trailing).combined(with: .opacity))
        }
    }
}

struct PillButton<Label: View>: View {
    var active = false
    var tint: Color? = nil                       // set: the button is filled with this colour
    var onHover: ((Bool) -> Void)? = nil
    var action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            label()
                .frame(minWidth: 30, minHeight: 30)
                .background(Capsule().fill(tint.map { $0.opacity(hover ? 0.34 : 0.22) }
                                           ?? Color.ink.opacity(active ? 0.22 : hover ? 0.12 : 0)))
                .contentShape(Rectangle())   // the whole box, so a click near the rounded ends still counts
        }
        .buttonStyle(.plain)
        .onHover { hover = $0; onHover?($0) }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// Small quiet button inside a panel
struct SoftButton<Label: View>: View {
    var action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            label()
                .background(Capsule().fill(Color.ink.opacity(hover && enabled ? 0.24 : 0.13)))
                .contentShape(Capsule())
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// The status at the left of a stream's pill (Soras, Moonlight, scrcpy): the dot and the text, in the middle
/// of the room the widest numbers would take, so the pill does not change width as the numbers grow.
/// (No divider after it: its own padding takes that room.)
struct PillStatus: View {
    var dot: Color
    var text: String
    var widest: String
    var body: some View {
        ZStack {
            HStack(spacing: 7) {
                Circle().frame(width: 8, height: 8)
                Text(widest)
            }
            .hidden().accessibilityHidden(true)
            HStack(spacing: 7) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(text)
            }
        }
        .font(.system(size: 12.5, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize()
        .padding(.horizontal, 14.5)
    }
    /// With a panel under the pill, the speaker's piece is already as wide as with the volume arrow in it
    static let soundRoom: CGFloat = 45
}

/// The pill itself: status · sound · full screen · stream settings · the phone app's settings
struct PillRow: View {
    @ObservedObject var m: ChromeModel
    @State private var overSound = false
    var body: some View {
        let muted = m.state.muted
        HStack(spacing: 2) {
            // (with the settings off the pill, the status is only read: nothing opens under it)
            PillButton(active: m.open == .stats) { m.toggle(.stats) } label: {
                PillStatus(dot: m.dotColor, text: m.summary, widest: m.summaryWidest)
            }
            .allowsHitTesting(m.pillSettings)
            // a click switches the sound off / on at once; with the pointer on it the same piece grows
            // a little to the right and a small arrow appears in it, which opens the volume row
            HStack(spacing: 0) {
                Button { m.setMuted(!muted) } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(muted ? ChromeModel.mutedRed : Color.ink)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(muted ? T("소리 켜기") : T("음소거")).accessibilityLabel(muted ? T("소리 켜기") : T("음소거"))
                if inlineVolume {
                    HStack(spacing: 8) {
                        VolumeSlider(m: m).frame(width: 190)
                        VolumeText(m: m)
                    }
                    .padding(.leading, 2).padding(.trailing, 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.3, anchor: .leading)))
                } else if overSound || m.soundOpen {
                    Button { m.toggleSound() } label: {
                        Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .bold))
                            .rotationEffect(.degrees(m.soundOpen ? 180 : 0))
                            .padding(.trailing, 5)
                            .frame(width: 19, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, -4)   // close to the speaker: they are one thing
                    .help(T("볼륨")).accessibilityLabel(T("볼륨"))
                    .transition(.opacity.combined(with: .scale(scale: 0.5, anchor: .leading)))
                }
            }
            // with a panel under the pill, the room for the volume arrow is kept already, so the pointer on the
            // speaker does not make the pill (and the panels, as wide as it) grow
            .frame(minWidth: panelsUnder && !inlineVolume ? PillStatus.soundRoom : nil)
            .background(Capsule().fill(muted ? ChromeModel.mutedRed.opacity(overSound ? 0.34 : 0.22)
                                             : Color.ink.opacity(m.soundOpen || inlineVolume ? 0.22 : overSound ? 0.12 : 0)))
            .onHover { inside in withAnimation(ChromeModel.spring) { overSound = inside } }
            // window <-> full screen (whichever kind the phone's settings chose)
            PillButton { m.windowAction(.fullscreen) } label: {
                Image(systemName: m.windowed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 12.5, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
            }
            .help(m.windowed ? T("전체 화면") : T("창으로 보기")).accessibilityLabel(m.windowed ? T("전체 화면") : T("창으로 보기"))
            if m.pillIcons {
                // (one group: the two leave for the menu bar together, and come back together)
                HStack(spacing: 2) {
                    PillButton(active: m.open == .stream) { m.toggle(.stream) } label: {
                        Image(systemName: "switch.2").font(.system(size: 13, weight: .medium))
                    }
                    .help(T("화면 · 스트림 설정")).accessibilityLabel(T("화면 · 스트림 설정"))
                    GearButton(m: m, p: m.phone)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("chrome")) } action: { m.iconsFrame = $0 }
                .allowsHitTesting(m.pillSettings)
                // out: they slip up and away (a drop of glass takes them on from there); in: they grow in place
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.3)),
                                        removal: .opacity.combined(with: .scale(scale: 0.3)).combined(with: .offset(y: -14))))
            }
            if !inlineVolume {
                PillButton { m.askEnd() } label: {
                    Image(systemName: "power").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ChromeModel.mutedRed)
                }
                .help(T("세션 종료 · 메인 화면")).accessibilityLabel(T("세션 종료 · 메인 화면"))
                .transition(.opacity.combined(with: .scale(scale: 0.5)))
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 40)
        .animation(.easeInOut(duration: 0.25), value: muted)
        .animation(ChromeModel.spring, value: inlineVolume)
    }
    /// The phone settings are open: the volume bar is in the pill (not in a row under it)
    private var inlineVolume: Bool { m.open == .settings && m.page == .root }
    /// Something hangs under the pill: the volume row, the status details or the stream settings
    private var panelsUnder: Bool { m.soundOpen || m.open == .stats || m.open == .stream }
}

/// The pill, and under it the panel that is open
/// The pill at the top of the one piece, and the phone app's settings under it
struct RootPage: View {
    @ObservedObject var m: ChromeModel
    /// How wide the pill is with the phone settings up (the volume bar is in it then)
    @State private var settingsPill: CGFloat = 0
    var body: some View {
        let settings = m.open == .settings
        // with pieces under it the pill is at least as wide as they need; they are then exactly as wide as the pill
        let pieces = m.soundOpen || m.open == .stats || m.open == .stream
        // with the phone settings up the top row is as wide as they are, the pill in its middle and
        // the power button, already opened, at its right
        let top = SettingsPanel.width(m, m.phone) ?? 760
        // their names beside the icons only where the row has the room for both sets and the pill between
        // them (in English and German the names are long, and the row ran out of the window)
        let names = [T("돌아가기"), T("세션 종료"), T("PC 목록")].reduce(CGFloat(0)) { $0 + TextMeasure.width($1, 12, .medium) + 16 + 6 + 24 } + 12
        let labels = top >= 1180 && top - 20 >= (settingsPill > 0 ? settingsPill : m.pillWidth + 360) + 2 * (names + 10)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                // the way out sits beside the pill, never on it; the same room is kept empty on the left,
                // so the pill stays in the very middle of the row whatever the language makes its width
                if settings {
                    PowerChoices(m: m, labels: labels).hidden().accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                PillRow(m: m)
                    .frame(minWidth: !settings && pieces ? ControlStack.piecesMin : nil)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                        if !settings, abs(m.pillWidth - w) > 0.5 { m.pillWidth = w }
                        if settings, m.page == .root, abs(settingsPill - w) > 0.5 { settingsPill = w }
                    }
                    .fixedSize()
                if settings {
                    Spacer(minLength: 0)
                    PowerChoices(m: m, labels: labels).transition(.opacity)
                }
            }
            .padding(.horizontal, settings ? 10 : 0)
            .frame(minWidth: settings ? top : nil)
            if settings {
                SettingsPanel(m: m, p: m.phone).transition(.opacity)
            }
        }
        .fixedSize()
    }
}

/// The power menu, as the pill turns into it: back at the top, then the three ways out
struct PowerPage: View {
    @ObservedObject var m: ChromeModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BackButton { m.go(.root) }
                Text(T("돌아가기")).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Circle().fill(m.dotColor).frame(width: 7, height: 7)
                Text(m.summary).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 8).frame(height: 44)
            Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1).padding(.horizontal, 12)
            VStack(spacing: 2) {
                PowerRow(symbol: "power", title: T("세션 종료"), danger: true) { m.askEndForSure() }
                    .disabled(!m.canEnd)
                PowerRow(symbol: "square.grid.2x2.fill", title: T("PC 목록")) { m.leaveForStart() }
            }
            .padding(6)
        }
        .frame(width: max(m.pillWidth, 300))
    }
}

/// One way out in the power menu: a round icon and its name; the whole row lights up under the pointer
/// (red for ending the session)
struct PowerRow: View {
    var symbol: String
    var title: String
    var danger = false
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        let red = ChromeModel.mutedRed
        let lit = hover && enabled
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(danger ? (lit ? Color.white : red) : Color.ink)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(danger && lit ? Color.ink.opacity(0.22) : Color.ink.opacity(0.14)))
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(lit ? (danger ? red.opacity(0.85) : Color.ink.opacity(0.12)) : Color.clear))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: lit)
    }
}

/// The power menu laid out in a row (top right of the phone settings)
struct PowerChoices: View {
    @ObservedObject var m: ChromeModel
    var labels: Bool
    var body: some View {
        HStack(spacing: 6) {
            choice("arrow.uturn.backward", T("돌아가기")) { m.toggle(.settings) }
            choice("power", T("세션 종료"), danger: true) { m.askEndForSure() }.disabled(!m.canEnd)
            choice("square.grid.2x2.fill", T("PC 목록")) { m.leaveForStart() }
        }
    }
    private func choice(_ symbol: String, _ title: String, danger: Bool = false, _ action: @escaping () -> Void) -> some View {
        PowerChip(symbol: symbol, title: labels ? title : nil, danger: danger, action: action)
            .help(title).accessibilityLabel(title)
    }
}

struct PowerChip: View {
    var symbol: String
    var title: String?
    var danger = false
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        let red = ChromeModel.mutedRed
        let lit = hover && enabled
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(danger ? (lit ? Color.white : red) : Color.ink)
                if let title { Text(title).font(.system(size: 12, weight: .medium)) }
            }
            .padding(.horizontal, title == nil ? 0 : 12)
            .frame(minWidth: 30, minHeight: 30)
            .background(Capsule().fill(lit ? (danger ? red.opacity(0.85) : Color.ink.opacity(0.24)) : Color.ink.opacity(0.13)))
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: lit)
    }
}

/// Round "back" button at the left of a page's top row
struct BackButton: View {
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.ink.opacity(hover ? 0.3 : 0.18)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(T("뒤로")).accessibilityLabel(T("뒤로"))
    }
}

/// Top row of a page that slid in: the way back at the far left, then what the page is
struct PageHeader: View {
    @ObservedObject var m: ChromeModel
    var title: String
    var note = ""
    var body: some View {
        HStack(spacing: 0) {
            BackButton { m.go(.root) }
            Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 10)
            if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 7) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
    }
}

struct GraphPage: View {
    @ObservedObject var m: ChromeModel
    var kind: GraphKind
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(m: m, title: kind.title, note: T("최근 1분"))
            GraphDetail(kind: kind, history: m.history).padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
        }
        .fixedSize()
    }
}

struct HudPage: View {
    @ObservedObject var m: ChromeModel
    var body: some View {
        let on = m.state.hudOn
        // (as wide as its two rows of choices need in the language in use, but never wider than the window)
        let width = on ? min(HudSettings.width + 32, m.pageRoom) : max(m.pillWidth, 300)
        // switched on, its settings run down under the title (the piece grows); off, only the title row
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                BackButton { m.go(.root) }
                Text(T("스트리밍 상태 표시")).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(get: { on }, set: { m.setHud($0) }))
                    .toggleStyle(.switch).labelsHidden()
                    .accessibilityLabel(T("스트리밍 상태 표시"))
            }
            .padding(.leading, 8).padding(.trailing, 14)
            .frame(height: 44)
            if on {
                FitScroll(room: m.room(under: 44), about: 380) {
                    HudSettings(m: m, width: width - 32).padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
                }
                .transition(.opacity)
            }
        }
        .frame(width: width)
        .fixedSize()
    }
}

struct SparkLine: Shape {
    var values: [Float]
    var top: Float
    var slots = 0               // samples the full width stands for (0 = as many as there are)
    var inset: CGFloat = 3      // keeps the line off the tile's edges
    var filled = false          // closed down to the bottom, for the shading under the line
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard values.count > 1, top > 0 else { return p }
        let n = max(slots, values.count)
        let first = r.maxX - r.width * CGFloat(values.count - 1) / CGFloat(n - 1)
        for (i, v) in values.enumerated() {
            let x = first + r.width * CGFloat(i) / CGFloat(n - 1)
            let y = r.maxY - inset - (r.height - inset * 2) * CGFloat(min(max(v, 0) / top, 1))
            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        if filled {
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: first, y: r.maxY)); p.closeSubpath()
        }
        return p
    }
}

/// Small graph in the status panel; a click opens it large
struct GraphTile: View {
    var kind: GraphKind
    var values: [Float]
    /// On its own piece of glass (no dark box, rounder, taller)
    var block = false
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            let top: Float = kind == .fps ? 150 : max(80, (values.max() ?? 0) * 1.3)
            let r: CGFloat = block ? 22 : 10
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: r, style: .continuous).fill(Color.paper.opacity(block ? (hover ? 0 : 0.08) : hover ? 0.2 : 0.3))
                let inset: CGFloat = block ? 8 : 3
                SparkLine(values: values, top: top, slots: 120, inset: inset, filled: true)
                    .fill(LinearGradient(colors: [Color.ink.opacity(0.16), Color.ink.opacity(0)], startPoint: .top, endPoint: .bottom))
                SparkLine(values: values, top: top, slots: 120, inset: inset)
                    .stroke(Color.ink.opacity(0.92), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                HStack {
                    Text(kind.unit)
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").opacity(hover ? 1 : 0)
                }
                .font(.system(size: block ? 11 : 10)).foregroundStyle(.secondary)
                .padding(.horizontal, block ? 14 : 7).padding(.vertical, block ? 9 : 4)
            }
            .frame(height: block ? 76 : 46)
            .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.ink.opacity(block ? 0 : hover ? 0.3 : 0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
        .help(T("크게 보기"))
    }
}

/// One graph opened large: scale on both axes and the numbers behind it
struct GraphDetail: View {
    var kind: GraphKind
    @ObservedObject var history: StatsHistory
    private let chartHeight: CGFloat = 190, axisWidth: CGFloat = 36, divisions = 4

    /// Top of the scale: 4 equal steps of a round size that fit the highest value
    private func scaleTop(_ peak: Float) -> Float {
        var unit: Float = 1
        while unit * 10 * Float(divisions) < peak { unit *= 10 }
        for k: Float in [1, 2, 3, 4, 5, 10] where unit * k * Float(divisions) >= peak { return unit * k * Float(divisions) }
        return unit * 10 * Float(divisions)
    }

    var body: some View {
        let v = history.values(kind)
        let peak = v.max() ?? 0, low = v.min() ?? 0
        let avg = v.isEmpty ? 0 : v.reduce(0, +) / Float(v.count)
        let top = scaleTop(max(peak, 1))
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                stat(T("현재"), v.last ?? 0); stat(T("평균"), avg); stat(T("최저"), low); stat(T("최고"), peak)
            }
            HStack(alignment: .top, spacing: 6) {
                // y axis: numbers at the grid lines, top to bottom
                ZStack(alignment: .topTrailing) {
                    ForEach(0...divisions, id: \.self) { i in
                        Text(kind.text(top * Float(divisions - i) / Float(divisions)))
                            .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                            .frame(height: 12)
                            .offset(y: chartHeight * CGFloat(i) / CGFloat(divisions) - 6)
                    }
                }
                .frame(width: axisWidth, height: chartHeight, alignment: .topTrailing)
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.paper.opacity(0.3))
                    Path { p in
                        for i in 1..<divisions {
                            let y = chartHeight * CGFloat(i) / CGFloat(divisions)
                            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: 2000, y: y))
                        }
                    }
                    .stroke(Color.ink.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    SparkLine(values: v, top: top, slots: StatsHistory.count, inset: 0, filled: true)
                        .fill(LinearGradient(colors: [Color.ink.opacity(0.2), Color.ink.opacity(0)], startPoint: .top, endPoint: .bottom))
                    SparkLine(values: v, top: top, slots: StatsHistory.count, inset: 0)
                        .stroke(Color.ink.opacity(0.95), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                }
                .frame(height: chartHeight)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            // x axis: how long ago (the newest sample is at the right edge)
            HStack {
                ForEach([T("60초 전"), T("45초 전"), T("30초 전"), T("15초 전"), T("지금")], id: \.self) { t in
                    Text(t)
                    if t != T("지금") { Spacer() }
                }
            }
            .font(.system(size: 10)).foregroundStyle(.secondary)
            .padding(.leading, axisWidth + 6)
        }
        .frame(width: 520)
    }
    private func stat(_ name: String, _ value: Float) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(kind.text(value)).font(.system(size: 20, weight: .semibold))
                Text(kind.unit).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Volume row right under the pill (above any open panel). Its speaker button does the same as the one in the pill.
struct SoundRow: View {
    @ObservedObject var m: ChromeModel
    var body: some View {
        let muted = m.state.muted, red = ChromeModel.mutedRed
        HStack(spacing: 10) {
            Button { m.setMuted(!muted) } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(muted ? red : Color.ink)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(muted ? red.opacity(0.26) : Color.ink.opacity(0.13)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(muted ? T("소리 켜기") : T("음소거"))
            VolumeSlider(m: m).frame(minWidth: 150, idealWidth: 170, maxWidth: .infinity)
            VolumeText(m: m)
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.25), value: muted)
    }
}

struct VolumeSlider: View {
    @ObservedObject var m: ChromeModel
    var body: some View {
        let muted = m.state.muted
        Slider(value: Binding(get: { Double(m.volume) }, set: { m.setVolume(Float($0), final: false) }), in: 0...1) { editing in
            m.volumeDragging = editing
            if !editing { m.setVolume(m.volume, final: true) }
        }
        .tint(muted ? ChromeModel.mutedRed : Color.ink)
        .disabled(muted)
    }
}

struct VolumeText: View {
    @ObservedObject var m: ChromeModel
    var body: some View {
        let muted = m.state.muted
        Text(muted ? T("음소거") : "\(Int((m.volume * 100).rounded()))%")
            .font(.system(size: 12.5, weight: .medium)).monospacedDigit()
            .foregroundStyle(muted ? ChromeModel.mutedRed : Color.ink)
            .frame(width: 44, alignment: .trailing)
    }
}

/// Status in pieces: what the stream is doing, then the two graphs side by side (a click opens one large)
struct StatsBlocks: View {
    @ObservedObject var m: ChromeModel
    @ObservedObject var history: StatsHistory
    var ns: Namespace.ID
    var body: some View {
        let l = m.live, s = m.state, width = m.pillWidth
        VStack(spacing: ControlStack.gap) {
            GlassBlock(width: width, padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 7) {
                        Circle().fill(!l.phoneLinked ? Color.red : l.streaming ? .green : .yellow).frame(width: 8, height: 8)
                        Text(m.phoneText).font(.system(size: 13))
                        Spacer()
                        if s.haveConfig {
                            Text(s.model <= 2 ? T("%@ %@인치", "\(ChromeModel.modelName(s.model))", "\(s.sizeInch)") : ChromeModel.modelName(3))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                    if l.streaming {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(l.width)×\(l.height)" + (l.hdr ? " · HDR" : ""))
                            Spacer()
                            Text("\(l.fps) fps   " + String(format: "%.1f Mbps", l.mbps))
                        }
                        .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                        Text(l.hasPhone
                             ? T("핑 %@ ms (±%@)   호스트 ", "\(l.pingMs)", "\(l.pingVarMs)") + String(format: "%.1f ms", l.hostMs) + T("   손실 ") + String(format: "%.1f%%", l.lossPct)
                             : T("핑 –   호스트 –   손실 –"))
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        Text(T("영상이 들어오지 않습니다")).font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                }
            }
            .glassEffectID("stats", in: ns)
            HStack(spacing: ControlStack.gap) {
                ForEach([GraphKind.fps, .mbps], id: \.self) { kind in
                    GraphTile(kind: kind, values: history.values(kind, last: 120), block: true) { m.go(.graph(kind)) }
                        .frame(width: (width - ControlStack.gap) / 2)
                        .pieceGlass(.rect(cornerRadius: 22), interactive: true)
                        .glassEffectID(kind == .fps ? "graph-fps" : "graph-mbps", in: ns)
                }
            }
        }
    }
}

/// Stream settings in pieces: the status display, the picture (resolution, split, frame rate),
/// the bitrate, and the button that applies them
struct StreamBlocks: View {
    @ObservedObject var m: ChromeModel
    @Environment(\.flatPieces) private var flat
    @ObservedObject private var mouse = MouseAuto.shared
    @ObservedObject private var clip = ClipboardShare.shared
    var ns: Namespace.ID
    var body: some View {
        let s = m.state, p = m.pick, width = m.pillWidth
        let canEdit = m.canEdit
        let splitOk = canEdit && s.splitAllowed
        let half = (width - ControlStack.gap) / 2
        let newer = m.live.phoneV2 || !m.live.phoneLinked   // (a phone app too old for these two: they are greyed)
        VStack(spacing: ControlStack.gap) {
            // the switches, two to a row, as in macOS's Control Centre: the round button turns one on and off,
            // the rest of a tile opens its settings (if it has any)
            HStack(spacing: ControlStack.gap) {
                ControlTile(width: half, symbol: "gauge.with.dots.needle.50percent", title: T("스트리밍 상태 표시"), on: s.hudOn,
                            detail: { m.go(.hud) }) { m.setHud(!s.hudOn) }
                    .glassEffectID("stream-hud", in: ns)
                ControlTile(width: half, symbol: "aspectratio", title: T("창 비율 고정"), on: m.lockShape) { m.lockShape.toggle() }
                    .help(T("켜면 창이 화면 비율에 딱 맞고, 끄면 창 크기를 마음대로 바꿀 수 있습니다"))
                    .glassEffectID("stream-shape", in: ns)
            }
            HStack(spacing: ControlStack.gap) {
                ControlTile(width: half, symbol: "cursorarrow.motionlines", title: T("마우스 자동 전환"), on: mouse.on && newer,
                            detail: { m.go(.mouse) }) { mouse.on.toggle() }
                    .disabled(!newer)
                    .help(T("포인터가 화면 위로 들어오면 PC를 조작하고, 가장자리 밖으로 나가면 Mac으로 돌아옵니다"))
                    .glassEffectID("stream-mouse", in: ns)
                ControlTile(width: half, symbol: "doc.on.clipboard", title: T("클립보드 공유"), on: clip.on && newer,
                            detail: { m.go(.clipboard) }) { clip.on.toggle() }
                    .disabled(!newer)
                    .help(T("Mac에서 복사한 글을 PC에 붙여 넣고, PC에서 복사한 글을 Mac에 붙여 넣을 수 있습니다 (글만)"))
                    .glassEffectID("stream-clip", in: ns)
            }
            GlassBlock(width: width, padding: 16) {
                VStack(alignment: .leading, spacing: 13) {
                    row(T("해상도")) {
                        if !s.haveConfig {
                            Text(T("스마트폰 설정을 기다리는 중")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        } else if p.split != 0 {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(T("화면 분할이 활성화되어 있습니다.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                if s.split != 0 {
                                    SoftButton { m.refitSplit() } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 10, weight: .bold))
                                            Text(T("지금 화면에 다시 맞추기")).font(.system(size: 12, weight: .medium))
                                        }
                                        .padding(.horizontal, 11).frame(height: 24)
                                    }
                                    .disabled(!canEdit || m.splitFits)
                                    .help(m.splitFits ? T("이미 지금 화면에 맞습니다.") : T("창이 있는 화면에 맞는 해상도로 스트림을 다시 시작합니다."))
                                }
                            }
                        } else {
                            Picker("", selection: Binding(get: { "\(p.w)x\(p.h)" }, set: { id in
                                if let o = m.resOptions.first(where: { $0.id == id }) { m.pickResolution(o.w, o.h) }
                            })) {
                                ForEach(m.resOptions) { Text($0.label).tag($0.id) }
                            }
                            .labelsHidden().disabled(!canEdit)
                        }
                        Spacer(minLength: 0)
                    }
                    row(T("화면 분할")) {
                        Toggle("", isOn: Binding(get: { p.split != 0 }, set: { m.pickSplit($0 ? p.splitChoice : 0) }))
                            .toggleStyle(.switch).labelsHidden().disabled(!splitOk)
                        Segments(choices: [(1, T("원본")), (2, "50%")],
                                 selection: Binding(get: { p.splitChoice }, set: { m.pickSplit($0) }), equal: true)
                            .frame(width: 120).disabled(!splitOk || p.split == 0)
                        Spacer(minLength: 0)
                    }
                    if s.haveConfig && s.model == 3 { warn(T("화면 분할은 Mac 모델을 골라야 쓸 수 있습니다")).padding(.leading, StreamBlocks.label + 10) }
                    row(T("프레임")) {
                        Segments(choices: [30, 60, 90, 120].map { ($0, "\($0)") },
                                 selection: Binding(get: { p.fps }, set: { m.pickFps($0) }), equal: true)
                            .frame(maxWidth: 220).disabled(!canEdit)
                        Spacer(minLength: 0)
                    }
                    if let w = m.fpsWarning { warn(w).padding(.leading, StreamBlocks.label + 10) }
                }
            }
            .glassEffectID("stream-picture", in: ns)
            GlassBlock(width: width, padding: 16) {
                BitrateControl(m: m)
            }
            .glassEffectID("stream-bitrate", in: ns)
            Button { m.applyPick() } label: {
                Text(m.applyTitle).font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 30)
            }
            .applyButton(flat)
            .buttonBorderShape(.capsule)
            .disabled(!(canEdit && m.dirty))
            .frame(width: width)
            // the settings leave the pill for the menu bar (and a window of their own)
            Button { m.setPillSettings(false) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "menubar.arrow.up.rectangle").font(.system(size: 11, weight: .medium))
                    Text(T("설정을 메뉴 막대로 옮기기")).font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(Color.ink.opacity(0.82))
                .padding(.horizontal, 14).frame(height: 26).contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .pieceGlass(Capsule(), interactive: true)
            .glassEffectID("stream-leave", in: ns)
            .frame(width: width)
            .help(T("다이나믹 아일랜드에는 상태, 소리, 전체 화면, 전원만 남습니다. 설정은 메뉴 막대의 설정 메뉴에서 엽니다."))
        }
        .font(.system(size: 13))
    }
    /// The names on the left: as wide as the widest in the language in use (German ones are long), up to a
    /// third of the piece; a longer one goes on two lines
    static var label: CGFloat {
        let widest = [T("해상도"), T("화면 분할"), T("프레임")].map { TextMeasure.width($0, 13, .regular) }.max() ?? 0
        return min(max(70, widest.rounded(.up) + 4), 112)
    }
    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10) {
            Text(title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .frame(width: StreamBlocks.label, alignment: .leading)
            content()
        }
        .frame(minHeight: 24)
    }
    private func warn(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
}

/// One switch of the control centre, as a tile like macOS's Control Centre has: a round button with its
/// picture (filled when it is on) that turns it on and off, and its name with "켬 / 끔" under it. A tile with
/// settings of its own opens them when the name is clicked (a small arrow says so).
struct ControlTile: View {
    var width: CGFloat
    var symbol: String
    var title: String
    var on: Bool
    var detail: (() -> Void)? = nil
    var toggle: () -> Void
    @State private var hover = false
    @State private var hoverText = false
    /// Held down / just switched: what is on the tile swells a very little, as macOS's own controls do.
    /// (Only what is on it: glass that grows reaches the tile beside it, and the two start to run together.)
    @State private var pressed = false
    @State private var bounce: CGFloat = 1
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        HStack(spacing: 9) {
            Button(action: toggle) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(on ? Color.white : Color.ink)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(on ? Color.accentColor : Color.ink.opacity(hover ? 0.24 : 0.14)))
                    .scaleEffect((pressed ? 1.05 : 1) * bounce)
                    .contentShape(Circle())
            }
            .buttonStyle(TilePress(pressed: $pressed))
            .onHover { hover = $0 }
            .accessibilityLabel(title).accessibilityValue(on ? T("켬") : T("끔"))
            Button(action: detail ?? toggle) {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(on ? T("켬") : T("끔")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 0)
                    if detail != nil {
                        Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.ink.opacity(hoverText ? 0.9 : 0.45))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoverText = $0 }
        }
        .padding(.leading, 10).padding(.trailing, 11).padding(.vertical, 9)
        .frame(width: width, alignment: .leading)
        .opacity(enabled ? 1 : 0.45)
        .pieceGlass(.rect(cornerRadius: 28))
        .animation(.spring(response: 0.26, dampingFraction: 0.8), value: pressed)
        .onChange(of: on) { _, _ in
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            withAnimation(.easeOut(duration: 0.08)) { bounce = 1.04 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.62)) { bounce = 1 }
            }
        }
        .animation(.easeOut(duration: 0.18), value: on)
        .animation(.easeOut(duration: 0.12), value: hover)
        .animation(.easeOut(duration: 0.12), value: hoverText)
    }
}

/// A row of choices drawn here, in place of macOS's segmented control. That control (NSSegmentedControl inside
/// SwiftUI) can fail to settle on its own height when the window is on another screen (an external 4K one at
/// 1920×1080 points): its height came out as 24.468969, "not between" 24.468969 and 24.468969, it asked for
/// another layout pass, again and again, until AppKit gave up on the window and the app crashed. Everything
/// here has whole-number sizes and is plain SwiftUI, so there is nothing to ask for a new pass.
struct Segments<V: Hashable>: View {
    let choices: [(value: V, title: String)]
    @Binding var selection: V
    /// Every choice as wide as the widest (and the row as wide as it is given); otherwise each fits its title
    var equal = false
    @Environment(\.isEnabled) private var enabled
    @Namespace private var ns
    @State private var hover: V?
    static var height: CGFloat { 24 }
    var body: some View {
        // (in a narrow window or a long language: closer together and a little smaller, never cut off)
        ViewThatFits(in: .horizontal) {
            choicesRow(13, 12)
            choicesRow(12, 7)
            choicesRow(11, 4)
            choicesRow(10, 2)
        }
    }
    private func choicesRow(_ size: CGFloat, _ pad: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(choices.enumerated()), id: \.offset) { _, c in
                let on = c.value == selection
                Button { if !on { withAnimation(.snappy(duration: 0.22)) { selection = c.value } } } label: {
                    Text(c.title)
                        .font(.system(size: size, weight: on ? .medium : .regular))
                        .lineLimit(1).fixedSize()
                        .foregroundStyle(on ? Color.white : Color.ink.opacity(enabled ? 0.9 : 0.5))
                        .padding(.horizontal, pad)
                        .frame(maxWidth: equal ? .infinity : nil)
                        .frame(height: Self.height - 4)
                        .background {
                            if on {
                                Capsule().fill(Color.accentColor.opacity(enabled ? 1 : 0.45))
                                    .matchedGeometryEffect(id: "on", in: ns)
                            } else if hover == c.value && enabled {
                                Capsule().fill(Color.ink.opacity(0.08))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 ? c.value : (hover == c.value ? nil : hover) }
                .accessibilityLabel(c.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .frame(height: Self.height)
        .background(Capsule().fill(Color.ink.opacity(0.10)))
    }
}

/// Tells the tile that its round button is held down (the whole tile swells, not the button alone)
struct TilePress: ButtonStyle {
    @Binding var pressed: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { _, now in pressed = now }
    }
}

/// "마우스 자동 전환" and its settings: where on the picture's edge the pointer may go in and out, and
/// whether going out takes a push
struct MousePage: View {
    @ObservedObject var m: ChromeModel
    @ObservedObject private var mouse = MouseAuto.shared
    var body: some View {
        let newer = m.live.phoneV2 || !m.live.phoneLinked
        let on = mouse.on && newer
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                BackButton { m.go(.root) }
                Text(T("마우스 자동 전환")).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(get: { on }, set: { v in withAnimation(ChromeModel.spring) { mouse.on = v } }))
                    .toggleStyle(.switch).labelsHidden().disabled(!newer)
                    .accessibilityLabel(T("마우스 자동 전환"))
            }
            .padding(.leading, 8).padding(.trailing, 14)
            .frame(height: 44)
            if on || !newer {
                FitScroll(room: m.room(under: 44), about: 300) {
                VStack(alignment: .leading, spacing: 12) {
                    if !newer {
                        Text(T("휴대폰의 Soras 앱을 최신 버전으로 업데이트하면 쓸 수 있습니다."))
                            .font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    if on {
                        // (with the advanced settings in use these two are theirs: not shown here at all)
                        if !mouse.advanced {
                            Text(T("드나드는 곳")).font(.system(size: 12, weight: .semibold))
                            EdgeMap(zones: $mouse.zones)
                            row(T("밀어서 나가기"), $mouse.push)
                        }
                        // the advanced settings: the row leads to them, the switch beside it turns them on
                        HStack(spacing: 10) {
                            Button { m.go(.mouseAdvanced) } label: {
                                HStack(spacing: 5) {
                                    Text(T("고급 설정")).font(.system(size: 12.5, weight: .medium))
                                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                                    Spacer(minLength: 0)
                                }
                                .frame(height: 24)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Toggle("", isOn: Binding(get: { mouse.advanced }, set: { v in withAnimation(ChromeModel.spring) { mouse.advanced = v } }))
                                .toggleStyle(.switch).labelsHidden().accessibilityLabel(T("고급 설정 사용"))
                        }
                        row(T("전체 화면에서도 활성화"), m.macosFullScreen ? .constant(false) : $mouse.fullScreen)
                            .disabled(m.macosFullScreen).opacity(m.macosFullScreen ? 0.45 : 1)
                        if m.macosFullScreen {
                            HStack(spacing: 8) {
                                Text(T("테두리 없는 창 모드에서만 가능합니다."))
                                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                SoftButton {
                                    m.phone.selected = "category_moon_settings"
                                    m.reveal(.settings)
                                } label: {
                                    Text(T("전체 화면 방식 바꾸기")).font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 10).frame(height: 24)
                                }
                            }
                        }
                        // full screen / split screen: the edges inside one display are hard to tell from the
                        // picture's, so only the ones that lead to another display should be on (the page may grow)
                        if mouse.fullScreen && !m.macosFullScreen { EdgeNote(text: T("전체 화면에서는 서브 모니터 등 다른 화면과 이어진 가장자리에서만 활성화해 주세요.")) }
                        if m.state.split != 0 { EdgeNote(text: T("화면 분할 중에는 서브 모니터 등 다른 화면과 이어진 가장자리에서만 활성화해 주세요.")) }
                        Text(T("게임 중엔 끄는 걸 추천합니다."))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 16)
                }
            }
        }
        .frame(width: max(m.pillWidth, 340))
        .fixedSize()
    }
    private func row(_ title: String, _ on: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 12.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Toggle("", isOn: on).toggleStyle(.switch).labelsHidden().accessibilityLabel(title)
        }
    }
}

/// A note about where the pointer goes in and out (full screen, split screen): an info sign and the text, on as
/// many lines as it takes
struct EdgeNote: View {
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle").font(.system(size: 11))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.5)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "클립보드 공유": the switch, and how long a text may be to be passed on ("클립보드 용량")
struct ClipboardPage: View {
    @ObservedObject var m: ChromeModel
    @ObservedObject private var clip = ClipboardShare.shared
    var body: some View {
        let newer = m.live.phoneV2 || !m.live.phoneLinked
        let on = clip.on && newer
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                BackButton { m.go(.root) }
                Text(T("클립보드 공유")).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(get: { on }, set: { v in withAnimation(ChromeModel.spring) { clip.on = v } }))
                    .toggleStyle(.switch).labelsHidden().disabled(!newer)
                    .accessibilityLabel(T("클립보드 공유"))
            }
            .padding(.leading, 8).padding(.trailing, 14)
            .frame(height: 44)
            VStack(alignment: .leading, spacing: 10) {
                Text(T("Mac에서 복사한 글을 PC에 붙여 넣고, PC에서 복사한 글을 Mac에 붙여 넣을 수 있습니다 (글만)"))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if on {
                    ClipboardLimit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 16)
        }
        .frame(width: max(m.pillWidth, 340))
        .fixedSize()
        .font(.system(size: 12.5))
    }
}

/// "클립보드 용량": the choices, and what the limit is for
struct ClipboardLimit: View {
    @ObservedObject private var clip = ClipboardShare.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(T("클립보드 용량")).font(.system(size: 12.5, weight: .medium))
            Segments(choices: ClipboardShare.limitChoices.map { ($0, ClipboardShare.limitName($0)) },
                     selection: Binding(get: { clip.limitKB }, set: { clip.limitKB = $0 }), equal: true)
                .frame(maxWidth: .infinity)
            Text(T("이보다 긴 글은 넘기지 않습니다. 긴 글은 휴대폰 데이터를 쓰고, 넘기는 동안 입력이 잠깐 밀릴 수 있습니다."))
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The pointer's advanced settings: going in and going out each with their own places, a push for going in
/// too and how much of one, Command held, going in from another app. Each option has its own places
/// ("위치별 지정"). Wide, and plain dark once it is up: it is a lot to read.
struct MouseAdvancedPage: View {
    @ObservedObject var m: ChromeModel
    @ObservedObject private var mouse = MouseAuto.shared
    @State private var opened: Set<String> = []
    @State private var contentHeight: CGFloat = 300
    /// Set: not a page of the pill but a part of the settings window, this wide (no title row, no scrolling
    /// of its own)
    var plain: CGFloat? = nil
    var body: some View {
        if let plain {
            VStack(alignment: .trailing, spacing: 10) {
                content(columns: plain >= 940 ? 3 : plain >= 600 ? 2 : 1)
                Button(T("기본값으로")) { withAnimation(ChromeModel.spring) { mouse.resetAdvanced() } }
                    .disabled(mouse.advancedIsDefault)
            }
            .frame(width: plain)
            .font(.system(size: 12.5))
        } else {
            paged
        }
    }
    private var paged: some View {
        // as wide as the window lets it be: side by side there is room for everything at once, and a
        // "위치별 지정" that is opened makes the page grow downwards (then scroll, in a low window)
        let width = min(m.pageRoom, 1080)
        let columns = width >= 940 ? 3 : width >= 600 ? 2 : 1
        let room = m.room(under: 44)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                BackButton { m.go(.mouse) }
                Text(T("마우스 자동 전환 · 고급 설정")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                SoftButton { withAnimation(ChromeModel.spring) { mouse.resetAdvanced() } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .bold))
                        Text(T("기본값으로"))
                    }
                    .font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 24)
                }
                .disabled(mouse.advancedIsDefault)
            }
            .padding(.leading, 8).padding(.trailing, 14)
            .frame(height: 44)
            ScrollViewReader { scroll in
                ScrollView(.vertical) {
                    content(columns: columns)
                        .padding(.horizontal, 14).padding(.bottom, 14)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                            withAnimation(ChromeModel.spring) { contentHeight = h }
                        }
                }
                .scrollIndicators(contentHeight > room + 1 ? .automatic : .never)
                .frame(height: min(contentHeight, room))
                // a "위치별 지정" just opened is brought into view whole (it may open below what is seen)
                .onChange(of: opened) { old, now in
                    guard let key = now.subtracting(old).first else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3 * SLOW) {
                        withAnimation(.easeInOut(duration: 0.25)) { scroll.scrollTo("places-" + key, anchor: .bottom) }
                    }
                }
            }
        }
        .frame(width: width)
        .font(.system(size: 12.5))
    }

    @ViewBuilder private func content(columns: Int) -> some View {
        VStack(spacing: 10) {
            card {
                switchRow(T("고급 설정 사용"), nil,
                          Binding(get: { mouse.advanced }, set: { v in withAnimation(ChromeModel.spring) { mouse.advanced = v } }))
            }
            Group {
                if columns == 3 {
                    HStack(alignment: .top, spacing: 10) {
                        enterCard
                        exitCard
                        VStack(spacing: 10) { backgroundCard; commandCard }
                    }
                } else if columns == 2 {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 10) { enterCard; backgroundCard }
                        VStack(spacing: 10) { exitCard; commandCard }
                    }
                } else {
                    enterCard; exitCard; backgroundCard; commandCard
                }
            }
            .disabled(!mouse.advanced).opacity(mouse.advanced ? 1 : 0.42)
        }
    }

    private var enterCard: some View {
        card {
            Text(T("들어가기")).font(.system(size: 13, weight: .semibold))
            Text(T("포인터가 들어갈 수 있는 곳")).font(.system(size: 11.5)).foregroundStyle(.secondary)
            EdgeMap(zones: $mouse.enterZones)
            line
            switchRow(T("밀어서 들어가기"), nil,
                      Binding(get: { mouse.pushEnter }, set: { v in withAnimation(ChromeModel.spring) { mouse.pushEnter = v } }))
            if mouse.pushEnter {
                amount(T("미는 정도"), $mouse.enterNeed, 20...300, MouseAuto.enterNeedDefault)
                places("pushEnter", T("밀어야 들어가는 곳"), $mouse.pushEnterZones, within: mouse.enterZones)
            }
        }
    }
    private var exitCard: some View {
        card {
            Text(T("나가기")).font(.system(size: 13, weight: .semibold))
            Text(T("포인터가 나갈 수 있는 곳")).font(.system(size: 11.5)).foregroundStyle(.secondary)
            EdgeMap(zones: $mouse.exitZones)
            line
            switchRow(T("밀어서 나가기"), nil,
                      Binding(get: { mouse.push }, set: { v in withAnimation(ChromeModel.spring) { mouse.push = v } }))
            if mouse.push {
                amount(T("미는 정도"), $mouse.exitNeed, 40...500, MouseAuto.exitNeedDefault)
                places("pushExit", T("밀어야 나가는 곳"), $mouse.pushExitZones, within: mouse.exitZones)
            }
        }
    }
    private var commandCard: some View {
        card {
            switchRow(T("⌘를 누른 채로만 드나들기"), nil,
                      Binding(get: { mouse.command }, set: { v in withAnimation(ChromeModel.spring) { mouse.command = v } }))
            if mouse.command { places("command", T("⌘가 필요한 곳"), $mouse.commandZones, within: mouse.enterZones.union(mouse.exitZones)) }
        }
    }
    private var backgroundCard: some View {
        card {
            switchRow(T("다른 앱 사용 중에도 활성화"), T("창을 전환하지 않고도 마우스를 자동 전환합니다."),
                      Binding(get: { mouse.background }, set: { v in withAnimation(ChromeModel.spring) { mouse.background = v } }))
            if mouse.background {
                places("background", nil, $mouse.backgroundZones, within: mouse.enterZones)
                // two windows side by side (each half the screen) overlap by a few points: that much is let pass
                HStack(spacing: 10) {
                    Text(T("데드라인 허용 폭")).fixedSize()
                    Slider(value: Binding(get: { mouse.overlapAllow }, set: { mouse.overlapAllow = ($0 / 2).rounded() * 2 }), in: 0...60)
                        .accessibilityLabel(T("데드라인 허용 폭"))
                    Text("\(Int(mouse.overlapAllow)) pt").monospacedDigit().font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                    SoftButton { withAnimation(.easeInOut(duration: 0.2)) { mouse.overlapAllow = MouseAuto.overlapAllowDefault } } label: {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 24)
                    }
                    .disabled(mouse.overlapAllow == MouseAuto.overlapAllowDefault)
                    .help(T("기본값으로")).accessibilityLabel(T("%@ 기본값으로", T("데드라인 허용 폭")))
                }
                Text(T("창이 겹쳐 있어도 들어갈 수 있습니다."))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var line: some View { Rectangle().fill(Color.ink.opacity(0.1)).frame(height: 1) }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.ink.opacity(0.07)))
    }
    private func switchRow(_ title: String, _ text: String?, _ on: Binding<Bool>) -> some View {
        HStack(alignment: text == nil ? .center : .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let text {
                    Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Toggle("", isOn: on).toggleStyle(.switch).labelsHidden().accessibilityLabel(title)
        }
    }
    /// How much of a push: a slider, its number, and the way back to the usual amount
    private func amount(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ usual: Double) -> some View {
        HStack(spacing: 10) {
            Text(title)
            Text(T("약하게")).font(.system(size: 11)).foregroundStyle(.secondary)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / 10).rounded() * 10 }), in: range)
                .accessibilityLabel(title)
            Text(T("세게")).font(.system(size: 11)).foregroundStyle(.secondary)
            SoftButton { withAnimation(.easeInOut(duration: 0.2)) { value.wrappedValue = usual } } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 24)
            }
            .disabled(value.wrappedValue == usual)
            .help(T("기본값으로")).accessibilityLabel(T("%@ 기본값으로", "\(title)"))
        }
    }
    /// "위치별 지정": folded away until asked for; opened, the places this one option holds at
    /// within: the places "들어가기" / "나가기" leave open. The others cannot be picked here (there is nothing
    /// to pick: the pointer does not pass there at all), and come back as they were once they are open again.
    private func places(_ key: String, _ title: String?, _ zones: Binding<Set<MouseZone>>, within: Set<MouseZone>) -> some View {
        let open = opened.contains(key)
        let count = zones.wrappedValue.intersection(within).count
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(ChromeModel.spring) { if open { opened.remove(key) } else { opened.insert(key) } }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                    Text(T("위치별 지정")).font(.system(size: 12, weight: .medium))
                    if count < MouseZone.allCases.count {
                        Text(T("%@곳", "\(count)")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                if let title {
                    Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                EdgeMap(zones: zones, within: within)
            }
        }
        .id("places-" + key)
    }
}

/// A small picture of the stream's window with a button on each place the pointer may go in and out by
struct EdgeMap: View {
    @Binding var zones: Set<MouseZone>
    /// The places that can be picked at all (the others are shown off and dim, and do not take a click)
    var within: Set<MouseZone> = Set(MouseZone.allCases)
    var body: some View {
        let w: CGFloat = 232, h: CGFloat = 112
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.07))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.ink.opacity(0.22), lineWidth: 1))
                .frame(width: w, height: h)
            // (the pill: nothing goes in or out there)
            Capsule().fill(Color.ink.opacity(0.22)).frame(width: 46, height: 7).offset(y: -h / 2 + 9)
            chip(.topLeft).offset(x: -w / 2 + 42, y: -h / 2)
            chip(.topRight).offset(x: w / 2 - 42, y: -h / 2)
            chip(.left).offset(x: -w / 2, y: 6)
            chip(.right).offset(x: w / 2, y: 6)
            chip(.bottom).offset(y: h / 2)
        }
        .frame(maxWidth: .infinity)
        .frame(height: h + 30)
    }
    private func chip(_ z: MouseZone) -> some View {
        let open = within.contains(z)
        let on = zones.contains(z) && open
        return Button { withAnimation(.easeOut(duration: 0.15)) { if on { zones.remove(z) } else { zones.insert(z) } } } label: {
            Text(z.name).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? Color.white : Color.ink.opacity(0.75))
                .padding(.horizontal, 9).frame(height: 22)
                .background(Capsule().fill(on ? Color.accentColor : Color.selucidGrey))
                .overlay(Capsule().strokeBorder(Color.ink.opacity(on ? 0 : 0.25), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!open).opacity(open ? 1 : 0.4)
        .animation(.easeOut(duration: 0.15), value: open)
        .accessibilityLabel(z.name).accessibilityValue(on ? T("켬") : T("끔"))
    }
}

/// Bitrate: the number can be typed, the slider dragged, and a button puts the recommended value back
struct BitrateControl: View {
    @ObservedObject var m: ChromeModel
    @State private var typed = ""
    @FocusState private var typing: Bool
    static let range = 5...300
    var body: some View {
        let p = m.pick, canEdit = m.canEdit
        let recommended = m.recommendedKbps / 1000
        let isRecommended = m.state.haveConfig && p.kbps == m.recommendedKbps
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(T("비트레이트"))
                if isRecommended {
                    Text(T("권장")).font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 6).frame(height: 17)
                        .background(Capsule().fill(Color.ink.opacity(0.14)))
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
                TextField("", text: $typed)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .focused($typing)
                    .frame(width: 40)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.paper.opacity(typing ? 0.35 : 0.22)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.ink.opacity(typing ? 0.35 : 0.1)))
                    .onSubmit { commit() }
                    .disabled(!canEdit)
                    .accessibilityLabel(T("비트레이트 (Mbps)"))
                Text("Mbps").foregroundStyle(.secondary)
                SoftButton { withAnimation(.easeInOut(duration: 0.2)) { m.pickKbps(m.recommendedKbps) } } label: {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 11, weight: .bold)).frame(width: 28, height: 26)
                }
                .disabled(!canEdit || isRecommended || !m.state.haveConfig)
                .help(T("권장값으로 (%@ Mbps)", "\(recommended)")).accessibilityLabel(T("권장값으로"))
            }
            Slider(value: Binding(get: { Double(p.kbps) / 1000 }, set: { m.pickKbps(Int($0.rounded()) * 1000) }),
                   in: Double(BitrateControl.range.lowerBound)...Double(BitrateControl.range.upperBound))
                .disabled(!canEdit)
        }
        .onAppear { typed = "\(p.kbps / 1000)" }
        // the slider and the reset button change it while the field may still have the keyboard
        .onChange(of: p.kbps) { _, v in typed = "\(v / 1000)" }
        .onChange(of: typing) { _, now in if !now { commit() } }
        .animation(.easeInOut(duration: 0.2), value: isRecommended)
    }
    private func commit() {
        guard let v = Int(typed.filter(\.isNumber)) else { typed = "\(m.pick.kbps / 1000)"; return }
        let clamped = min(max(v, BitrateControl.range.lowerBound), BitrateControl.range.upperBound)
        m.pickKbps(clamped * 1000)
        typed = "\(clamped)"
    }
}

/// How the stream status display looks: how much it says, where it sits, its glass and its text size
struct HudSettings: View {
    @ObservedObject var m: ChromeModel
    /// The names on the left are as wide as the widest of them, in the language in use (German ones are long)
    static var labelWidth: CGFloat {
        let names = [T("표시 수준"), T("위치"), "Liquid Glass", T("블러"), T("투명도"), T("배경"), T("불투명도"), T("글자"), T("글자 크기")]
        return max(84, (names.map { TextMeasure.width($0, 13, .regular) }.max() ?? 0).rounded(.up) + 6)
    }
    /// Wide enough for the two rows of choices whole, in the language in use (never narrower than in Korean)
    static var width: CGFloat {
        func picker(_ names: [String]) -> CGFloat {
            names.map { TextMeasure.width($0, 13, .regular) + 24 }.reduce(0, +) + 8
        }
        let choices = max(picker(HudConfig.levelNames), picker(HudConfig.positionNames))
        return max(520, (labelWidth + 10 + choices).rounded(.up))
    }
    private var labelWidth: CGFloat { Self.labelWidth }
    /// As wide as this (the window may be narrower than `HudSettings.width`: the names then go above their rows)
    var width: CGFloat = HudSettings.width
    var body: some View {
        let c = m.hud, d = HudConfig()
        VStack(alignment: .leading, spacing: 13) {
            row(T("표시 수준")) {
                Segments(choices: (0..<5).map { ($0, HudConfig.levelNames[$0]) },
                         selection: Binding(get: { c.level }, set: { m.setHudLevel($0) }))
            }
            if c.level == 4 {
                let narrow = width < labelWidth + 10 + 360
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: narrow ? 2 : 3), alignment: .leading, spacing: 8) {
                    ForEach(HudItem.allCases) { item in
                        Toggle(item.title, isOn: Binding(get: { c.custom.contains(item) }, set: { on in
                            if on { m.hud.custom.insert(item) } else { m.hud.custom.remove(item) }
                        }))
                        .toggleStyle(.checkbox)
                    }
                }
                .font(.system(size: 12.5))
                .padding(.leading, narrow ? 0 : labelWidth + 10)
                .transition(.opacity)
            }
            row(T("위치")) {
                Segments(choices: (0..<5).map { ($0, HudConfig.positionNames[$0]) },
                         selection: Binding(get: { c.position }, set: { m.hud.position = $0 }))
            }
            Divider()
            row("Liquid Glass") {
                Toggle("", isOn: Binding(get: { c.glass }, set: { on in withAnimation(ChromeModel.spring) { m.hud.glass = on } }))
                    .toggleStyle(.switch).labelsHidden()
                Spacer(minLength: 0)
            }
            if c.glass {
                Group {
                    slider(T("블러"), value: c.blur, in: 0...1, text: "\(Int((c.blur * 100).rounded()))%", isDefault: c.blur == d.blur,
                           set: { m.hud.blur = ($0 * 100).rounded() / 100 }, reset: { m.hud.blur = d.blur })
                    slider(T("투명도"), value: c.clear, in: 0...1, text: "\(Int((c.clear * 100).rounded()))%", isDefault: c.clear == d.clear,
                           set: { m.hud.clear = ($0 * 100).rounded() / 100 }, reset: { m.hud.clear = d.clear })
                }
                .transition(.opacity)
            } else {
                Group {
                    row(T("배경")) { swatches(Array(HudConfig.colors.indices), selected: c.back) { m.hud.back = $0 } }
                    slider(T("불투명도"), value: c.backAlpha, in: 0...1, text: "\(Int((c.backAlpha * 100).rounded()))%", isDefault: c.backAlpha == d.backAlpha,
                           set: { m.hud.backAlpha = ($0 * 100).rounded() / 100 }, reset: { m.hud.backAlpha = d.backAlpha })
                    row(T("글자")) { swatches(HudConfig.textColors, selected: HudConfig.textColors[c.text]) { i in
                        m.hud.text = HudConfig.textColors.firstIndex(of: i) ?? 0
                    } }
                }
                .transition(.opacity)
            }
            slider(T("글자 크기"), value: c.fontSize, in: HudConfig.fontRange, text: "\(Int(c.fontSize)) pt", isDefault: c.fontSize == d.fontSize,
                   set: { m.hud.fontSize = $0.rounded() }, reset: { m.hud.fontSize = d.fontSize })
        }
        .font(.system(size: 13))
        .frame(width: width)
    }
    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        // (beside its name if that fits; otherwise under it)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Text(title).frame(width: labelWidth, alignment: .leading)
                content()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                content()
            }
        }
        .frame(minHeight: 24)
    }
    /// A row of colour dots (like the accent colours in System Settings); the picked one has a ring
    private func swatches(_ indices: [Int], selected: Int, pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 9) {
            ForEach(indices, id: \.self) { i in
                Button { pick(i) } label: {
                    Circle().fill(HudConfig.colors[i])
                        .overlay(Circle().strokeBorder(Color.ink.opacity(0.25), lineWidth: 0.5))
                        .frame(width: 20, height: 20)
                        .padding(3)
                        .overlay(Circle().strokeBorder(Color.ink.opacity(i == selected ? 0.9 : 0), lineWidth: 2))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(HudConfig.colorNames[i]).accessibilityLabel(HudConfig.colorNames[i])
            }
            Spacer(minLength: 0)
        }
    }
    /// Slider, its value, and a button back to the default that only wakes up once the value differs from it
    private func slider(_ title: String, value: Double, in range: ClosedRange<Double>, text: String, isDefault: Bool,
                        set: @escaping (Double) -> Void, reset: @escaping () -> Void) -> some View {
        row(title) {
            Slider(value: Binding(get: { value }, set: set), in: range)
            Text(text).monospacedDigit().frame(width: 46, alignment: .trailing)
            SoftButton { withAnimation(.easeInOut(duration: 0.2)) { reset() } } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 24)
            }
            .disabled(isDefault)
            .help(T("기본값으로")).accessibilityLabel(T("%@ 기본값으로", "\(title)"))
        }
    }
}

// MARK: - AppKit side

/// Hosts the SwiftUI chrome over the whole picture; clicks go through wherever there is no control.
final class ChromeHostingView: NSHostingView<ChromeRoot> {
    weak var model: ChromeModel?
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let model else { return nil }
        let p = convert(point, from: superview)
        let q = CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
        return model.interactiveRects.contains(where: { $0.contains(q) }) ? super.hitTest(point) : nil
    }
}

/// Decides from the pointer what to show, and when to hide it again.
final class ChromeController {
    let model: ChromeModel
    let host: ChromeHostingView
    /// Height of the strip along the top that acts as the title bar in a window
    static let barZone: CGFloat = 38
    private var pillHide: DispatchWorkItem?, barHide: DispatchWorkItem?
    private var captured = false
    private var sampler: Timer?

    init(model: ChromeModel, over view: NSView) {
        self.model = model
        host = ChromeHostingView(rootView: ChromeRoot(m: model))
        host.model = model
        host.sizingOptions = []          // never resize the window to fit the chrome
        host.safeAreaRegions = []        // start at the very top, under the (hidden) title bar
        host.frame = view.bounds
        host.autoresizingMask = [.width, .height]
        view.addSubview(host)
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let m = self?.model else { return }
            m.history.add(fps: m.live.streaming ? Float(m.live.fps) : 0, mbps: m.live.streaming ? Float(m.live.mbps) : 0)
        }
        RunLoop.main.add(t, forMode: .common)
        sampler = t
    }

    /// Nothing is open that should stay until it is closed by hand
    private var mayHide: Bool { !model.expanded }

    /// p: pointer in the picture view, origin top-left
    func pointer(at p: CGPoint, in size: CGSize) {
        guard !captured else { return }
        let inset = model.topInset
        var onPill = CGRect(x: size.width / 2 - 70, y: inset, width: 140, height: 22).contains(p)
        if model.pillShown {
            onPill = onPill || model.blockFrame.insetBy(dx: -16, dy: -12).contains(p)
        }
        let onBar = !onPill && p.y >= 0 && p.y <= (inset > 0 ? inset : ChromeController.barZone)

        if onPill { showPill() } else if mayHide { hidePillSoon() }
        if onBar { showBar() } else if onPill { setBar(false) } else { hideBarSoon() }

        // the pointer rests on the green button: the menu for placing the window comes up (as macOS's does)
        let onGreen = model.barShown && model.windowed && model.greenFrame.insetBy(dx: -2, dy: -2).contains(p)
        if onGreen != wasOnGreen {
            wasOnGreen = onGreen
            tileWait?.cancel(); tileWait = nil
            if onGreen {
                let work = DispatchWorkItem { [weak self] in self?.popTileMenu() }
                tileWait = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
            }
        }
    }
    private var wasOnGreen = false
    private var tileWait: DispatchWorkItem?
    private func popTileMenu() {
        tileWait = nil
        guard model.barShown, model.windowed, NSEvent.pressedMouseButtons == 0, let w = host.window, w.isKeyWindow else { return }
        let green = model.greenFrame
        let q = host.convert(w.mouseLocationOutsideOfEventStream, from: nil)
        let p = CGPoint(x: q.x, y: host.isFlipped ? q.y : host.bounds.height - q.y)
        guard green.insetBy(dx: -2, dy: -2).contains(p) else { wasOnGreen = false; return }
        let at = NSPoint(x: max(green.minX - 46, 8), y: host.isFlipped ? green.maxY + 9 : host.bounds.height - green.maxY - 9)
        TileMenu.pop(in: host, at: at, pick: model.windowTile)
        wasOnGreen = false
    }

    func pointerLeft() {
        if mayHide { hidePillSoon() }
        hideBarSoon()
    }

    /// While the mouse and keyboard belong to the PC, no controls are drawn over the picture.
    func setCaptured(_ c: Bool) {
        captured = c
        pillHide?.cancel(); pillHide = nil
        barHide?.cancel(); barHide = nil
        withAnimation(.easeOut(duration: 0.2)) { model.handleShown = !c }
        if c { model.answerEnd(false) }
        if c { model.collapse(hidePill: true); setBar(false) }
    }

    /// Click on the picture (same coordinates as pointer(at:)): is it ours, or does it start controlling the PC?
    func clickUse(at p: CGPoint) -> ClickUse {
        if model.interactiveRects.contains(where: { $0.contains(p) }) { return .app }
        if model.expanded { closePanel(); return .swallow }
        if model.windowed && p.y <= ChromeController.barZone { return .app }   // title bar: drags the window
        return .capture
    }

    /// The pill out, and kept out (while model.settingsMoving) / let go again: it hides as usual
    func holdPill() { showPill() }
    func letPillGo() { hidePillSoon() }

    func closePanel() {
        guard model.expanded else { return }
        model.collapse()
        hidePillSoon()
    }

    /// Window changed between window / full screen: start clean
    func reset() {
        pillHide?.cancel(); pillHide = nil
        barHide?.cancel(); barHide = nil
        model.collapse(hidePill: true)
        setBar(false)
    }

    /// The pill out for a moment (the start button of the computers' window has just turned into it)
    func flashPill(_ seconds: Double = 1.4) {
        showPill()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.hidePillSoon() }
    }

    private func showPill() {
        pillHide?.cancel(); pillHide = nil
        if !model.pillShown { withAnimation(ChromeModel.spring) { model.pillShown = true } }
    }
    private func hidePillSoon() {
        guard model.pillShown, pillHide == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pillHide = nil
            guard self.mayHide else { return }
            self.model.collapse(hidePill: true)
        }
        pillHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    private func showBar() {
        barHide?.cancel(); barHide = nil
        setBar(true)
    }
    private func hideBarSoon() {
        guard model.barShown, barHide == nil else { return }
        let w = DispatchWorkItem { [weak self] in self?.barHide = nil; self?.setBar(false) }
        barHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
    private func setBar(_ on: Bool) {
        guard model.barShown != on else { return }
        withAnimation(.easeInOut(duration: 0.22)) { model.barShown = on }
    }
}
