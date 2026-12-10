// Selucid: Moonlight's stream window in Selucid's look (the same design as the Soras and scrcpy windows).
//
// Moonlight's own pieces on that window (its title bar with the title, the signal / time pill in it, the
// ball on the edge in full screen) are hidden, and Selucid's are put on top of the picture instead:
//   - in a window, a strip at the top with the glass window buttons, shown while the pointer is up there
//   - in the middle at the top a small handle, which grows into the pill:
//     status (opens the connection info in pieces of glass under it) · sound · settings · full screen · power
//   - settings: the pill grows into one big panel (glass, then plain dark) with everything of Moonlight's
//     stream menu (its control center), read out of that menu, plus Selucid's own switch for the pill
//   - power: the pill turns into the power menu (disconnect / end the session / back to the first screen);
//     ending the session asks once more in the middle
// When the pill opens by itself: "위쪽 가장자리로 열기" (on: the pointer at the top middle opens it, even while
// the PC has the mouse; off: only while the PC does not have the mouse). Moonlight's "open control center"
// shortcut always opens it.
// Everything of the stream itself (picture, sound, input, what the menu items do) stays Moonlight's, reached
// by name on its stream window's view controller (StreamViewController).
// Only the parts Selucid draws take clicks; everywhere else the clicks go to the PC as before.

import AppKit
import ObjectiveC
import SwiftUI

enum StreamPanel { case info, settings }
enum StreamPage: Equatable { case root, power }

struct ShortcutLine: Identifiable, Equatable {
    var id: String
    var title: String
    var keys: String
}

/// One line of Moonlight's stream menu, read out of it for the settings panel
struct StreamMenuRow: Identifiable {
    enum Kind { case note, separator, action, group, volume, custom }
    /// Its place in the menu ("3.2"): the same line keeps the same id when the menu is built again
    var id: String
    var kind: Kind
    var title = ""
    var image: NSImage?
    var on = false
    var enabled = true
    var children: [StreamMenuRow] = []
    weak var item: NSMenuItem?
    /// A line Moonlight draws itself (sliders, a number box, a button): its controls are shown as Selucid's
    var view: NSView?
}

final class MoonlightStreamModel: ObservableObject {
    static let spring = ChromeModel.spring
    static let edgeKey = "selucid.moonlight.edgeOpens"
    /// Read by Moonlight itself (the patch in StreamViewController+MouseCapture.m)
    static let exitKey = "selucid.moonlight.exitToMac"

    // the stream
    @Published var fps = 0
    @Published var mbps = 0.0
    @Published var dropped = 0.0      // share of frames lost, last second
    @Published var jitter = 0.0
    @Published var latency = 0        // ms (0 = not known)
    @Published var host = ""
    @Published var address = ""
    @Published var volume = 1.0

    // what is on screen
    @Published var handleShown = true
    @Published var pillShown = false
    @Published var near = false        // the pointer is at the top (the strip with the window buttons)
    @Published var windowed = true
    /// Height of the notch strip while the picture covers it (0 otherwise): the control center sits below it
    @Published var topInset: CGFloat = 0
    @Published private(set) var open: StreamPanel?
    @Published private(set) var soundOpen = false
    @Published private(set) var page = StreamPage.root
    @Published private(set) var forward = true
    /// The settings have filled in with plain dark (no glass); they drain back to glass before they close
    @Published private(set) var solid = false
    @Published var pillWidth: CGFloat = 300
    @Published private(set) var asking = false
    @Published var viewSize = CGSize(width: 1280, height: 760)

    // the settings panel
    @Published var categories: [StreamMenuRow] = []
    @Published var quick: [StreamMenuRow] = []
    @Published var category = "selucid"
    @Published var unfolded: Set<String> = []
    /// The pointer at the top middle opens the pill even while the PC has the mouse
    @Published var edgeOpens = UserDefaults.standard.object(forKey: MoonlightStreamModel.edgeKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(edgeOpens, forKey: Self.edgeKey) }
    }
    /// The free mouse leaves the stream through its edges, back to the Mac (off: it is held at the edge)
    @Published var exitsToMac = UserDefaults.standard.object(forKey: MoonlightStreamModel.exitKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(exitsToMac, forKey: Self.exitKey) }
    }
    /// Moonlight's shortcuts as they are set now (name, keys)
    @Published var shortcutList: [ShortcutLine] = []
    /// The PC has the mouse (Moonlight's capture)
    @Published var captured = false
    /// Moonlight's "open control center" shortcut, as it is shown ("⌃⌥⌘M"); "" = none
    @Published var shortcut = ""
    /// Bumped when one of Moonlight's own controls was used (their labels change with them)
    @Published var tick = 0

    /// Opened by the shortcut: it stays until it is closed by hand (or the PC takes the mouse back)
    var pinned = false
    // where the controls are, in the hosting view (origin top-left); set by SwiftUI
    var blockFrame = CGRect.zero, barFrame = CGRect.zero

    var windowAction: (WindowAction) -> Void = { _ in }
    var toggleFullScreen: () -> Void = {}
    var disconnect: () -> Void = {}
    var endSession: () -> Void = {}
    var goHome: () -> Void = {}
    var setVolume: (Double) -> Void = { _ in }
    var refreshMenu: () -> Void = {}
    var perform: (NSMenuItem) -> Void = { _ in }
    var releaseMouse: () -> Void = {}
    private var solidWork: DispatchWorkItem?
    private var lastVolume = 1.0

    var dot: Color {
        if fps == 0 { return .gray }
        if dropped > 5 { return Color(red: 0.95, green: 0.33, blue: 0.3) }
        if dropped > 1 { return .orange }
        return Color(red: 0.3, green: 0.85, blue: 0.45)
    }
    var summary: String { fps == 0 ? T("연결하는 중") : String(format: "%d fps · %.1f Mbps", fps, mbps) }
    var shortSummary: String { fps == 0 ? T("연결하는 중") : "\(fps) fps" }
    /// The status text at its widest (three-digit fps and Mbps): the pill keeps that much room
    var summaryWidest: String { fps == 0 ? summary : "888 fps · 888.8 Mbps" }
    var shortWidest: String { fps == 0 ? shortSummary : "888 fps" }
    var muted: Bool { volume <= 0.001 }

    var expanded: Bool { open != nil || soundOpen || page != .root }
    /// One piece (the settings, the power menu) instead of the pill and the pieces under it
    var onePiece: Bool { page != .root || open == .settings }
    var settingsUp: Bool { open == .settings && page == .root }
    var interactiveRects: [CGRect] {
        if asking { return [CGRect(origin: .zero, size: viewSize)] }
        var r: [CGRect] = []
        if pillShown { r.append(blockFrame) }
        if windowed && (near || pillShown) { r.append(barFrame) }
        return r
    }

    // MARK: sound

    func pickVolume(_ v: Double) {
        volume = min(max(v, 0), 1)
        setVolume(volume)
    }
    func toggleMute() {
        if muted { pickVolume(lastVolume > 0.01 ? lastVolume : 1) } else { lastVolume = volume; pickVolume(0) }
    }

    // MARK: the pill's pages (the same choreography as the Soras window's)

    /// Anything that takes the settings away: their dark drains out first, then the change runs
    private func leavingSettings(_ body: @escaping () -> Void) {
        solidWork?.cancel(); solidWork = nil
        guard solid else { body(); return }
        withAnimation(.easeOut(duration: 0.24 * SLOW)) { solid = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22 * SLOW, execute: body)
    }
    /// The settings just came up as glass: a moment later they fill in
    private func settleSettings() {
        solidWork?.cancel(); solidWork = nil
        guard settingsUp, !solid else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.settingsUp else { return }
            withAnimation(.easeInOut(duration: 0.5 * SLOW)) { self.solid = true }
        }
        solidWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45 * SLOW, execute: w)
    }

    func toggle(_ p: StreamPanel) {
        let to: StreamPanel? = open == p && page == .root ? nil : p
        if to == .settings { refreshMenu() }
        leavingSettings {
            withAnimation(Self.spring) { self.open = to; self.page = .root }
            self.settleSettings()
        }
    }
    func go(_ p: StreamPage) {
        guard p != page else { return }
        leavingSettings {
            // the way a page leaves is fixed when it was last drawn: the direction first, the change a moment later
            self.forward = p != .root
            DispatchQueue.main.async {
                withAnimation(Self.spring) { self.page = p }
                self.settleSettings()
            }
        }
    }
    func toggleSound() { withAnimation(Self.spring) { soundOpen.toggle() } }
    /// The pill is on its way out (the settings drain away first, so it is still on screen for a moment):
    /// the pointer is no longer held for it. Without this, a click on the picture that closes the settings
    /// would give the PC the mouse and have it taken straight back.
    private(set) var closing = false
    func collapse(hidePill: Bool = false) {
        if hidePill { pinned = false; closing = true }
        leavingSettings {
            withAnimation(Self.spring) {
                self.open = nil; self.soundOpen = false; self.page = .root
                if hidePill, self.closing { self.pillShown = false }
            }
            self.closing = false
        }
    }
    func showPill() {
        closing = false   // (asked for again while on its way out: it stays)
        guard !pillShown else { return }
        withAnimation(Self.spring) { pillShown = true }
    }
    /// Moonlight's "open control center" shortcut: open (and keep) the pill, or put it away again
    func shortcutPressed() {
        if pillShown && pinned { collapse(hidePill: true); return }
        pinned = true
        showPill()
    }
    /// The power button: the pill turns into the power menu
    func askEnd() {
        guard !asking else { return }
        showPill()
        go(.power)
    }
    /// "세션 종료" in the power menu: only now the question comes up in the middle
    func askEndForSure() {
        guard !asking else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { asking = true }
    }
    func answer() {
        guard asking else { return }
        withAnimation(.easeOut(duration: 0.18)) { asking = false }
    }

    /// Moonlight's stream menu, read into the settings panel (top-level submenus = the categories on the left,
    /// top-level commands = the buttons at the bottom; leaving the stream is the power button's)
    func read(_ menu: NSMenu, volume volumeSlider: NSSlider?) {
        // (leaving is the power button's; Moonlight's own control ball never shows here, so neither does its switch)
        let leave: Set<String> = ["performCloseStreamWindow:", "performCloseAndQuitApp:", "toggleFullscreenControlBallFromMenu:"]
        func rows(_ menu: NSMenu, _ path: String) -> [StreamMenuRow] {
            var out: [StreamMenuRow] = []
            for (i, it) in menu.items.enumerated() where !it.isHidden {
                let id = path + "." + String(i)
                if it.isSeparatorItem {
                    if let last = out.last, last.kind != .separator { out.append(StreamMenuRow(id: id, kind: .separator)) }
                    continue
                }
                if let v = it.view {
                    if let vs = volumeSlider, Self.holds(v, vs) {
                        out.append(StreamMenuRow(id: id, kind: .volume, title: T("음량")))
                    } else {
                        out.append(StreamMenuRow(id: id, kind: .custom, view: v))
                    }
                    continue
                }
                if let action = it.action, leave.contains(NSStringFromSelector(action)) { continue }
                var r = StreamMenuRow(id: id, kind: .note, title: it.title, image: it.image, on: it.state == .on, item: it)
                if let sub = it.submenu {
                    r.kind = .group
                    r.children = rows(sub, id)
                    if r.children.isEmpty { continue }
                } else if it.action != nil {
                    r.kind = .action
                    r.enabled = Self.enabled(it)
                }
                if r.title.isEmpty && r.kind != .group { continue }
                out.append(r)
            }
            while out.last?.kind == .separator { out.removeLast() }
            return out
        }
        let all = rows(menu, "m")
        categories = all.filter { $0.kind == .group }
        quick = all.filter { $0.kind == .action }
        if category != "selucid", !categories.contains(where: { $0.id == category }) { category = "selucid" }
    }
    private static func holds(_ v: NSView, _ x: NSView) -> Bool { v === x || v.subviews.contains { holds($0, x) } }
    /// What the menu would show: the item's own flag, and what its target says when asked
    private static func enabled(_ it: NSMenuItem) -> Bool {
        guard it.isEnabled else { return false }
        let target = (it.target as? NSObject) ?? (NSApp.target(forAction: it.action!, to: nil, from: it) as? NSObject)
        let sel = NSSelectorFromString("validateMenuItem:")
        guard let t = target, t.responds(to: sel) else { return true }
        typealias Validate = @convention(c) (AnyObject, Selector, NSMenuItem) -> Bool
        return unsafeBitCast(t.method(for: sel), to: Validate.self)(t, sel, it)
    }
}

// MARK: - Views

/// The view over the stream: the strip, the handle / pill and the pieces under it, and the end card
struct MoonlightStreamChrome: View {
    @ObservedObject var m: MoonlightStreamModel
    @Namespace private var ns

    // (made again when the language changes: this view's own texts, and everything under it)
    @ObservedObject var language = Lang.shared
    var body: some View { languageBody.followsLanguage() }

    @ViewBuilder private var languageBody: some View {
        ZStack(alignment: .top) {
            if m.windowed && (m.near || m.pillShown) {
                ZStack(alignment: .top) {
                    // the strip: plain grey fading out downwards, like the rest of Selucid
                    Color.selucidGrey
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.8), location: 0.4),
                                                     .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                        .allowsHitTesting(false)
                    HStack {
                        TrafficLights(windowed: true) { m.windowAction($0) }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).frame(height: 38)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stream")) } action: {
                        m.barFrame = CGRect(x: 0, y: $0.minY, width: 100, height: $0.height)
                    }
                }
                .transition(.opacity)
            }
            GlassEffectContainer(spacing: 14) {
                if m.pillShown {
                    StreamStack(m: m, ns: ns)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stream")) } action: { m.blockFrame = $0 }
                        .transition(.opacity)
                } else if m.handleShown {
                    // the handle and the pill share one glass id, so one grows out of the other
                    Color.clear.frame(width: 44, height: 5)
                        .glassEffect(.regular.tint(Color.ink.opacity(0.45)), in: .capsule)
                        .glassEffectID("pill", in: ns)
                        .transition(.opacity)
                }
            }
            .padding(.top, (m.windowed ? 6 : 8) + m.topInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay { if m.asking { StreamEndCard(m: m).transition(.opacity) } }
        .coordinateSpace(name: "stream")
        .ignoresSafeArea()
        .foregroundStyle(Color.ink)
        .animation(MoonlightStreamModel.spring, value: m.pillShown)
        .animation(.easeInOut(duration: 0.2), value: m.near)
        .animation(.easeInOut(duration: 0.2), value: m.handleShown)
    }
}

/// The pill (always the same piece, so it grows into the settings and the power menu), and the pieces under it
struct StreamStack: View {
    @ObservedObject var m: MoonlightStreamModel
    var ns: Namespace.ID
    var body: some View {
        VStack(spacing: ControlStack.gap) {
            StreamBlock(m: m).glassEffectID("pill", in: ns)
            if !m.onePiece {
                if m.soundOpen {
                    StreamSoundRow(m: m)
                        .padding(.horizontal, 10).frame(height: 50)
                        .frame(width: m.pillWidth)
                        .glassEffect(.regular, in: .capsule)
                        .glassEffectID("sound", in: ns)
                }
                if m.open == .info { StreamInfoBlocks(m: m, ns: ns) }
            }
        }
        .fixedSize()
    }
}

/// The pill and what it grows into. The settings arrive as glass and then turn plain dark.
struct StreamBlock: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: m.onePiece ? 24 : 20, style: .continuous)
        let solid = m.solid
        ZStack(alignment: .top) {
            switch m.page {
            case .root: StreamRootPage(m: m).transition(slide)
            case .power: StreamPowerPage(m: m).transition(slide)
            }
        }
        .background { shape.fill(ControlBlock.dark).opacity(solid ? 1 : 0) }
        .overlay { shape.strokeBorder(Color.ink.opacity(solid ? 0.09 : 0), lineWidth: 1).allowsHitTesting(false) }
        .clipShape(shape)
        .glassEffect(solid ? .identity : .regular, in: shape)
        .shadow(color: .black.opacity(solid ? 0.45 : 0), radius: 18, y: 6)
    }
    private var slide: AnyTransition {
        m.forward
            ? .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity))
            : .asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .move(edge: .trailing).combined(with: .opacity))
    }
}

/// The pill; with the settings up it sits at the top of them, its volume bar opened out beside the
/// speaker and the power menu opened out at the right
struct StreamRootPage: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        let settings = m.open == .settings
        let pieces = m.soundOpen || m.open == .info
        let width = m.viewSize.width
        let setWidth = min(860, max(width - 28, 300))
        let base = m.pillWidth
        let chipsWidth: CGFloat = 4 * 30 + 3 * 6 + 10
        var chips = settings && setWidth - base - 2 * chipsWidth - 96 >= 70
        var volume = !settings ? 0 : min(190, setWidth - base - (chips ? 2 * chipsWidth : 0) - 96)
        if settings && volume < 70 && chips { chips = false; volume = min(190, setWidth - base - 96) }
        if volume < 70 { volume = 0 }
        return VStack(spacing: 0) {
            StreamPillRow(m: m, narrow: width < 460, volume: volume, powerInPill: !chips)
                .frame(minWidth: !settings && pieces ? min(ControlStack.piecesMin, width - 16) : nil)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                    if !settings, abs(m.pillWidth - w) > 0.5 { m.pillWidth = w }
                }
                .frame(width: settings ? setWidth : nil)
                .overlay(alignment: .trailing) {
                    if chips {
                        HStack(spacing: 6) {
                            chip("arrow.uturn.backward", T("돌아가기")) { m.toggle(.settings) }
                            chip("rectangle.portrait.and.arrow.right", T("연결 끊기")) { m.collapse(hidePill: true); m.disconnect() }
                            chip("power", T("세션 종료"), danger: true) { m.askEndForSure() }
                            chip("house.fill", T("메인 화면")) { m.collapse(hidePill: true); m.goHome() }
                        }
                        .padding(.trailing, 10)
                        .transition(.opacity)
                    }
                }
            if settings {
                StreamSettingsPanel(m: m)
                    .frame(width: setWidth, height: min(540, max(m.viewSize.height - 80, 220)))
                    .transition(.opacity)
            }
        }
        .fixedSize()
    }
    private func chip(_ symbol: String, _ title: String, danger: Bool = false, _ action: @escaping () -> Void) -> some View {
        PowerChip(symbol: symbol, title: nil, danger: danger, action: action).help(title).accessibilityLabel(title)
    }
}

/// The power menu the pill turns into: back at the top, then the ways out
struct StreamPowerPage: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BackButton { m.go(.root) }
                Text(T("돌아가기")).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Circle().fill(m.dot).frame(width: 7, height: 7)
                Text(m.shortSummary).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.leading, 8).padding(.trailing, 12).frame(height: 44)
            Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1).padding(.horizontal, 12)
            VStack(spacing: 2) {
                PowerRow(symbol: "rectangle.portrait.and.arrow.right", title: T("연결 끊기")) { m.collapse(hidePill: true); m.disconnect() }
                PowerRow(symbol: "power", title: T("세션 종료"), danger: true) { m.askEndForSure() }
                PowerRow(symbol: "house.fill", title: T("메인 화면")) { m.collapse(hidePill: true); m.goHome() }
            }
            .padding(6)
        }
        .frame(width: max(m.pillWidth, 250))
    }
}

/// The pill itself: status · sound · settings · full screen · power
struct StreamPillRow: View {
    @ObservedObject var m: MoonlightStreamModel
    var narrow: Bool
    /// Width of the volume bar opened out beside the speaker (0 = none)
    var volume: CGFloat = 0
    var powerInPill = true
    @State private var overSound = false
    var body: some View {
        let muted = m.muted
        let settings = m.open == .settings
        HStack(spacing: 2) {
            PillButton(active: m.open == .info) { m.toggle(.info) } label: {
                PillStatus(dot: m.dot, text: narrow ? m.shortSummary : m.summary,
                           widest: narrow ? m.shortWidest : m.summaryWidest)
            }
            .help(T("연결 정보")).accessibilityLabel(T("연결 정보"))
            HStack(spacing: 0) {
                StreamMuteButton(m: m)
                if volume > 0 {
                    HStack(spacing: 8) {
                        StreamVolumeSlider(m: m).frame(width: volume)
                        StreamVolumeText(m: m)
                    }
                    .padding(.leading, 2).padding(.trailing, 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.3, anchor: .leading)))
                } else if !settings && (overSound || m.soundOpen) {
                    Button { m.toggleSound() } label: {
                        Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .bold))
                            .rotationEffect(.degrees(m.soundOpen ? 180 : 0))
                            .padding(.trailing, 5)
                            .frame(width: 19, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, -4)
                    .help(T("볼륨")).accessibilityLabel(T("볼륨"))
                    .transition(.opacity.combined(with: .scale(scale: 0.5, anchor: .leading)))
                }
            }
            // with a panel under the pill, the room for the volume arrow is kept already
            .frame(minWidth: (m.soundOpen || m.open == .info) && volume == 0 ? PillStatus.soundRoom : nil)
            .background(Capsule().fill(muted ? ChromeModel.mutedRed.opacity(overSound ? 0.34 : 0.22)
                                             : Color.ink.opacity(m.soundOpen || volume > 0 ? 0.22 : overSound ? 0.12 : 0)))
            .onHover { inside in withAnimation(MoonlightStreamModel.spring) { overSound = inside } }
            // the same order as Soras's pill: sound · full screen · stream settings
            PillButton { m.toggleFullScreen() } label: {
                Image(systemName: m.windowed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 12.5, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
            }
            .help(m.windowed ? T("전체 화면") : T("창으로 보기")).accessibilityLabel(m.windowed ? T("전체 화면") : T("창으로 보기"))
            PillButton(active: settings) { m.toggle(.settings) } label: {
                Image(systemName: "switch.2").font(.system(size: 13, weight: .medium))
            }
            .help(T("스트리밍 설정")).accessibilityLabel(T("스트리밍 설정"))
            if powerInPill {
                PillButton { m.askEnd() } label: {
                    Image(systemName: "power").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ChromeModel.mutedRed)
                }
                .help(T("연결 끊기 · 세션 종료 · 메인 화면")).accessibilityLabel(T("전원"))
                .transition(.opacity.combined(with: .scale(scale: 0.5)))
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 40)
        .animation(.easeInOut(duration: 0.25), value: muted)
        .animation(MoonlightStreamModel.spring, value: volume > 0)
        .animation(MoonlightStreamModel.spring, value: powerInPill)
    }
}

struct StreamMuteButton: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        let muted = m.muted
        Button { m.toggleMute() } label: {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(muted ? ChromeModel.mutedRed : Color.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(muted ? T("소리 켜기") : T("음소거")).accessibilityLabel(muted ? T("소리 켜기") : T("음소거"))
    }
}

struct StreamVolumeSlider: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        Slider(value: Binding(get: { m.volume }, set: { m.pickVolume($0) }), in: 0...1)
            .tint(m.muted ? ChromeModel.mutedRed : Color.ink)
    }
}

struct StreamVolumeText: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        Text(m.muted ? T("음소거") : "\(Int((m.volume * 100).rounded()))%")
            .font(.system(size: 12.5, weight: .medium)).monospacedDigit()
            .foregroundStyle(m.muted ? ChromeModel.mutedRed : Color.ink)
            .frame(width: 44, alignment: .trailing)
    }
}

/// The volume piece under the pill: speaker (mute), bar, value
struct StreamSoundRow: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        let muted = m.muted, red = ChromeModel.mutedRed
        HStack(spacing: 10) {
            Button { m.toggleMute() } label: {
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
            StreamVolumeSlider(m: m).frame(maxWidth: .infinity)
            StreamVolumeText(m: m)
        }
        .animation(.easeInOut(duration: 0.25), value: muted)
    }
}

/// Connection info in pieces: the computer and the way to it / the picture
struct StreamInfoBlocks: View {
    @ObservedObject var m: MoonlightStreamModel
    @ObservedObject private var privacy = Privacy.shared
    var ns: Namespace.ID
    var body: some View {
        let width = m.pillWidth
        VStack(spacing: ControlStack.gap) {
            GlassBlock(width: width, padding: 14) {
                VStack(spacing: 0) {
                    row(T("컴퓨터"), m.host)
                    row(T("주소"), m.address, secret: privacy.hidden)
                    row(T("지연 시간"), m.latency > 0 ? "\(m.latency) ms" : "–", last: true)
                }
            }
            .glassEffectID("info-host", in: ns)
            GlassBlock(width: width, padding: 14) {
                VStack(spacing: 0) {
                    row(T("프레임"), "\(m.fps) fps")
                    row(T("전송량"), String(format: "%.1f Mbps", m.mbps))
                    row(T("손실 프레임"), String(format: "%.1f%%", m.dropped))
                    row(T("네트워크 지터"), String(format: "%.1f ms", m.jitter), last: true)
                }
            }
            .glassEffectID("info-video", in: ns)
        }
    }
    /// secret: "민감 정보 가리기" is on and this value is one of those: a black bar, the value is not drawn
    private func row(_ name: String, _ value: String, secret: Bool = false, last: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 8)
            if secret && !value.isEmpty {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.black).frame(width: 96, height: 14)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                    .accessibilityHidden(true)
            } else {
                Text(value.isEmpty ? "–" : value).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                    .multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.8)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Color.ink.opacity(0.08)).frame(height: 1) } }
    }
}

// MARK: settings

/// Everything of Moonlight's stream menu, in Selucid's look: the categories on the left, what is in the
/// chosen one on the right, the menu's own commands at the bottom
struct StreamSettingsPanel: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 2) {
                        side(id: "selucid", title: T("제어 센터"), image: nil, symbol: "switch.2")
                        Rectangle().fill(Color.ink.opacity(0.1)).frame(height: 1).padding(.vertical, 5).padding(.horizontal, 8)
                        ForEach(m.categories) { c in side(id: c.id, title: c.title, image: c.image, symbol: nil) }
                    }
                    .padding(8)
                }
                .frame(width: 196)
                .scrollIndicators(.never)
                Rectangle().fill(Color.ink.opacity(0.1)).frame(width: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if m.category == "selucid" {
                            StreamPillSettings(m: m)
                        } else if let c = m.categories.first(where: { $0.id == m.category }) {
                            Text(c.title).font(.system(size: 15, weight: .semibold)).padding(.horizontal, 10).padding(.bottom, 10)
                            StreamMenuRows(m: m, rows: c.children, depth: 0)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(m.category)
            }
            if !m.quick.isEmpty {
                Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1)
                HStack(spacing: 8) {
                    ForEach(m.quick) { q in
                        Button { if let it = q.item { m.perform(it) } } label: {
                            HStack(spacing: 6) {
                                if let img = q.image { Image(nsImage: img).renderingMode(.template).font(.system(size: 11)) }
                                Text(q.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                            }
                            .padding(.horizontal, 6).frame(height: 22)
                        }
                        .buttonStyle(.glass)
                        .disabled(!q.enabled)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).frame(height: 50)
            }
        }
        .font(.system(size: 12.5))
    }
    private func side(id: String, title: String, image: NSImage?, symbol: String?) -> some View {
        let on = m.category == id
        return Button { withAnimation(.easeInOut(duration: 0.18)) { m.category = id } } label: {
            HStack(spacing: 9) {
                Group {
                    if let symbol { Image(systemName: symbol) }
                    else if let image { Image(nsImage: image).renderingMode(.template) }
                    else { Image(systemName: "circle") }
                }
                .font(.system(size: 12, weight: .medium)).frame(width: 18)
                Text(title).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.ink.opacity(on ? 0.14 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Selucid's own settings for the stream window: how the control center opens, whether the mouse may
/// leave to the Mac, and the keys
struct StreamPillSettings: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(T("제어 센터")).font(.system(size: 15, weight: .semibold)).padding(.horizontal, 10).padding(.bottom, 2)
            switchBox(T("위쪽 가장자리로 열기"), on: $m.edgeOpens,
                      m.edgeOpens ? T("PC를 조작하는 중에도 제어 센터에 접근합니다.")
                                  : T("PC를 조작하는 동안에는 열리지 않습니다. 단축키로 열 수 있습니다."))
            switchBox(T("Mac으로 빠져나가기"), on: $m.exitsToMac,
                      m.exitsToMac ? T("자유 마우스에서 마우스를 창 밖으로 옮기면 Mac으로 돌아옵니다.")
                                   : T("마우스가 창 안에 머뭅니다. %@로 Mac으로 돌아옵니다.", "\(release)"))
            if !m.shortcutList.isEmpty {
                Text(T("단축키")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.top, 10)
                VStack(spacing: 0) {
                    ForEach(Array(m.shortcutList.enumerated()), id: \.element.id) { i, s in
                        HStack {
                            Text(s.title).font(.system(size: 13))
                            Spacer(minLength: 8)
                            Text(s.keys).font(.system(size: 12.5, weight: .medium)).monospaced()
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(Capsule().fill(Color.ink.opacity(0.12)))
                        }
                        .padding(.horizontal, 12).frame(height: 38)
                        .overlay(alignment: .bottom) {
                            if i < m.shortcutList.count - 1 { Rectangle().fill(Color.ink.opacity(0.07)).frame(height: 1).padding(.horizontal, 12) }
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.06)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: m.edgeOpens)
        .animation(.easeInOut(duration: 0.2), value: m.exitsToMac)
    }
    private var release: String {
        (m.shortcutList.first { $0.id == "releaseMouseCapture" }?.keys ?? "⌃⌥").components(separatedBy: " · ").first ?? "⌃⌥"
    }
    private func switchBox(_ title: String, on: Binding<Bool>, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                Toggle("", isOn: on).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            Text(caption).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.06)))
    }
}

/// Lines of the menu: notes, choices (a check when chosen), and groups that fold open in place
struct StreamMenuRows: View {
    @ObservedObject var m: MoonlightStreamModel
    var rows: [StreamMenuRow]
    var depth: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(rows) { r in
                switch r.kind {
                case .separator:
                    Rectangle().fill(Color.ink.opacity(0.09)).frame(height: 1).padding(.vertical, 6).padding(.horizontal, 10)
                case .note:
                    Text(r.title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 3)
                case .volume:
                    HStack(spacing: 10) {
                        Text(T("음량")).font(.system(size: 13)).frame(width: 60, alignment: .leading)
                        StreamVolumeSlider(m: m)
                        StreamVolumeText(m: m)
                    }
                    .padding(.horizontal, 10).frame(height: 36)
                case .custom:
                    if let v = r.view { StreamCustomLine(m: m, view: v) }
                case .action:
                    StreamMenuLine(row: r) { if let it = r.item { m.perform(it) } }
                case .group:
                    let open = m.unfolded.contains(r.id)
                    StreamMenuLine(row: r, folded: !open) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if open { m.unfolded.remove(r.id) } else { m.unfolded.insert(r.id) }
                        }
                    }
                    if open {
                        StreamMenuRows(m: m, rows: r.children, depth: depth + 1)
                            .padding(.leading, 18)
                            .transition(.opacity)
                    }
                }
            }
        }
    }
}

/// A line Moonlight draws itself, its controls laid out the way it lays them out (by rows), in Selucid's look.
/// They are Moonlight's own controls underneath: a change is made on them and sent as they would send it.
struct StreamCustomLine: View {
    @ObservedObject var m: MoonlightStreamModel
    let view: NSView
    var body: some View {
        let _ = m.tick
        let rows = Self.rows(view)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows.indices, id: \.self) { i in
                HStack(spacing: 10) {
                    ForEach(rows[i].indices, id: \.self) { j in
                        let c = rows[i][j]
                        if j > 0, c.frame.minX > view.bounds.width / 2, rows[i][j - 1].frame.maxX <= view.bounds.width / 2 {
                            Spacer(minLength: 8)
                        }
                        control(c)
                    }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.06)))
        .padding(.vertical, 4)
    }
    /// The controls in rows from the top, each row from the left
    static func rows(_ v: NSView) -> [[NSView]] {
        let all = v.subviews.filter { !$0.isHidden && ($0 is NSTextField || $0 is NSSlider || $0 is NSButton) }
        let fromTop = { (c: NSView) in v.isFlipped ? c.frame.midY : v.bounds.height - c.frame.midY }
        var rows: [[NSView]] = []
        for c in all.sorted(by: { fromTop($0) < fromTop($1) }) {
            if let last = rows.last?.first, abs(fromTop(last) - fromTop(c)) < 8 { rows[rows.count - 1].append(c) } else { rows.append([c]) }
        }
        return rows.map { $0.sorted { $0.frame.minX < $1.frame.minX } }
    }
    @ViewBuilder private func control(_ c: NSView) -> some View {
        if let s = c as? NSSlider {
            Slider(value: Binding(get: { s.doubleValue }, set: { s.doubleValue = $0; fire(s) }), in: s.minValue...max(s.maxValue, s.minValue + 0.001))
                .tint(Color.ink).frame(maxWidth: .infinity)
        } else if let f = c as? NSTextField, f.isEditable {
            StreamFieldProxy(field: f) { fire(f) }.frame(width: 64)
        } else if let f = c as? NSTextField {
            Text(f.stringValue).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(f.textColor == .secondaryLabelColor ? .secondary : .primary).lineLimit(1).fixedSize()
        } else if let b = c as? NSButton {
            Button { fire(b) } label: {
                Text(b.title).font(.system(size: 12.5, weight: .semibold)).padding(.horizontal, 6).frame(height: 22)
            }
            .buttonStyle(.glassProminent)
        }
    }
    private func fire(_ c: NSControl) {
        if let a = c.action { NSApp.sendAction(a, to: c.target, from: c) }
        m.tick += 1
    }
}

/// One of Moonlight's number boxes: typed here, put in its box and sent on Return or when left
struct StreamFieldProxy: View {
    let field: NSTextField
    var send: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        TextField(field.placeholderString ?? "", text: $text)
            .textFieldStyle(.plain).multilineTextAlignment(.center)
            .font(.system(size: 12.5, weight: .medium)).monospacedDigit()
            .padding(.horizontal, 8).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.ink.opacity(0.1)))
            .focused($focused)
            .onAppear { text = field.stringValue }
            .onSubmit { commit() }
            .onChange(of: focused) { _, f in if !f { commit() } }
    }
    private func commit() {
        guard text != field.stringValue else { return }
        field.stringValue = text
        send()
        text = field.stringValue
    }
}

/// One line: icon, title, and a check (chosen) or a chevron (a group)
struct StreamMenuLine: View {
    var row: StreamMenuRow
    var folded: Bool? = nil
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if let img = row.image { Image(nsImage: img).renderingMode(.template) } else { Color.clear }
                }
                .font(.system(size: 12)).frame(width: 16, height: 16).foregroundStyle(Color.ink.opacity(0.75))
                Text(row.title).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 8)
                if let folded {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(folded ? 0 : 90))
                } else if row.on {
                    Image(systemName: "checkmark").font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.35, green: 0.62, blue: 1.0))
                }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.ink.opacity(hover && row.enabled ? 0.1 : 0)))
            .contentShape(Rectangle())
            .opacity(row.enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!row.enabled)
        .onHover { hover = $0 }
    }
}

/// "Really end the session?" in the middle, after "세션 종료" in the power menu. Esc or a click beside it = no.
struct StreamEndCard: View {
    @ObservedObject var m: MoonlightStreamModel
    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture { m.answer() }
            VStack(spacing: 0) {
                Image(systemName: "power")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(ChromeModel.mutedRed.opacity(0.88)))
                    .padding(.bottom, 18)
                Text(T("정말로 세션을 종료하시겠습니까?"))
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 16)
                HStack(spacing: 10) {
                    choice(T("세션 종료"), weight: .semibold) { m.answer(); m.collapse(hidePill: true); m.endSession() }
                        .buttonStyle(.glassProminent).tint(ChromeModel.mutedRed)
                    choice(T("취소")) { m.answer() }
                        .buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 22).padding(.top, 24).padding(.bottom, 20)
            .frame(width: min(348, max(m.viewSize.width - 28, 200)))
            .glassEffect(.regular, in: .rect(cornerRadius: 26))
            .background(Button("") { m.answer() }.keyboardShortcut(.cancelAction).opacity(0))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func choice(_ title: String, weight: Font.Weight = .medium, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: weight)).frame(maxWidth: .infinity).frame(height: 26)
        }
    }
}

// MARK: - AppKit side

/// Holds the chrome over the picture; takes clicks only on Selucid's parts (and everywhere while the
/// end-of-session card is up)
final class MoonlightStreamHost: NSHostingView<MoonlightStreamChrome> {
    let m: MoonlightStreamModel
    weak var controller: NSViewController?
    init(model: MoonlightStreamModel) {
        m = model
        super.init(rootView: MoonlightStreamChrome(m: model))
        safeAreaRegions = []
        sizingOptions = []
    }
    @MainActor required init(rootView: MoonlightStreamChrome) { fatalError() }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if m.viewSize != bounds.size { m.viewSize = bounds.size }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let p = convert(point, from: superview)
        let top = CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)   // SwiftUI's frames start at the top
        guard m.interactiveRects.contains(where: { $0.contains(top) }) else { return nil }
        return super.hitTest(point)
    }

    /// Where the pointer is, looked at a few times a second while the window is on screen (the stream view
    /// takes the mouse events for itself, so they never reach this view)
    private var poll: Timer?
    private var hideWork: DispatchWorkItem?
    private var dwellSince: Double?
    private var clicks: Any?, keys: Any?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        poll?.invalidate(); poll = nil
        if let c = clicks { NSEvent.removeMonitor(c); clicks = nil }
        if let k = keys { NSEvent.removeMonitor(k); keys = nil }
        guard window != nil else { setHold(false); return }
        let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.look() }
        RunLoop.main.add(t, forMode: .common)
        poll = t
        // the Soras window's key that Moonlight has no own key for here: ⌃⌘F full screen
        // (⌘Esc, the Soras window's other way out, is the system's game overlay on this macOS: left alone)
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            let f = e.modifierFlags.intersection([.command, .control, .option, .shift])
            if e.keyCode == 0x03 && f == [.command, .control] { if !e.isARepeat { self.m.toggleFullScreen() }; return nil }
            // Esc while the mouse is the Mac's (not the PC's) and the picture covers the screen: back to a window,
            // as on the Soras window. The way out that needs nothing on screen to be found.
            if e.keyCode == 53 && f.isEmpty && !self.m.windowed && !self.m.captured && !self.m.asking {
                if !e.isARepeat { self.m.toggleFullScreen() }
                return nil
            }
            return e
        }
        // a click on the picture while the pill is out: the pill goes, and the click is the PC's again
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in
            guard let self, e.window === self.window, self.m.pillShown, !self.m.asking else { return e }
            let p = self.convert(e.locationInWindow, from: nil)
            let top = CGPoint(x: p.x, y: self.isFlipped ? p.y : self.bounds.height - p.y)
            guard self.bounds.contains(p), !self.m.interactiveRects.contains(where: { $0.contains(top) }) else { return e }
            self.hideWork?.cancel(); self.hideWork = nil
            self.m.collapse(hidePill: true)
            self.setHold(false)
            return e
        }
    }

    /// While the pill is out the pointer is Selucid's: Moonlight is told its own menu is open (the same flags
    /// its control ball sets), so it does not take the mouse back while the pointer moves over the pill
    private var holding = false
    private func setHold(_ on: Bool) {
        guard let c = controller else { holding = false; return }
        if on { m.releaseMouse() }
        holding = on
        c.setValue(on, forKey: "edgeMenuTemporaryReleaseActive")
        c.setValue(on, forKey: "edgeMenuMenuVisible")
        _ = c.perform(NSSelectorFromString("refreshMouseMovedAcceptanceState"))
    }

    private func look() {
        guard let w = window, w.isVisible, !w.isMiniaturized else { return }
        let want = (m.pillShown && !m.closing) || m.asking
        if want != holding {
            setHold(want)
        } else if holding, let c = controller,
                  (c.value(forKey: "edgeMenuMenuVisible") as? Bool) != true || (c.value(forKey: "edgeMenuTemporaryReleaseActive") as? Bool) != true {
            setHold(true)   // something of Moonlight's put them back
        }
        // the PC has the mouse: what was open goes away (as on the Soras window)
        let captured = (controller?.value(forKey: "isMouseCaptured") as? Bool) ?? false
        if captured != m.captured {
            m.captured = captured
            if captured && m.pillShown && !pillWanted { m.collapse(hidePill: true) }
        }
        pillWanted = false
        let allowed = m.edgeOpens || !captured
        if m.handleShown != allowed { m.handleShown = allowed }

        let inWindow = w.mouseLocationOutsideOfEventStream
        var p = convert(inWindow, from: nil)
        // in full screen the window may start below the notch: the pointer pushed up into that band is "at the top"
        if !m.windowed, p.x >= 0, p.x <= bounds.width {
            let above = isFlipped ? -p.y : p.y - bounds.height
            if above > 0 && above < 80 { p.y = isFlipped ? 0 : bounds.height }
        }
        // (also when Selucid is not the active app, like any window's own buttons)
        let covered = NSApp.windows.first(where: { $0.isVisible && $0.frame.contains(NSEvent.mouseLocation) && $0.level >= w.level && $0.orderedIndex < w.orderedIndex }) != nil
        guard bounds.contains(p), !covered else {
            if m.near { m.near = false }
            dwellSince = nil
            hideSoon()
            return
        }
        let fromTop = isFlipped ? p.y : bounds.height - p.y
        let pt = CGPoint(x: p.x, y: fromTop)
        let near = allowed && fromTop < 52
        if m.near != near { m.near = near }

        if m.pillShown {
            let onPill = m.blockFrame.insetBy(dx: -16, dy: -12).contains(pt)
            if onPill || fromTop < m.topInset + 20 { hideWork?.cancel(); hideWork = nil } else { hideSoon() }
            return
        }
        let onHandle = fromTop < m.topInset + 16 && abs(p.x - bounds.midX) < 110
        guard allowed, onHandle else { dwellSince = nil; return }
        // while the PC has the mouse a moment at the handle first, so passing by does not open it
        let now = CACurrentMediaTime()
        if captured {
            if dwellSince == nil { dwellSince = now }
            guard now - dwellSince! > 0.22 else { return }
        }
        dwellSince = nil
        open(releasing: captured)
    }

    /// The pill opened on purpose this moment (a capture seen in the same look must not close it again)
    private var pillWanted = false
    func open(releasing: Bool) {
        hideWork?.cancel(); hideWork = nil
        if releasing { m.releaseMouse() }
        pillWanted = true
        m.showPill()
    }

    private func hideSoon() {
        guard m.pillShown, !m.expanded, !m.pinned, !m.asking, hideWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hideWork = nil
            guard !self.m.expanded, !self.m.pinned, !self.m.asking else { return }
            withAnimation(MoonlightStreamModel.spring) { self.m.pillShown = false }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
}

// MARK: - Dressing the stream window

final class MoonlightStreamDress {
    static let shared = MoonlightStreamDress()
    private var done = Set<ObjectIdentifier>()
    private var statsWatch: NSObjectProtocol?
    // (kept here, not only by the window: the window's frame view is replaced when its kind changes)
    private var model: MoonlightStreamModel?
    private var host: MoonlightStreamHost?
    private weak var controller: NSViewController?
    /// "메인 화면" in the power menu: once the stream window is gone, on to Selucid's first screen
    private var homeAfterClose = false

    /// Selucid's look on a stream window (once per window; some of it again when its mode changes)
    func dress(_ w: NSWindow) {
        let id = ObjectIdentifier(w)
        guard let content = w.contentView, let frame = content.superview else { return }
        if done.contains(id) { refit(w); return }
        done.insert(id)
        Self.takeShortcut()
        let controller = w.contentViewController
        self.controller = controller
        let m = MoonlightStreamModel()
        model = m
        Self.follow(w, m)
        m.windowAction = { [weak w, weak m] a in
            guard let w else { return }
            switch a {
            case .close: m?.askEnd()
            case .minimize: w.miniaturize(nil)
            case .fullscreen: m?.toggleFullScreen()
            }
        }
        // Full screen, Soras's way: a picture taller than the part of the screen under the notch covers all of
        // the screen, the strip beside the notch too (Moonlight's borderless mode; macOS full screen always leaves
        // that strip empty). Any other picture: macOS full screen. Decided in the Moonlight patch
        // (selucidToggleFullScreen:), where the picture's size is known.
        m.toggleFullScreen = { [weak w, weak controller] in
            guard let w, let c = controller else { return }
            let toggle = NSSelectorFromString("selucidToggleFullScreen:")
            if c.responds(to: toggle) { _ = c.perform(toggle, with: nil) } else { w.toggleFullScreen(nil) }
        }
        // (the picture is washed away first: the window is glass when it closes)
        m.disconnect = { [weak self, weak w, weak controller] in
            self?.washOut(w) { _ = controller?.perform(NSSelectorFromString("performCloseStreamWindow:"), with: nil) }
        }
        m.endSession = { [weak self, weak w, weak controller] in
            self?.washOut(w) { _ = controller?.perform(NSSelectorFromString("performCloseAndQuitApp:"), with: nil) }
        }
        m.goHome = { [weak self, weak w, weak controller] in
            self?.homeAfterClose = true
            self?.washOut(w) { _ = controller?.perform(NSSelectorFromString("performCloseStreamWindow:"), with: nil) }
        }
        m.setVolume = { [weak controller] v in
            guard let controller else { return }
            let s = NSSlider()
            s.minValue = 0; s.maxValue = 1; s.doubleValue = v
            _ = controller.perform(NSSelectorFromString("handleVolumeSliderChanged:"), with: s)
        }
        m.refreshMenu = { [weak self] in self?.readMenu() }
        m.perform = { [weak self] item in
            guard let action = item.action else { return }
            NSApp.sendAction(action, to: item.target, from: item)
            // what the item changed shows when the menu is built again
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.readMenu() }
        }
        m.releaseMouse = { [weak controller] in
            guard let c = controller, (c.value(forKey: "isMouseCaptured") as? Bool) == true else { return }
            (c.value(forKey: "hidSupport") as? NSObject)?.perform(NSSelectorFromString("releaseAllModifierKeys"))
            _ = c.perform(NSSelectorFromString("uncaptureMouseWithCode:reason:"), with: "SEL01", with: "selucid-pill")
        }

        Self.seeThroughTitleBar(w)
        w.appearance = nil   // (follows the app)
        hideMoonlightParts(w)

        let host = MoonlightStreamHost(model: m)
        host.controller = controller
        host.frame = frame.bounds
        host.autoresizingMask = [.width, .height]
        frame.addSubview(host, positioned: .above, relativeTo: nil)
        self.host = host

        let nc = NotificationCenter.default
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification, NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification] {
            nc.addObserver(forName: name, object: w, queue: .main) { [weak self, weak w, weak m] _ in
                guard let self, let w else { return }
                self.refit(w)
                // (the window's kind changes in steps: look again once it has settled)
                DispatchQueue.main.async { [weak self, weak w] in if let self, let w { self.refit(w) } }
            }
        }
        nc.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self, weak w] _ in
            self?.done.remove(id)
            if let self, let w { self.turnBack(from: w) }
            if let self, self.host?.window == nil || self.host?.window === w { self.host?.removeFromSuperview(); self.host = nil; self.model = nil }
        }
        turnInto(w)
        // the pill's numbers: Moonlight's own measurements, once a second
        if statsWatch == nil {
            statsWatch = nc.addObserver(forName: Notification.Name("MoonlightPerformanceDiagnosticsDidUpdate"), object: nil, queue: .main) { [weak self] n in
                self?.took(n.userInfo ?? [:])
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.readMenu() }
    }

    /// Moonlight builds its stream menu anew; what is in it goes to the settings panel (and the volume and
    /// the shortcut to the pill)
    private func readMenu() {
        guard let c = controller, let m = model else { return }
        _ = c.perform(NSSelectorFromString("rebuildStreamMenu"))
        if let menu = c.value(forKey: "streamMenu") as? NSMenu { m.read(menu, volume: c.value(forKey: "menuVolumeSlider") as? NSSlider) }
        if let s = c.value(forKey: "menuVolumeSlider") as? NSSlider, abs(s.doubleValue - m.volume) > 0.001 { m.volume = s.doubleValue }
        let keys = { (action: String) -> String in
            (c.perform(NSSelectorFromString("shortcutDisplayStringForAction:"), with: action)?.takeUnretainedValue() as? String) ?? ""
        }
        let open = keys("openControlCenter")
        if open != m.shortcut { m.shortcut = open }
        // Moonlight's keys while streaming (the same ones as on the Soras window where they overlap)
        let named: [(String, String)] = [
            ("releaseMouseCapture", T("Mac으로 마우스 돌려받기")),
            ("openControlCenter", T("제어 센터 열기 · 닫기")),
            ("fullscreen", T("전체 화면")),
            ("leaveFullscreen", T("전체 화면에서 나오기 (마우스가 Mac에 있을 때)")),
            ("toggleMouseMode", T("잠긴 · 자유 마우스 전환")),
            ("togglePerformanceOverlay", T("성능 표시")),
            ("typeClipboardText", T("클립보드 텍스트 입력")),
            ("reconnectStream", T("다시 연결")),
            ("disconnectStream", T("연결 끊기")),
            ("closeAndQuitApp", T("세션 종료")),
        ]
        let list = named.compactMap { id, title -> ShortcutLine? in
            let k = id == "fullscreen" ? "⌃⌘F" : id == "leaveFullscreen" ? "esc" : keys(id)
            return k.isEmpty ? nil : ShortcutLine(id: id, title: title, keys: k)
        }
        if list != m.shortcutList { m.shortcutList = list }
        if let name = c.value(forKeyPath: "app.host.name") as? String, name != m.host { m.host = name }
        if let a = c.perform(NSSelectorFromString("currentPreferredAddressForStatus"))?.takeUnretainedValue() as? String, a != m.address { m.address = a }
    }

    /// Moonlight's "open control center" shortcut opens Selucid's pill instead of Moonlight's menu (on a
    /// stream window Selucid dressed; elsewhere it does what it did)
    private static var shortcutTaken = false
    private static func takeShortcut() {
        guard !shortcutTaken, let cls = NSClassFromString("StreamViewController") else { return }
        let sel = NSSelectorFromString("presentControlCenterFromShortcut")
        guard let method = class_getInstanceMethod(cls, sel) else { return }
        shortcutTaken = true
        typealias Original = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (AnyObject) -> Void = { obj in
            let me = MoonlightStreamDress.shared
            guard let c = me.controller, c === obj, let m = me.model, let host = me.host else { original(obj, sel); return }
            if m.pillShown && m.pinned { m.collapse(hidePill: true); return }
            m.pinned = true
            host.open(releasing: true)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// The picture runs under the (see-through) title bar, as on the Android side
    static func seeThroughTitleBar(_ w: NSWindow) {
        guard w.styleMask.contains(.titled) else { return }
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        if !w.styleMask.contains(.fullSizeContentView) { w.styleMask.insert(.fullSizeContentView) }
    }

    /// After Moonlight changed the window's kind (window ⇄ borderless full screen). AppKit then builds a new
    /// frame view around the picture, leaving Selucid's controls behind in the old one, and gives a window its
    /// plain title bar back: put both right again.
    func refit(_ w: NSWindow) {
        Self.seeThroughTitleBar(w)
        if let host, let frame = w.contentView?.superview, host.superview !== frame {
            host.removeFromSuperview()
            host.frame = frame.bounds
            frame.addSubview(host, positioned: .above, relativeTo: nil)
        }
        if let model { Self.follow(w, model) }
        hideMoonlightParts(w)
    }

    /// Covering the screen without a title bar (Moonlight's borderless mode)
    static func borderless(_ w: NSWindow) -> Bool { !w.styleMask.contains(.titled) && !w.styleMask.contains(.fullScreen) }
    /// What the window is now: a window, or the screen (and whether the notch strip is part of the picture)
    static func follow(_ w: NSWindow, _ m: MoonlightStreamModel) {
        let windowed = !w.styleMask.contains(.fullScreen) && !borderless(w)
        if m.windowed != windowed { m.windowed = windowed }
        let covers = borderless(w) && w.screen.map { w.frame.maxY >= $0.frame.maxY - 1 } == true
        let inset = covers ? (w.screen?.safeAreaInsets.top ?? 0) : 0
        if m.topInset != inset { m.topInset = inset }
    }

    // MARK: one window

    /// Moonlight's main window while a stream is up (put away), and where it was
    private var parkedMain: (window: NSWindow, frame: NSRect)?

    /// The glass the stream waits on and leaves by (glass_stage.swift), and what is watched while it waits
    private var stage: GlassStage?
    private var waits: [NSObjectProtocol] = []
    private var giveUp: DispatchWorkItem?
    /// Called when the stream has a picture (while it is waited for on the glass)
    private var pictureCame: (() -> Void)?
    private func stopWaiting() {
        for w in waits { NotificationCenter.default.removeObserver(w) }
        waits = []
        giveUp?.cancel(); giveUp = nil
        pictureCame = nil
    }
    private static func frameView(_ w: NSWindow) -> NSView? { w.contentView?.superview }

    /// The average colour of the stream's last picture (Moonlight's renderer keeps it)
    private func pictureColour() -> NSColor? {
        guard let c = controller, let r = c.value(forKeyPath: "streamMan.connection.renderer") as? NSObject else { return nil }
        let sel = NSSelectorFromString("copyLastFrameImageWithMaxWidth:")
        guard r.responds(to: sel) else { return nil }
        typealias Copy = @convention(c) (AnyObject, Selector, CGFloat) -> Unmanaged<CGImage>?
        guard let image = unsafeBitCast(r.method(for: sel), to: Copy.self)(r, sel, 96)?.takeRetainedValue() else { return nil }
        return PictureColour.of(image)
    }

    /// The stream comes in by way of the glass: what is on Moonlight's main window fades away and it is glass
    /// with a soft grey light; the glass goes to the middle of the screen and waits there for the first
    /// picture; the light then takes that picture's colour and spreads, the stream window comes in on it as
    /// large as fits, and the glass fades away.
    /// `colour`: where the picture's colour comes from (the renderer; a made-up window says its own)
    private func turnInto(_ stream: NSWindow, colour: (() -> NSColor?)? = nil) {
        guard parkedMain == nil, let main = MoonlightSide.shared.mainWindow, main !== stream, main.isVisible,
              !main.styleMask.contains(.fullScreen), !stream.styleMask.contains(.fullScreen),
              !GlassStage.reduced, let scr = main.screen ?? NSScreen.main else { return }
        let before = main.frame
        parkedMain = (main, before)
        stopWaiting()
        stage?.orderOut(nil)
        let s = GlassStage(frame: before)
        stage = s
        s.show(under: main, fade: 0.3)
        let place = GlassStage.place(on: scr)
        // The stream window is on the screen all the while, where it will show, but nothing of it is to be
        // seen and it takes no clicks. (Hidden altogether — alpha 0 — Moonlight draws no picture in it, and
        // the first picture is what is waited for.)
        let window = stream.styleMask.contains(.titled)
        var see: SeeThrough?
        if window {
            let ratio = stream.contentAspectRatio
            let shape = ratio.width > 0 && ratio.height > 0 ? ratio.width / ratio.height : stream.frame.width / max(stream.frame.height, 1)
            stream.setFrame(GlassStage.fit(shape, in: place), display: true)
            see = SeeThrough(stream)
            Self.frameView(stream)?.alphaValue = 0
            stream.alphaValue = 0.02
            stream.ignoresMouseEvents = true
        } else {
            stream.alphaValue = 0
        }
        var moved = false, ready = false
        let go = { [weak self, weak stream] in
            guard moved, ready, let self, let stream, self.stage === s else { return }
            self.reveal(stream, on: s, see: see, colour: (colour ?? { [weak self] in self?.pictureColour() })())
        }
        Fade.window(main, to: 0, 0.35) { [weak self] in
            guard let self, self.stage === s, self.parkedMain?.window === main else { return }
            main.orderOut(nil)
            main.alphaValue = 1
            FrameSpring.run(s, to: place, response: 0.7, damping: 0.86) { moved = true; go() }
        }
        pictureCame = { ready = true; go() }
        let nc = NotificationCenter.default
        waits.append(nc.addObserver(forName: Notification.Name("SelucidStreamFirstFrame"), object: nil, queue: .main) { [weak self] _ in
            self?.pictureCame?()
        })
        // something to be read on the stream window (it could not connect), or nothing for a long time:
        // the window is shown as it is
        waits.append(nc.addObserver(forName: NSWindow.willBeginSheetNotification, object: stream, queue: .main) { [weak self, weak stream] _ in
            guard let self, let stream, self.stage === s else { return }
            self.reveal(stream, on: s, see: see, colour: nil, plain: true)
        })
        let late = DispatchWorkItem { [weak self] in self?.pictureCame?() }
        giveUp = late
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: late)
    }

    /// The light takes the picture's colour and spreads; the stream window comes in on the glass, and the
    /// glass fades away (`plain`: the window is simply there, at once)
    private func reveal(_ stream: NSWindow, on s: GlassStage, see: SeeThrough?, colour: NSColor?, plain: Bool = false) {
        stopWaiting()
        guard stage === s else { return }
        let frame = Self.frameView(stream)
        let asItWas = {
            see?.restore()
            frame?.alphaValue = 1
            stream.alphaValue = 1
            stream.ignoresMouseEvents = false
        }
        guard !plain, see != nil, stream.isVisible, stream.styleMask.contains(.titled), !stream.styleMask.contains(.fullScreen) else {
            stage = nil
            asItWas()
            s.leave(0.3)
            return
        }
        // a light of the picture's colour drops in the middle and spreads; only then does the picture come in
        s.light.drop(colour ?? GlassLight.grey) { [weak self] in
            guard let self, self.stage === s else { asItWas(); return }
            stream.alphaValue = 1
            stream.ignoresMouseEvents = false
            Fade.view(frame, to: 1, 0.8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 * SLOW) { [weak self] in
                FrameSpring.run(s, to: stream.frame, response: 0.7, damping: 0.9)
                s.leave(0.8) { [weak self] in
                    see?.restore()
                    if self?.stage === s { self?.stage = nil }
                }
            }
        }
    }

    /// Before the stream window is closed from Selucid's pill (메인 화면, 연결 끊기, 세션 종료): at once, the
    /// glass comes on over the whole picture, lit wide in the last picture's colour, and the picture fades
    /// into it; the colour then draws back to the middle and is gone, and grey drops are what is left while
    /// the session ends (`then` does the ending, once the picture has faded).
    /// In macOS full screen none of this can be shown: the window leaves it first, with the system's own motion.
    private func washOut(_ w: NSWindow?, colour: (() -> NSColor?)? = nil, then: @escaping () -> Void) {
        guard let w, w.isVisible, w.alphaValue > 0.5, stage == nil, parkedMain != nil, !GlassStage.reduced else { then(); return }
        if w.styleMask.contains(.fullScreen) {
            var seen: NSObjectProtocol?
            var done = false
            let go = { [weak self] in
                guard !done else { return }
                done = true
                if let seen { NotificationCenter.default.removeObserver(seen) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard let self else { then(); return }
                    if w.styleMask.contains(.fullScreen) { then() } else { self.washOut(w, colour: colour, then: then) }
                }
            }
            seen = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { _ in go() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { go() }
            w.toggleFullScreen(nil)
            return
        }
        let s = GlassStage(frame: w.frame)
        stage = s
        s.light.radius = w.styleMask.contains(.titled) ? GlassStage.radius : 0
        s.light.flood((colour ?? { [weak self] in self?.pictureColour() })() ?? GlassLight.grey)
        s.show(under: w)
        let see = SeeThrough(w)
        Fade.view(Self.frameView(w), to: 0, 0.7) { [weak self] in
            if w.isVisible { w.alphaValue = 0 }
            see.restore()
            if self?.stage === s { s.light.gather() }
            then()
        }
    }

    /// The stream window is closing: the glass (in its place, lit wide in the last picture's colour) goes to
    /// where the main window was while its light draws back into drops and turns grey, and what is on the
    /// main window comes in as the glass fades (then, after "메인 화면", on to the first screen)
    private func turnBack(from stream: NSWindow) {
        let home = homeAfterClose
        homeAfterClose = false
        let goHome = { if home { DispatchQueue.main.async { MoonlightSide.shared.onBack() } } }
        let colour = stage == nil ? pictureColour() : nil
        stopWaiting()
        let waiting = stage
        stage = nil
        Self.frameView(stream)?.alphaValue = 1
        stream.ignoresMouseEvents = false
        guard let (main, before) = parkedMain else { waiting?.orderOut(nil); goHome(); return }
        parkedMain = nil
        guard !GlassStage.reduced, waiting != nil || (!stream.styleMask.contains(.fullScreen) && stream.isVisible) else {
            waiting?.orderOut(nil)
            main.alphaValue = 1
            main.makeKeyAndOrderFront(nil)
            goHome()
            return
        }
        // the glass: the one the stream was waiting on or faded into, else one where the stream window is
        // (which goes at once)
        let s = waiting ?? GlassStage(frame: stream.frame)
        if waiting == nil {
            s.light.flood(colour ?? GlassLight.grey)
            s.orderFront(nil)
        }
        stage = s
        s.light.radius = GlassStage.radius
        // (the colour, if it is still spread, draws back first: the glass goes home with its grey drops)
        s.light.gather { [weak self] in
          guard let self, self.stage === s else { return }
          FrameSpring.run(s, to: before, response: 0.7, damping: 0.86) { [weak self] in
            guard let self, self.stage === s else { return }
            main.setFrame(before, display: false)
            main.contentView?.alphaValue = 1
            main.alphaValue = 0
            main.makeKeyAndOrderFront(nil)
            Fade.window(main, to: 1, 0.45) { [weak self] in
                s.orderOut(nil)
                if self?.stage === s { self?.stage = nil }
                goHome()
            }
          }
        }
    }

    /// For trying the way in and out with no computer to stream from (`defaults write app.selucid stageDemo
    /// -bool YES`, then `kill -USR1` the app while Moonlight's main window is up): a made-up window stands in
    /// for the stream window. It "has its first picture" after a few seconds and is closed a few seconds later.
    func demo() {
        guard parkedMain == nil, stage == nil, MoonlightSide.shared.mainWindow?.isVisible == true else { return }
        let tint = NSColor(srgbRed: 0.86, green: 0.36, blue: 0.2, alpha: 1)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
                         styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.contentAspectRatio = NSSize(width: 16, height: 9)
        let picture = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        picture.wantsLayer = true
        let g = CAGradientLayer()
        g.colors = [tint.cgColor, NSColor(srgbRed: 0.5, green: 0.12, blue: 0.3, alpha: 1).cgColor]
        g.frame = picture.bounds
        g.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        picture.layer?.addSublayer(g)
        w.contentView = picture
        w.orderFront(nil)
        turnInto(w, colour: { tint })
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.pictureCame?() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak w] in
            guard let self, let w else { return }
            self.washOut(w, colour: { tint }) { [weak self] in
                self?.turnBack(from: w)
                w.orderOut(nil)
            }
        }
    }

    private func took(_ info: [AnyHashable: Any]) {
        guard let m = model else { return }
        let num = { (k: String) in (info[k] as? NSNumber)?.doubleValue ?? 0 }
        // Moonlight's numbers are for its last one-second window (its own overlay reads them the same way)
        let mbps = num("receivedBytes") * 8 / 1_000_000
        if abs(m.mbps - mbps) > 0.05 { m.mbps = mbps }
        let fps = Int(num("renderedFps").rounded())
        if m.fps != fps { m.fps = fps }
        let total = num("totalFrames")
        // (frames are being shown: the picture waited for on the glass has come, if that was not heard)
        if num("renderedFps") > 0 || total > 0 { pictureCame?() }
        let lost = total > 0 ? (num("networkDroppedFrames") + num("pacerDroppedFrames")) * 100 / total : 0
        if abs(m.dropped - lost) > 0.1 { m.dropped = lost }
        let jitter = num("networkJitterMs")
        if abs(m.jitter - jitter) > 0.1 { m.jitter = jitter }
        // the latency and the address only while the info is open (asking for them costs a little)
        if m.pillShown, m.open == .info, let c = controller {
            let sel = NSSelectorFromString("currentLatencyMs")
            if c.responds(to: sel) {
                typealias Latency = @convention(c) (AnyObject, Selector) -> Int
                let ms = unsafeBitCast(c.method(for: sel), to: Latency.self)(c, sel)
                if m.latency != ms { m.latency = max(ms, 0) }
            }
            if let a = c.perform(NSSelectorFromString("currentPreferredAddressForStatus"))?.takeUnretainedValue() as? String, a != m.address { m.address = a }
        }
    }

    /// Moonlight's own buttons, title, title bar pill and edge ball: Selucid's stand in for them
    private func hideMoonlightParts(_ w: NSWindow) {
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        // (a window without a title bar — borderless full screen — throws when asked for these)
        if w.styleMask.contains(.titled) { for a in w.titlebarAccessoryViewControllers { a.view.isHidden = true } }
        func walk(_ v: NSView) {
            for s in v.subviews {
                if NSStringFromClass(type(of: s)).contains("EdgeMenu") { s.isHidden = true }
                walk(s)
            }
        }
        if let content = w.contentView { walk(content) }
    }
}
