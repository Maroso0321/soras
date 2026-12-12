// Selucid: the scrcpy window. One window for the whole scrcpy side:
//
//   - the screen with the options (scrcpy.swift), where the first screen's window turned into it;
//   - when the mirror starts, the same window turns into the phone's picture, shaped like it;
//   - with "input only" it turns into a small pad that takes the keyboard and the mouse instead.
//
// Over the picture are the same glass controls as on the Android side (chrome.swift): a small handle
// at the top that grows into the pill, and whatever the pill opens is the pill itself growing. A
// phone's own top edge is used all the time (its notifications are pulled down from there), so in a
// window the handle and the window's three buttons get a thin strip of their own above the picture
// instead of lying over it; in full screen they come over the picture as usual.
//
// Mouse and keyboard on the picture go to the phone the way scrcpy's own client sends them
// (scrcpy_link.swift has the messages).

import AppKit
import AVFoundation
import SwiftUI

// MARK: - Moving a window like the glass moves

/// Calls `tick` once for every frame the screen shows, at whatever rate that screen runs now (60 times a
/// second on a 60 Hz screen, up to 120 on ProMotion, less when macOS lowers it), with the time that frame
/// will be on the screen. `tick` returns false to stop. (Apple's advice for motion drawn by hand: a display
/// link and the frame's target time, never a Timer at a fixed rate, which beats against the screen: some
/// frames get two steps, some none.) Given a window, it follows the screen that window is on.
final class DisplayTicker: NSObject {
    private var link: CADisplayLink?
    private let tick: (CFTimeInterval) -> Bool
    init(window: NSWindow? = nil, _ tick: @escaping (CFTimeInterval) -> Bool) {
        self.tick = tick
        super.init()
        if let w = window {
            link = w.displayLink(target: self, selector: #selector(step(_:)))
        } else {
            link = (NSScreen.main ?? NSScreen.screens.first)?.displayLink(target: self, selector: #selector(step(_:)))
        }
        link?.add(to: .main, forMode: .common)
    }
    @objc private func step(_ l: CADisplayLink) {
        if !tick(l.targetTimestamp) { stop() }
    }
    /// (also breaks the display link's hold on this object)
    func stop() { link?.invalidate(); link = nil }
    var isRunning: Bool { link != nil }
}

/// Takes a window to a frame with a spring: quick, and a little past the end before it settles.
enum FrameSpring {
    private static var running: [ObjectIdentifier: DisplayTicker] = [:]

    /// `with`: windows kept at the same frame all the way (the glass under a see-through window)
    static func run(_ w: NSWindow, to target: NSRect, response: Double = 0.44, damping: Double = 0.78,
                    with others: [NSWindow] = [], done: @escaping () -> Void = {}) {
        let id = ObjectIdentifier(w)
        running[id]?.stop(); running[id] = nil
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || w.frame == target {
            w.setFrame(target, display: true)
            for o in others { o.setFrame(target, display: true) }
            done(); return
        }
        let from = w.frame
        let began = CACurrentMediaTime()
        let omega = 2 * Double.pi / (response * SLOW), zeta = damping
        let wd = omega * (1 - zeta * zeta).squareRoot()
        let ticker = DisplayTicker(window: w) { now in
            let t = max(0, now - began)
            let env = exp(-zeta * omega * t)
            if env < 0.002 {
                running[id] = nil
                w.setFrame(target, display: true)
                for o in others { o.setFrame(target, display: true) }
                done()
                return false
            }
            let x = CGFloat(1 - env * (cos(wd * t) + zeta * omega / wd * sin(wd * t)))
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * x }
            let r = NSRect(x: mix(from.minX, target.minX), y: mix(from.minY, target.minY),
                           width: max(mix(from.width, target.width), 40), height: max(mix(from.height, target.height), 40))
            w.setFrame(r, display: true)
            for o in others { o.setFrame(r, display: true) }
            return true
        }
        running[id] = ticker
    }
    /// The window is left where it is now (its `done` is not called)
    static func stop(_ w: NSWindow) {
        let id = ObjectIdentifier(w)
        running[id]?.stop(); running[id] = nil
    }
}

/// A number from 0 to 1 on a spring (past 1 and back, if the damping lets it), handed to `step` on every frame
enum ValueSpring {
    private static var running: [ObjectIdentifier: DisplayTicker] = [:]

    /// `until`: how much of the way may be left when it stops (it is taken to exactly 1 then)
    static func run(_ key: AnyObject, response: Double, damping: Double, until: Double = 0.002,
                    step: @escaping (CGFloat) -> Void, done: @escaping () -> Void = {}) {
        let id = ObjectIdentifier(key)
        running[id]?.stop(); running[id] = nil
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { step(1); done(); return }
        let began = CACurrentMediaTime()
        let omega = 2 * Double.pi / (response * SLOW), zeta = min(damping, 0.999)
        let wd = omega * (1 - zeta * zeta).squareRoot()
        let ticker = DisplayTicker(window: key as? NSWindow) { now in
            let t = max(0, now - began)
            let env = exp(-zeta * omega * t)
            if env < until {
                running[id] = nil
                step(1); done()
                return false
            }
            step(CGFloat(1 - env * (cos(wd * t) + zeta * omega / wd * sin(wd * t))))
            return true
        }
        running[id] = ticker
    }
    static func isRunning(_ key: AnyObject) -> Bool { running[ObjectIdentifier(key)] != nil }
    /// Stops where it is (neither `step` nor `done` is called again)
    static func stop(_ key: AnyObject) {
        let id = ObjectIdentifier(key)
        running[id]?.stop(); running[id] = nil
    }
}

/// For testing how smooth the motions are (off unless `defaults write app.selucid frameWatch -bool YES`):
/// a display link that notes every time the main thread let a frame of the screen go by, with how long it
/// was late, in ~/Library/Logs/Soras-frames.log. ("late" = more than 1.5 frames since the last call.)
enum FrameWatch {
    private static var ticker: DisplayTicker?
    private static var last: CFTimeInterval = 0
    private static var out: FileHandle?
    static func startIfAsked() {
        guard UserDefaults.standard.bool(forKey: "frameWatch"), ticker == nil else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Soras-frames.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        out = try? FileHandle(forWritingTo: url)
        let hz = Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
        write(String(format: "start %.0f Hz\n", hz))
        ticker = DisplayTicker { _ in
            let now = CACurrentMediaTime()
            let per = 1 / Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
            if last > 0, now - last > per * 1.5 {
                write(String(format: "%.3f late %.1f ms (%d frames)\n", Date().timeIntervalSince1970, (now - last) * 1000,
                             Int(((now - last) / per).rounded()) - 1))
            }
            last = now
            return true
        }
    }
    /// A line of its own in the log (what is about to happen), to tell the motions apart
    static func mark(_ what: String) {
        guard ticker != nil else { return }
        write(String(format: "%.3f mark %@\n", Date().timeIntervalSince1970, what))
    }
    private static func write(_ s: String) { out?.write(s.data(using: .utf8)!) }
}

// MARK: - The borderless full screen's motion

/// A view with a picture in it that can be held where it is on the screen while its window moves around it
protocol CoverPicture: NSView {
    /// Where the picture is kept, on the screen (nil: where it belongs in the view)
    var held: CGRect? { get set }
    /// Where the picture belongs in the view as the view is now
    func restRect() -> CGRect
}

extension CoverPicture {
    /// Where the picture is to be drawn now, in the view
    func heldRect() -> CGRect? {
        guard let h = held, let w = window else { return nil }
        return convert(w.convertFromScreen(h), from: nil)
    }
    func onScreen(_ r: CGRect) -> CGRect { window?.convertToScreen(convert(r, to: nil)) ?? r }
}

/// What is around the picture while the window is on its way: Liquid Glass (the window is see-through for
/// that long), with black coming over it as the picture takes the display
final class CoverGlass: NSView {
    private let glass = NSGlassEffectView()
    private let black = NSView()
    /// 0 = glass, 1 = black
    var shade: CGFloat = 0 { didSet { black.alphaValue = min(max(shade, 0), 1) } }

    init(under v: NSView) {
        super.init(frame: v.bounds)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        glass.cornerRadius = 0
        GlassLook.dress(glass)         // (see-through, and the same whatever look is set: glass_stage.swift)
        black.wantsLayer = true
        black.layer?.backgroundColor = NSColor.black.cgColor
        black.alphaValue = 0
        for s in [glass, black] as [NSView] {
            s.frame = bounds
            s.autoresizingMask = [.width, .height]
            addSubview(s)
        }
        v.addSubview(self, positioned: .below, relativeTo: nil)
        layer?.zPosition = -1          // under the picture, which is a layer of the view itself
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The borderless full screen, with its motion (the Soras picture window, scrcpy's window):
///  in:  the window's edges go out to the display's while the picture stays as it is (what is new is glass),
///       and once they are there the picture grows into its place, a little past it and back, like jelly
///  out: the same backwards
enum CoverMotion {
    private static func mix(_ a: CGRect, _ b: CGRect, _ x: CGFloat) -> CGRect {
        func m(_ p: CGFloat, _ q: CGFloat) -> CGFloat { p + (q - p) * x }
        return CGRect(x: m(a.minX, b.minX), y: m(a.minY, b.minY), width: max(m(a.width, b.width), 1), height: max(m(a.height, b.height), 1))
    }
    private static func place(_ v: CoverPicture, _ r: CGRect) {
        v.held = r
        v.needsLayout = true
        v.layoutSubtreeIfNeeded()
    }
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The window is already borderless and see-through, and `v.held` is where the picture was.
    /// What comes back ends it at once, wherever it is (`done` is called then too; once it is over it does nothing).
    @discardableResult
    static func grow(_ w: NSWindow, _ v: CoverPicture, to display: NSRect, done: @escaping () -> Void) -> () -> Void {
        let glass = CoverGlass(under: v)
        let back = v.layer?.backgroundColor
        v.layer?.backgroundColor = .clear
        let from = w.frame
        var over = false
        let finish = {
            guard !over else { return }
            over = true
            ValueSpring.stop(w)
            v.held = nil
            v.layer?.backgroundColor = back
            glass.removeFromSuperview()
            v.needsLayout = true
            done()
        }
        ValueSpring.run(w, response: 0.46, damping: 0.94, until: 0.012, step: { x in
            w.setFrame(mix(from, display, x), display: true)
        }, done: {
            guard let a = v.held else { finish(); return }
            v.held = nil
            let b = v.onScreen(v.restRect())
            place(v, a)
            ValueSpring.run(w, response: 0.42, damping: 0.5, step: { x in
                place(v, mix(a, b, x))
                glass.shade = x * 1.4
            }, done: finish)
        })
        return finish
    }

    /// The window still covers the display. `beforeFrame`: the picture is small again, the edges are about to
    /// come in (the menu bar and the Dock may come back)
    @discardableResult
    static func shrink(_ w: NSWindow, _ v: CoverPicture, to frame: NSRect, beforeFrame: @escaping () -> Void,
                       done: @escaping () -> Void) -> () -> Void {
        let glass = CoverGlass(under: v)
        glass.shade = 1
        let back = v.layer?.backgroundColor
        v.layer?.backgroundColor = .clear
        var over = false
        let finish = {
            guard !over else { return }
            over = true
            ValueSpring.stop(w)
            v.held = nil
            v.layer?.backgroundColor = back
            glass.removeFromSuperview()
            v.needsLayout = true
            done()
        }
        let a = v.onScreen(v.restRect())
        // where the picture will be in the window: as large as it fits, in its own shape
        let shape = a.width / max(a.height, 1)
        let bw = min(frame.width, frame.height * shape), bh = bw / shape
        let b = CGRect(x: frame.midX - bw / 2, y: frame.midY - bh / 2, width: bw, height: bh)
        ValueSpring.run(w, response: 0.42, damping: 0.62, until: 0.02, step: { x in
            place(v, mix(a, b, x))
            glass.shade = 1 - x * 1.6
        }, done: {
            place(v, b)
            glass.shade = 0
            beforeFrame()
            let from = w.frame
            ValueSpring.run(w, response: 0.46, damping: 0.94, until: 0.012, step: { x in
                w.setFrame(mix(from, frame, x), display: true)
            }, done: finish)
        })
        return finish
    }
}

// MARK: - Chrome model

enum MirrorPanel { case info, options }
enum MirrorPage: Equatable { case root, power }

/// Same design as the Soras window's pill (chrome.swift): pieces of glass under the pill for the
/// connection info and the volume; the options and the power menu are the pill itself grown big.
final class MirrorChrome: ObservableObject {
    /// Height of a strip above the picture in a window. None any more: as in the Soras window the picture
    /// fills the window, and the title bar comes over it as glass when the pointer is at the top.
    static let strip: CGFloat = 0
    /// How far down from the top the pointer brings the title bar (in a window: drags the window)
    static let barZone = ChromeController.barZone
    static let spring = ChromeModel.spring

    @Published var handleShown = true
    @Published var pillShown = false
    /// The window's buttons and the phone's name, over the picture (the pointer is at the top)
    @Published var barShown = false
    @Published private(set) var open: MirrorPanel?
    @Published private(set) var soundOpen = false
    /// What the pill shows: itself (with what is open), or the power menu it turned into
    @Published private(set) var page = MirrorPage.root
    /// A page slides in from the right (and back out to it)
    @Published private(set) var forward = true
    /// The options have filled in with plain dark (no glass); they drain back to glass before they close
    @Published private(set) var solid = false
    /// Width of the pill; the pieces under it are exactly as wide
    @Published var pillWidth: CGFloat = 300
    /// "Really end?" is up in the middle
    @Published private(set) var asking = false
    @Published var viewSize = CGSize(width: 400, height: 800)
    /// A normal window, not full screen
    @Published var windowed = true
    /// Covering a display with a notch: the strip beside it (nothing of ours goes under the notch)
    @Published var topInset: CGFloat = 0
    @Published var tab = ScrcpyTab.video

    // where the controls are, in the hosting view's coordinates (origin top-left); set by SwiftUI
    var blockFrame = CGRect.zero, barFrame = CGRect.zero
    var windowAction: (WindowAction) -> Void = { _ in }
    var backToStart: () -> Void = {}
    private var solidWork: DispatchWorkItem?

    var expanded: Bool { open != nil || soundOpen || page != .root }
    /// One piece (the options, the power menu) instead of the pill and the pieces under it
    var onePiece: Bool { page != .root || open == .options }
    var optionsUp: Bool { open == .options && page == .root }
    var interactiveRects: [CGRect] {
        if asking { return [CGRect(origin: .zero, size: viewSize)] }
        var r: [CGRect] = []
        if pillShown { r.append(blockFrame) }
        if barShown { r.append(barFrame) }
        return r
    }

    /// Anything that takes the options away: their dark drains out first, then the change runs
    private func leavingOptions(_ body: @escaping () -> Void) {
        solidWork?.cancel(); solidWork = nil
        guard solid else { body(); return }
        withAnimation(.easeOut(duration: 0.24 * SLOW)) { solid = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22 * SLOW, execute: body)
    }
    /// The options just came up as glass: a moment later they fill in
    private func settleOptions() {
        solidWork?.cancel(); solidWork = nil
        guard optionsUp, !solid else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.optionsUp else { return }
            withAnimation(.easeInOut(duration: 0.5 * SLOW)) { self.solid = true }
        }
        solidWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45 * SLOW, execute: w)
    }

    func toggle(_ p: MirrorPanel) {
        let to: MirrorPanel? = open == p && page == .root ? nil : p
        leavingOptions {
            withAnimation(Self.spring) { self.open = to; self.page = .root }
            self.settleOptions()
        }
    }
    func go(_ p: MirrorPage) {
        guard p != page else { return }
        leavingOptions {
            // the way a page leaves is fixed when it was last drawn: the direction first, the change a moment later
            self.forward = p != .root
            DispatchQueue.main.async {
                withAnimation(Self.spring) { self.page = p }
                self.settleOptions()
            }
        }
    }
    func toggleSound() { withAnimation(Self.spring) { soundOpen.toggle() } }
    func collapse(hidePill: Bool = false) {
        leavingOptions {
            withAnimation(Self.spring) {
                self.open = nil; self.soundOpen = false; self.page = .root
                if hidePill { self.pillShown = false }
            }
        }
    }
    /// The power button: the pill turns into the power menu
    func askEnd() {
        guard !asking else { return }
        if !pillShown { withAnimation(Self.spring) { pillShown = true } }
        go(.power)
    }
    /// "End" in the power menu: only now the question comes up in the middle
    func askEndForSure() {
        guard !asking else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { asking = true }
    }
    func answer() {
        guard asking else { return }
        withAnimation(.easeOut(duration: 0.18)) { asking = false }
    }
}

// MARK: - Chrome views

struct MirrorChromeRoot: View {
    @ObservedObject var c: MirrorChrome
    @ObservedObject var m: ScrcpyModel
    @Namespace private var ns

    // (made again when the language changes: this view's own texts, and everything under it)
    @ObservedObject var language = Lang.shared
    var body: some View { languageBody.followsLanguage() }

    @ViewBuilder private var languageBody: some View {
        ZStack(alignment: .top) {
            if m.stage == .pad || (m.stage == .setup && m.started?.hasVideo == false) {
                PadFace(m: m).transition(.opacity)
            }
            MirrorTitleBar(c: c, name: m.running)
            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 8) {
                    if c.pillShown {
                        MirrorStack(c: c, m: m, ns: ns)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("mirror")) } action: { c.blockFrame = $0 }
                    } else if c.handleShown && !(c.barShown && MirrorTitleBar.nameCrosses(c.viewSize.width)) {
                        Color.clear
                            .frame(width: 44, height: 5)
                            .glassEffect(.regular.tint(Color.ink.opacity(0.45)), in: .capsule)
                            .glassEffectID("pill", in: ns)
                    }
                }
            }
            .padding(.top, c.topInset + (c.pillShown ? 4 : 6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { c.viewSize = $0 }
        .overlay(alignment: .bottomLeading) {
            if !m.notices.isEmpty {
                NoticeView(lines: m.notices)
                    .transition(.scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity))
                    .padding(14)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if c.asking { MirrorEndCard(c: c, m: m) }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: m.notices)
        .animation(.easeInOut(duration: 0.25), value: m.stage)
        .coordinateSpace(name: "mirror")
        .ignoresSafeArea()
    }
}

extension MirrorTitleBar {
    /// Room for the phone's name: beside the handle if there is enough, else all the way across
    static func nameRoom(_ width: CGFloat) -> CGFloat {
        let beside = width / 2 - 70 - 92
        return beside >= 120 ? beside : max(width - 92 - 14, 0)
    }
    static func nameCrosses(_ width: CGFloat) -> Bool { width / 2 - 70 - 92 < 120 }
}

/// The same title bar as the Soras window's (TitleBarView): nothing until the pointer comes to the top;
/// then glass that fades out downwards, the window's three buttons and, beside them, the phone's name.
struct MirrorTitleBar: View {
    @ObservedObject var c: MirrorChrome
    var name: String
    var body: some View {
        let solid: CGFloat = c.topInset > 0 ? c.topInset : 30
        ZStack(alignment: .top) {
            if c.barShown {
                Color.clear
                    .frame(maxWidth: .infinity).frame(height: solid + 34)
                    .glassEffect(.regular, in: .rect)
                    .mask(LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(0.85), location: solid / (solid + 34) * 0.7),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
                HStack(spacing: 12) {
                    TrafficLights(windowed: c.windowed) { c.windowAction($0) }
                    // beside the handle in the middle; a narrow window (a phone held upright) has no room there,
                    // so the name goes across and the handle steps aside while the bar is up
                    NameChip(text: name)
                        .frame(maxWidth: MirrorTitleBar.nameRoom(c.viewSize.width), alignment: .leading)
                    Spacer(minLength: 0)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("mirror")) } action: {
                    // clicks are taken by the buttons and the name, not by the empty rest of the bar
                    c.barFrame = CGRect(x: 0, y: $0.minY, width: min($0.width, c.viewSize.width / 2 - 70), height: $0.height)
                }
                .padding(.horizontal, 14)
                .frame(height: solid + 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .animation(.easeInOut(duration: 0.2), value: c.barShown)
        .animation(.easeInOut(duration: 0.15), value: c.pillShown)
    }
}

/// Input only: there is no picture, so the window says what it does
struct PadFace: View {
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        let mouse = m.started?.mouseMode == "uhid"
        ZStack {
            Color.selucidGrey
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    Image(systemName: "keyboard").font(.system(size: 21, weight: .medium))
                    if mouse { Image(systemName: "computermouse").font(.system(size: 19, weight: .medium)) }
                }
                .foregroundStyle(Color.ink.opacity(m.captured ? 1 : 0.94))
                .frame(width: 84, height: 84)
                .background(Circle().fill(Color.ink.opacity(m.captured ? 0.16 : 0.05)))
                .glassEffect(.regular, in: .circle)
                .padding(.bottom, 16)
                Text(m.captured ? T("휴대폰을 조작하는 중") : T("입력 전용")).font(.system(size: 18, weight: .semibold))
                Text(line(mouse)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 7)
            }
            .padding(.top, 14).padding(.horizontal, 30)
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: m.captured)
    }
    private func line(_ mouse: Bool) -> String {
        if m.started?.keyboardMode == "disabled" && !mouse { return T("키보드와 마우스가 모두 ‘사용 안 함’으로 되어 있습니다.") }
        if !mouse { return T("이 창이 앞에 있는 동안 키보드로 누른 키가 휴대폰으로 갑니다.") }
        return m.captured ? T("키보드와 마우스가 휴대폰으로 가고 있습니다.\n⌃⌥를 함께 눌렀다 떼면 풀립니다.")
                          : T("이 창을 클릭하면 이 Mac의 키보드와 마우스가 휴대폰으로 갑니다.\n화면은 휴대폰에서 봅니다.")
    }
}

/// The pill (always the same piece, so it grows into the options and the power menu), and the
/// pieces of glass under it
struct MirrorStack: View {
    @ObservedObject var c: MirrorChrome
    @ObservedObject var m: ScrcpyModel
    var ns: Namespace.ID
    var body: some View {
        VStack(spacing: ControlStack.gap) {
            MirrorBlock(c: c, m: m).glassEffectID("pill", in: ns)
            if !c.onePiece {
                if c.soundOpen && m.hasSound {
                    MirrorSoundRow(m: m)
                        .padding(.horizontal, 10).frame(height: 50)
                        .frame(width: c.pillWidth)
                        .glassEffect(.regular, in: .capsule)
                        .glassEffectID("sound", in: ns)
                }
                if c.open == .info { MirrorInfoBlocks(c: c, m: m, ns: ns) }
            }
        }
        .fixedSize()
    }
}

/// The pill and what it grows into. The options arrive as glass and then turn plain dark (no glass,
/// no tint) so their small text reads like a normal window.
struct MirrorBlock: View {
    @ObservedObject var c: MirrorChrome
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: c.onePiece ? 24 : 20, style: .continuous)
        let solid = c.solid
        ZStack(alignment: .top) {
            switch c.page {
            case .root: MirrorRootPage(c: c, m: m).transition(slide)
            case .power: MirrorPowerPage(c: c, m: m).transition(slide)
            }
        }
        .background { shape.fill(ControlBlock.dark).opacity(solid ? 1 : 0) }
        .overlay { shape.strokeBorder(Color.ink.opacity(solid ? 0.09 : 0), lineWidth: 1).allowsHitTesting(false) }
        .clipShape(shape)
        .glassEffect(solid ? .identity : .regular, in: shape)
        .shadow(color: .black.opacity(solid ? 0.45 : 0), radius: 18, y: 6)
    }
    private var slide: AnyTransition {
        c.forward
            ? .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity))
            : .asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .move(edge: .trailing).combined(with: .opacity))
    }
}

/// The pill; with the options up it sits at the top of them, its volume bar opened out beside the
/// speaker and the power button opened out at the right (as far as the window leaves room)
struct MirrorRootPage: View {
    @ObservedObject var c: MirrorChrome
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        let options = c.open == .options
        let pieces = c.soundOpen || c.open == .info
        let width = c.viewSize.width
        let optWidth = min(640, max(width - 16, 260))
        // room beside the pill: first for the power menu (both sides, so the pill stays in the middle), then the volume bar
        let base = c.pillWidth
        let chipsWidth: CGFloat = 3 * 30 + 2 * 6 + 10
        var chips = options && optWidth - base - 2 * chipsWidth - 96 >= 70
        var volume = !options || !m.hasSound ? 0 : min(190, optWidth - base - (chips ? 2 * chipsWidth : 0) - 96)
        if options && m.hasSound && volume < 70 && chips { chips = false; volume = min(190, optWidth - base - 96) }
        if volume < 70 { volume = 0 }
        return VStack(spacing: 0) {
            MirrorPillRow(c: c, m: m, narrow: width < 440, volume: volume, powerInPill: !chips)
                .frame(minWidth: !options && pieces ? min(ControlStack.piecesMin, width - 16) : nil)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                    if !options, abs(c.pillWidth - w) > 0.5 { c.pillWidth = w }
                }
                .frame(width: options ? optWidth : nil)
                .overlay(alignment: .trailing) {
                    if chips {
                        HStack(spacing: 6) {
                            PowerChip(symbol: "arrow.uturn.backward", title: nil) { c.toggle(.options) }
                                .help(T("돌아가기")).accessibilityLabel(T("돌아가기"))
                            PowerChip(symbol: "power", title: nil, danger: true) { c.askEndForSure() }
                                .help(MirrorPowerPage.endTitle(m)).accessibilityLabel(MirrorPowerPage.endTitle(m))
                            PowerChip(symbol: "house.fill", title: nil) { c.collapse(); c.backToStart() }
                                .help(T("메인 화면")).accessibilityLabel(T("메인 화면"))
                        }
                        .padding(.trailing, 10)
                        .transition(.opacity)
                    }
                }
            if options {
                MirrorOptions(c: c, m: m)
                    .frame(width: optWidth, height: min(470, max(c.viewSize.height - 76, 200)))
                    .transition(.opacity)
            }
        }
        .fixedSize()
    }
}

/// The power menu the pill turns into: back at the top, then the ways out
struct MirrorPowerPage: View {
    @ObservedObject var c: MirrorChrome
    @ObservedObject var m: ScrcpyModel
    static func endTitle(_ m: ScrcpyModel) -> String { m.stage == .pad ? T("입력 종료") : T("미러링 종료") }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BackButton { c.go(.root) }
                Text(T("돌아가기")).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Circle().fill(m.dotColor).frame(width: 7, height: 7)
                Text(m.shortSummary).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.leading, 8).padding(.trailing, 12).frame(height: 44)
            Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1).padding(.horizontal, 12)
            VStack(spacing: 2) {
                PowerRow(symbol: "power", title: MirrorPowerPage.endTitle(m), danger: true) { c.askEndForSure() }
                PowerRow(symbol: "house.fill", title: T("메인 화면")) { c.collapse(); c.backToStart() }
            }
            .padding(6)
        }
        .frame(width: max(c.pillWidth, 240))
    }
}

/// The pill itself: status · sound · the phone's three buttons · options · end
struct MirrorPillRow: View {
    @ObservedObject var c: MirrorChrome
    @ObservedObject var m: ScrcpyModel
    var narrow: Bool
    /// Width of the volume bar opened out beside the speaker (0 = none)
    var volume: CGFloat = 0
    var powerInPill = true
    @State private var overSound = false
    var body: some View {
        let muted = m.muted
        let options = c.open == .options
        HStack(spacing: 2) {
            PillButton(active: c.open == .info) { c.toggle(.info) } label: {
                PillStatus(dot: m.dotColor, text: narrow ? m.shortSummary : m.summary,
                           widest: narrow ? m.shortWidest : m.summaryWidest)
            }
            .help(T("연결 정보")).accessibilityLabel(T("연결 정보"))
            if m.hasSound {
                HStack(spacing: 0) {
                    MirrorMuteButton(m: m)
                    if volume > 0 {
                        HStack(spacing: 8) {
                            MirrorVolumeSlider(m: m).frame(width: volume)
                            MirrorVolumeText(m: m)
                        }
                        .padding(.leading, 2).padding(.trailing, 12)
                        .transition(.opacity.combined(with: .scale(scale: 0.3, anchor: .leading)))
                    } else if !options && (overSound || c.soundOpen) {
                        Button { c.toggleSound() } label: {
                            Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .bold))
                                .rotationEffect(.degrees(c.soundOpen ? 180 : 0))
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
                .frame(minWidth: (c.soundOpen || c.open == .info) && volume == 0 ? PillStatus.soundRoom : nil)
                .background(Capsule().fill(muted ? ChromeModel.mutedRed.opacity(overSound ? 0.34 : 0.22)
                                                 : Color.ink.opacity(c.soundOpen || volume > 0 ? 0.22 : overSound ? 0.12 : 0)))
                .onHover { inside in withAnimation(MirrorChrome.spring) { overSound = inside } }
            }
            // window <-> full screen (whichever kind the options chose)
            if m.stage != .pad {
                PillButton { c.windowAction(.fullscreen) } label: {
                    Image(systemName: c.windowed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 12.5, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
                .help(c.windowed ? T("전체 화면") : T("창으로 보기")).accessibilityLabel(c.windowed ? T("전체 화면") : T("창으로 보기"))
            }
            if m.started?.hasControl == true {
                phoneKey("arrowtriangle.backward", T("뒤로"), Ctl.back)
                phoneKey("circle", T("홈"), Ctl.home)
                phoneKey("square", T("최근 앱"), Ctl.appSwitch)
            }
            PillButton(active: options) { c.toggle(.options) } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 13, weight: .medium))
                    .rotationEffect(.degrees(options ? 90 : 0))
            }
            .help(T("scrcpy 옵션")).accessibilityLabel(T("scrcpy 옵션"))
            if powerInPill {
                PillButton { c.askEnd() } label: {
                    Image(systemName: "power").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ChromeModel.mutedRed)
                }
                .help(T("종료 · 메인 화면")).accessibilityLabel(T("종료 · 메인 화면"))
                .transition(.opacity.combined(with: .scale(scale: 0.5)))
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 40)
        .animation(.easeInOut(duration: 0.25), value: muted)
        .animation(MirrorChrome.spring, value: volume > 0)
        .animation(MirrorChrome.spring, value: powerInPill)
    }

    private func phoneKey(_ symbol: String, _ name: String, _ key: Int) -> some View {
        PillButton { m.tap(key) } label: {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .bold))
        }
        .help(name).accessibilityLabel(name)
    }
}

struct MirrorMuteButton: View {
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        let muted = m.muted
        Button { m.muted.toggle() } label: {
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

struct MirrorVolumeSlider: View {
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        Slider(value: Binding(get: { Double(m.volume) }, set: { m.volume = Float($0) }), in: 0...1) { editing in
            if !editing { m.keepVolume() }
        }
        .tint(m.muted ? ChromeModel.mutedRed : Color.ink)
        .disabled(m.muted)
    }
}

struct MirrorVolumeText: View {
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        Text(m.muted ? T("음소거") : "\(Int((m.volume * 100).rounded()))%")
            .font(.system(size: 12.5, weight: .medium)).monospacedDigit()
            .foregroundStyle(m.muted ? ChromeModel.mutedRed : Color.ink)
            .frame(width: 44, alignment: .trailing)
    }
}

/// The volume piece under the pill: speaker (mute), bar, value
struct MirrorSoundRow: View {
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        let muted = m.muted, red = ChromeModel.mutedRed
        HStack(spacing: 10) {
            Button { m.muted.toggle() } label: {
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
            MirrorVolumeSlider(m: m).frame(maxWidth: .infinity)
            MirrorVolumeText(m: m)
        }
        .animation(.easeInOut(duration: 0.25), value: muted)
    }
}

/// Connection info in pieces: the phone and the cable / the picture / sound and input
struct MirrorInfoBlocks: View {
    @ObservedObject var c: MirrorChrome
    @ObservedObject var m: ScrcpyModel
    var ns: Namespace.ID
    var body: some View {
        let width = c.pillWidth
        VStack(spacing: ControlStack.gap) {
            GlassBlock(width: width, padding: 14) {
                VStack(spacing: 0) {
                    row(T("기기"), m.running)
                    row(T("연결"), m.linkText, last: m.usb.isEmpty && m.screen.isEmpty)
                    if !m.usb.isEmpty { row(T("USB 연결"), m.usb, last: m.screen.isEmpty) }
                    if !m.screen.isEmpty { row(T("현재 화면"), m.screen, last: true) }
                }
            }
            .glassEffectID("info-phone", in: ns)
            if m.started?.hasVideo == true {
                GlassBlock(width: width, padding: 14) {
                    VStack(spacing: 0) {
                        row(T("받는 영상"), m.videoSize == .zero ? "–" :
                            "\(Int(m.videoSize.width))×\(Int(m.videoSize.height))" + (m.codec.isEmpty ? "" : " · " + m.codec))
                        row(T("프레임 · 전송량"), "\(m.fps) fps · " + String(format: "%.1f Mbps", m.mbps), last: !m.recording)
                        if m.recording { row(T("녹화"), T("저장하는 중"), last: true) }
                    }
                }
                .glassEffectID("info-video", in: ns)
            }
            GlassBlock(width: width, padding: 14) {
                VStack(spacing: 0) {
                    row(T("소리"), m.hasSound ? T("48 kHz 스테레오 (무압축)") : T("받지 않음"), last: m.started?.hasControl != true)
                    if let o = m.started, o.hasControl {
                        row(T("키보드 · 마우스"), Self.mode(o.keyboardMode) + " · " + Self.mode(o.mouseMode), last: true)
                    }
                }
            }
            .glassEffectID("info-input", in: ns)
        }
    }
    private static func mode(_ m: String) -> String { m == "disabled" ? T("사용 안 함") : m.uppercased() }
    private func row(_ name: String, _ value: String, last: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 8)
            Text(value.isEmpty ? "–" : value).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                .multilineTextAlignment(.trailing).lineLimit(2).minimumScaleFactor(0.8)
                .textSelection(.enabled)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Color.ink.opacity(0.08)).frame(height: 1) } }
    }
}

/// The options inside the pill. They belong to the start of a run, so a change is followed by
/// "connect again".
struct MirrorOptions: View {
    @ObservedObject var c: MirrorChrome
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        VStack(spacing: 0) {
            ScrcpyOptionsPanel(m: m, tab: $c.tab, narrow: c.viewSize.width < 520)
            Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1)
            HStack(spacing: 10) {
                ScrcpyPresetButton(m: m)
                Text(m.changed ? T("바꾼 옵션은 다시 연결하면 적용됩니다.") : T("옵션은 연결을 시작할 때 적용됩니다."))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { c.collapse(); m.restart() } label: {
                    Text(T("다시 연결")).font(.system(size: 12.5, weight: .semibold)).padding(.horizontal, 6).frame(height: 22)
                }
                .buttonStyle(.glassProminent)
                .disabled(!m.changed || m.phase != .running)
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
        }
        .font(.system(size: 12.5))
    }
}

/// "Really end?" in the middle, after "end" in the power menu. Esc or a click beside it = no.
struct MirrorEndCard: View {
    @ObservedObject var c: MirrorChrome
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture { c.answer() }
                .transition(.opacity)
            VStack(spacing: 0) {
                Image(systemName: "power")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(ChromeModel.mutedRed.opacity(0.88)))
                    .padding(.bottom, 18)
                Text(m.stage == .pad ? T("정말로 입력을 종료하시겠습니까?") : T("정말로 미러링을 종료하시겠습니까?"))
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 16)
                HStack(spacing: 10) {
                    choice(T("종료"), weight: .semibold) { c.answer(); c.collapse(); m.stop() }
                        .buttonStyle(.glassProminent).tint(ChromeModel.mutedRed)
                    choice(T("취소")) { c.answer() }
                        .buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 22).padding(.top, 24).padding(.bottom, 20)
            .frame(width: min(348, max(c.viewSize.width - 28, 200)))
            .glassEffect(.regular, in: .rect(cornerRadius: 26))
            .transition(.scale(scale: 0.88).combined(with: .opacity))
            .background(Button("") { c.answer() }.keyboardShortcut(.cancelAction).opacity(0))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func choice(_ title: String, weight: Font.Weight = .medium, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: weight)).frame(maxWidth: .infinity).frame(height: 26)
        }
    }
}

// MARK: - AppKit side of the chrome

/// Hosts the SwiftUI chrome over the whole picture; clicks go through wherever there is no control.
final class MirrorChromeHost: NSHostingView<MirrorChromeRoot> {
    weak var chrome: MirrorChrome?
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let chrome else { return nil }
        let p = convert(point, from: superview)
        let q = CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
        return chrome.interactiveRects.contains(where: { $0.contains(q) }) ? super.hitTest(point) : nil
    }
}

/// Decides from the pointer what to show, and when to hide it again (as ChromeController does)
final class MirrorChromeController {
    let c: MirrorChrome
    let host: MirrorChromeHost
    private var pillHide: DispatchWorkItem?, barHide: DispatchWorkItem?
    private var captured = false

    init(chrome: MirrorChrome, model: ScrcpyModel) {
        c = chrome
        host = MirrorChromeHost(rootView: MirrorChromeRoot(c: chrome, m: model))
        host.chrome = chrome
        host.sizingOptions = []
        host.safeAreaRegions = []
    }

    private var mayHide: Bool { !c.expanded }

    /// p: pointer in the mirror view, origin top-left
    func pointer(at p: CGPoint, in size: CGSize) {
        guard !captured else { return }
        let inset = c.topInset
        var onPill = CGRect(x: size.width / 2 - 70, y: inset, width: 140, height: 22).contains(p)
        if c.pillShown { onPill = onPill || c.blockFrame.insetBy(dx: -16, dy: -12).contains(p) }
        let onBar = !onPill && p.y >= 0 && p.y <= (inset > 0 ? inset : MirrorChrome.barZone)
        if onPill { showPill() } else if mayHide { hidePillSoon() }
        if onBar { showBar() } else if onPill { setBar(false) } else { hideBarSoon() }
    }

    func pointerLeft() {
        if mayHide { hidePillSoon() }
        hideBarSoon()
    }

    /// While the mouse and keyboard belong to the phone, no controls are drawn
    func setCaptured(_ on: Bool) {
        captured = on
        pillHide?.cancel(); pillHide = nil
        barHide?.cancel(); barHide = nil
        withAnimation(.easeOut(duration: 0.2)) { c.handleShown = !on }
        if on { c.answer(); c.collapse(hidePill: true); setBar(false) }
    }

    func closePanel() {
        guard c.expanded else { return }
        c.collapse()
        hidePillSoon()
    }

    func reset() {
        pillHide?.cancel(); pillHide = nil
        barHide?.cancel(); barHide = nil
        c.answer()
        c.collapse(hidePill: true)
        setBar(false)
    }

    /// A click on the handle: the pill comes out and stays until the pointer has been on it and left
    func openPill() { showPill() }

    private func showPill() {
        pillHide?.cancel(); pillHide = nil
        if !c.pillShown { withAnimation(MirrorChrome.spring) { c.pillShown = true } }
    }
    private func hidePillSoon() {
        guard c.pillShown, pillHide == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pillHide = nil
            guard self.mayHide else { return }
            self.c.collapse(hidePill: true)
        }
        pillHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    private func showBar() {
        barHide?.cancel(); barHide = nil
        setBar(true)
    }
    private func hideBarSoon() {
        guard c.barShown, barHide == nil else { return }
        let w = DispatchWorkItem { [weak self] in self?.barHide = nil; self?.setBar(false) }
        barHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
    private func setBar(_ on: Bool) {
        guard c.barShown != on else { return }
        withAnimation(.easeInOut(duration: 0.22)) { c.barShown = on }
    }
}

// MARK: - The picture, and what is done on it

final class MirrorView: NSView, CoverPicture {
    let m: ScrcpyModel
    let c: MirrorChrome
    var ctl: MirrorChromeController?
    private var tracking: NSTrackingArea?

    // what is held down on the phone right now
    private var touchButtons = 0                 // Android button bits (the mouse as touches)
    private var sdkKeys = Set<Int>()
    private var hidKeys: [UInt8] = []
    private var hidMods: UInt8 = 0
    private var hidButtons: UInt8 = 0
    private var meta = 0
    private var accX = 0.0, accY = 0.0, wheelX = 0.0, wheelY = 0.0
    private var comboArmed = false, comboDirty = false
    private var comboPoll: Timer?

    init(model: ScrcpyModel, chrome: MirrorChrome) {
        m = model; c = chrome
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 800))
        wantsLayer = true
        layer = CALayer(); layer!.backgroundColor = NSColor.black.cgColor
        model.videoLayer.frame = bounds
        layer!.addSublayer(model.videoLayer)
        registerForDraggedTypes([.fileURL])
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.letGo()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: where the picture is

    private var strip: CGFloat { c.windowed ? MirrorChrome.strip : 0 }

    /// The picture's place: as large as it fits, in its own shape. Covering a display with a notch, it
    /// stays out of the notch strip if it would reach into it.
    func videoRect() -> CGRect { heldRect() ?? restRect() }
    /// (held on the screen while the borderless full screen is on its way: CoverMotion)
    var held: CGRect?
    func restRect() -> CGRect {
        func fit(_ area: CGRect) -> CGRect {
            let v = m.videoSize
            guard v.width > 0, v.height > 0 else { return area }
            let a = v.width / v.height
            let w = min(area.width, area.height * a), h = w / a
            return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
        }
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height - strip, 1))
        let r = fit(area), inset = c.topInset
        if inset > 0, r.maxY > area.maxY - inset + 0.5 {
            return fit(CGRect(x: 0, y: 0, width: area.width, height: max(area.height - inset, 1)))
        }
        return r
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        m.videoLayer.frame = videoRect()
        m.videoLayer.isHidden = m.started?.hasVideo == false
        CATransaction.commit()
    }

    /// Pointer position with the origin at the top-left, like the chrome's own coordinates
    private func chromePoint(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }
    /// The same place on the phone's screen (nil outside the picture, unless clamped)
    private func phonePoint(_ e: NSEvent, clamp: Bool) -> (x: Int, y: Int, w: Int, h: Int)? {
        let v = m.videoSize
        guard v.width > 0, v.height > 0 else { return nil }
        let p = convert(e.locationInWindow, from: nil), r = videoRect()
        if !clamp && !r.contains(p) { return nil }
        let x = (p.x - r.minX) / r.width * v.width, y = (r.maxY - p.y) / r.height * v.height
        return (Int(min(max(x, 0), v.width - 1)), Int(min(max(y, 0), v.height - 1)), Int(v.width), Int(v.height))
    }

    private var keyboardMode: String { m.controls ? m.started?.keyboardMode ?? "disabled" : "disabled" }
    private var mouseMode: String { m.controls ? m.started?.mouseMode ?? "disabled" : "disabled" }

    // MARK: pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with e: NSEvent) { ctl?.pointer(at: chromePoint(e), in: bounds.size) }
    override func mouseExited(with e: NSEvent) { ctl?.pointerLeft() }
    override func mouseMoved(with e: NSEvent) {
        if m.captured { relative(e); return }
        ctl?.pointer(at: chromePoint(e), in: bounds.size)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func mouseDown(with e: NSEvent) {
        if m.captured { hidButton(0x01, down: true); return }
        // the handle opens the pill; in a window the top edge is the title bar (as in the Soras window):
        // it moves the window, a double click zooms it
        let p = chromePoint(e)
        if p.y <= c.topInset + 22, abs(p.x - bounds.width / 2) <= 70, !c.pillShown { ctl?.openPill(); return }
        if c.windowed, p.y <= MirrorChrome.barZone, !c.expanded {
            if e.clickCount == 2 { window?.zoom(nil) } else { window?.performDrag(with: e) }
            return
        }
        if c.expanded { ctl?.closePanel(); window?.makeFirstResponder(self); return }
        window?.makeFirstResponder(self)
        switch mouseMode {
        case "uhid": capture()
        case "sdk":
            guard let p = phonePoint(e, clamp: false) else { return }
            touchButtons |= 1
            m.send(Ctl.touch(0, x: p.x, y: p.y, w: p.w, h: p.h, pressed: true, button: 1, buttons: touchButtons))
        default:
            if m.stage == .pad, keyboardMode != "disabled" { break }
        }
    }
    override func mouseDragged(with e: NSEvent) {
        if m.captured { relative(e); return }
        guard touchButtons & 1 != 0, let p = phonePoint(e, clamp: true) else { return }
        m.send(Ctl.touch(2, x: p.x, y: p.y, w: p.w, h: p.h, pressed: true, button: 0, buttons: touchButtons))
    }
    override func mouseUp(with e: NSEvent) {
        if m.captured { hidButton(0x01, down: false); return }
        guard touchButtons & 1 != 0 else { return }
        touchButtons &= ~1
        if let p = phonePoint(e, clamp: true) {
            m.send(Ctl.touch(1, x: p.x, y: p.y, w: p.w, h: p.h, pressed: false, button: 1, buttons: touchButtons))
        }
    }
    // as with scrcpy: the right button is "back" (or wakes the screen), the wheel button is "home"
    override func rightMouseDown(with e: NSEvent) {
        if m.captured { hidButton(0x02, down: true); return }
        if mouseMode == "sdk", phonePoint(e, clamp: false) != nil { m.send(Ctl.backOrScreenOn(down: true)) }
    }
    override func rightMouseUp(with e: NSEvent) {
        if m.captured { hidButton(0x02, down: false); return }
        if mouseMode == "sdk" { m.send(Ctl.backOrScreenOn(down: false)) }
    }
    override func rightMouseDragged(with e: NSEvent) { if m.captured { relative(e) } }
    override func otherMouseDown(with e: NSEvent) {
        if m.captured { hidButton(e.buttonNumber == 2 ? 0x04 : e.buttonNumber == 3 ? 0x08 : 0x10, down: true); return }
        if mouseMode == "sdk", e.buttonNumber == 2, phonePoint(e, clamp: false) != nil { m.tap(Ctl.home) }
    }
    override func otherMouseUp(with e: NSEvent) {
        if m.captured { hidButton(e.buttonNumber == 2 ? 0x04 : e.buttonNumber == 3 ? 0x08 : 0x10, down: false) }
    }
    override func otherMouseDragged(with e: NSEvent) { if m.captured { relative(e) } }

    override func scrollWheel(with e: NSEvent) {
        // the same numbers scrcpy's own client gets from its window: a tenth of a trackpad's points
        let k = e.hasPreciseScrollingDeltas ? 0.1 : 1.0
        let dx = -Double(e.scrollingDeltaX) * k, dy = Double(e.scrollingDeltaY) * k
        if m.captured {
            wheelX += dx; wheelY += dy
            let h = Int(max(-127, min(127, wheelX)).rounded(.towardZero)), v = Int(max(-127, min(127, wheelY)).rounded(.towardZero))
            guard h != 0 || v != 0 else { return }
            wheelX -= Double(h); wheelY -= Double(v)
            m.send(Ctl.uhidInput(id: Ctl.mouseId, [hidButtons, 0, 0, UInt8(bitPattern: Int8(v)), UInt8(bitPattern: Int8(h))]))
            return
        }
        guard mouseMode == "sdk", !c.expanded, let p = phonePoint(e, clamp: false), dx != 0 || dy != 0 else { return }
        m.send(Ctl.scroll(x: p.x, y: p.y, w: p.w, h: p.h, dx: dx, dy: dy, buttons: touchButtons))
    }

    // MARK: the mouse as a mouse of the phone's own (UHID): the pointer is the phone's, this Mac's is held

    private func capture() {
        guard !m.captured, let w = window, w.isKeyWindow else { return }
        m.captured = true
        let r = w.convertToScreen(convert(bounds, to: nil))
        let screenH = NSScreen.screens.first?.frame.height ?? 0
        CGWarpMouseCursorPosition(CGPoint(x: r.midX, y: screenH - r.midY))
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()
        accX = 0; accY = 0; wheelX = 0; wheelY = 0
        comboArmed = false; comboDirty = false
        // the modifier keys are watched directly too: in Mission Control no key events come at all
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self, self.m.captured else { return }
            self.checkReleaseCombo(NSEvent.modifierFlags)
        }
        RunLoop.main.add(t, forMode: .common)
        comboPoll = t
        ctl?.setCaptured(true)
    }

    /// Gives the pointer back to the Mac and lifts everything that is still held on the phone
    func letGo() {
        if m.captured {
            m.captured = false
            comboPoll?.invalidate(); comboPoll = nil
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
            ctl?.setCaptured(false)
        }
        if hidButtons != 0 { hidButtons = 0; m.send(Ctl.uhidInput(id: Ctl.mouseId, [0, 0, 0, 0, 0])) }
        if !hidKeys.isEmpty || hidMods != 0 { hidKeys = []; hidMods = 0; sendKeyboardReport() }
        for k in sdkKeys { m.send(Ctl.key(k, down: false)) }
        sdkKeys = []; meta = 0
        touchButtons = 0
    }

    private func relative(_ e: NSEvent) {
        accX += e.deltaX; accY += e.deltaY
        var dx = Int(accX.rounded(.towardZero)), dy = Int(accY.rounded(.towardZero))
        guard dx != 0 || dy != 0 else { return }
        accX -= Double(dx); accY -= Double(dy)
        // one report carries at most 127 either way
        while dx != 0 || dy != 0 {
            let sx = max(-127, min(127, dx)), sy = max(-127, min(127, dy))
            m.send(Ctl.uhidInput(id: Ctl.mouseId, [hidButtons, UInt8(bitPattern: Int8(sx)), UInt8(bitPattern: Int8(sy)), 0, 0]))
            dx -= sx; dy -= sy
        }
    }
    private func hidButton(_ bit: UInt8, down: Bool) {
        if down { hidButtons |= bit; comboDirty = true } else { hidButtons &= ~bit }
        m.send(Ctl.uhidInput(id: Ctl.mouseId, [hidButtons, 0, 0, 0, 0]))
    }

    /// ⌃⌥ pressed together and let go with nothing else pressed: the pointer is the Mac's again
    private func checkReleaseCombo(_ flags: NSEvent.ModifierFlags) {
        guard m.captured else { return }
        let ctrl = flags.contains(.control), opt = flags.contains(.option)
        if ctrl && opt {
            if !comboArmed { comboArmed = true; comboDirty = false }
        } else if !ctrl && !opt {
            let fire = comboArmed && !comboDirty
            comboArmed = false; comboDirty = false
            if fire { letGo() }
        }
    }

    // MARK: keyboard

    override var acceptsFirstResponder: Bool { true }
    override func resignFirstResponder() -> Bool { letGo(); return true }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53, c.asking { c.answer(); return }
        if e.keyCode == 53, c.expanded { ctl?.closePanel(); return }
        if e.keyCode == 53, e.modifierFlags.contains(.command) { letGo(); return }
        if e.keyCode == 53, !m.controls, let w = window as? ScrcpyWindow, w.isFull { w.toggleFullScreen(nil); return }
        comboDirty = true
        key(Self.code(e), down: true, repeating: e.isARepeat)
    }
    override func keyUp(with e: NSEvent) { key(Self.code(e), down: false, repeating: false) }

    private func key(_ code: UInt16, down: Bool, repeating: Bool) {
        guard let k = macKeyToPhone[code] else { return }
        switch keyboardMode {
        case "sdk":
            if down { sdkKeys.insert(k.android) } else { sdkKeys.remove(k.android) }
            m.send(Ctl.key(k.android, down: down, repeating: repeating ? 1 : 0, meta: meta))
        case "uhid":
            if repeating { return }   // the phone repeats a held key by itself
            if down { if !hidKeys.contains(k.hid), hidKeys.count < 6 { hidKeys.append(k.hid) } }
            else { hidKeys.removeAll { $0 == k.hid } }
            sendKeyboardReport()
        default: break
        }
    }
    private func sendKeyboardReport() {
        var r: [UInt8] = [hidMods, 0] + hidKeys
        while r.count < 8 { r.append(0) }
        m.send(Ctl.uhidInput(id: Ctl.keyboardId, r))
    }

    override func flagsChanged(with e: NSEvent) {
        defer { checkReleaseCombo(e.modifierFlags) }
        let mode = keyboardMode
        if e.keyCode == 0x39 {   // Caps Lock: macOS only tells that it changed, so it is tapped
            if mode == "sdk" { m.send(Ctl.tap(115)) }
            else if mode == "uhid", hidKeys.count < 6 {
                hidKeys.append(0x39); sendKeyboardReport()
                hidKeys.removeAll { $0 == 0x39 }; sendKeyboardReport()
            }
            return
        }
        // ⌘ is kept for this window's own shortcuts
        guard let k = macModifierToPhone[e.keyCode], let flag = modifierKeyFlag[e.keyCode] else { return }
        let down = e.modifierFlags.contains(flag)
        if down && flag != .control && flag != .option { comboDirty = true }
        switch mode {
        case "sdk":
            if down { meta |= k.meta; sdkKeys.insert(k.android) } else { meta &= ~k.meta; sdkKeys.remove(k.android) }
            // the other key of a pair may still be held
            if !down {
                for (code, other) in macModifierToPhone where code != e.keyCode && sdkKeys.contains(other.android) { meta |= other.meta & k.meta }
            }
            m.send(Ctl.key(k.android, down: down, meta: meta))
        case "uhid":
            if down { hidMods |= k.hidBit } else { hidMods &= ~k.hidBit }
            sendKeyboardReport()
        default: break
        }
    }

    /// The key's code. Typed by a program rather than a keyboard, an event may say only which
    /// character it is (with code 0, the A key): then the code is found from the character.
    static func code(_ e: NSEvent) -> UInt16 {
        guard e.keyCode == 0, let ch = e.charactersIgnoringModifiers?.lowercased().first, ch != "a", ch != "ㅁ" else { return e.keyCode }
        return keyForCharacter[ch] ?? e.keyCode
    }
    private static let keyForCharacter: [Character: UInt16] = {
        var d: [Character: UInt16] = [:]
        let rows: [(String, [UInt16])] = [
            ("asdfhgzxcv", [0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09]),
            ("bqweryt", [0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11]),
            ("123465", [0x12, 0x13, 0x14, 0x15, 0x16, 0x17]),
            ("=97-80]ou[ip", [0x18, 0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23]),
            ("lj'k;\\,/nm.", [0x25, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E, 0x2F]),
            (" `", [0x31, 0x32]),
        ]
        for (chars, codes) in rows { for (c, k) in zip(chars, codes) { d[c] = k } }
        d["\r"] = 0x24; d["\t"] = 0x30
        return d
    }()

    /// ⌘ with a key: scrcpy's shortcuts (the keys by where they are, whatever language is typed).
    /// Asked by the window itself, before anything else, whichever view has the keyboard.
    func shortcut(_ e: NSEvent) -> Bool {
        guard e.type == .keyDown, !mirrorHidden, m.phase == .running, !c.asking else { return false }
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard f.contains(.command), !f.contains(.option) else { return false }
        let shift = f.contains(.shift)
        let code = Self.code(e)
        if code == 0x03, !shift, m.stage == .mirror { window?.toggleFullScreen(nil); return true }   // ⌘F, ⌃⌘F
        guard !f.contains(.control), m.controls else { return false }
        comboDirty = true
        switch (code, shift) {
        case (0x04, false): m.tap(Ctl.home)                                    // H
        case (0x0B, false): m.tap(Ctl.back)                                    // B
        case (0x01, false): m.tap(Ctl.appSwitch)                               // S
        case (0x23, false): m.tap(Ctl.power)                                   // P
        case (0x1F, _): m.send(Ctl.displayPower(shift))                        // O / ⇧O
        case (0x0F, false): m.send(Ctl.rotate)                                 // R
        case (0x2D, _): m.send(shift ? Ctl.collapsePanels : Ctl.expandNotifications)   // N / ⇧N
        case (0x7E, false): m.tap(Ctl.volumeUp)
        case (0x7D, false): m.tap(Ctl.volumeDown)
        case (0x08, false): m.send(Ctl.getClipboard(key: 1))                   // C
        case (0x07, false): m.send(Ctl.getClipboard(key: 2))                   // X
        case (0x09, false): m.paste()                                          // V
        default: return false
        }
        return true
    }
    private var mirrorHidden: Bool { isHidden || window == nil }

    // MARK: files dropped on the picture

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        m.phase == .running ? .copy : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty, m.phase == .running else { return false }
        m.take(files: urls)
        return true
    }
}

// MARK: - The window

final class ScrcpyWindow: NSWindow, NSWindowDelegate {
    let model: ScrcpyModel
    let chrome = MirrorChrome()
    private let mirror: MirrorView
    private let ctl: MirrorChromeController
    private let setupHost: NSHostingView<ScrcpyView>
    /// The options screen; a still picture of itself while nothing happens on it (backdrop.swift)
    private let setupBox: StillContent
    /// What the window is now, what it should be, and whether it is on its way
    private var shown = ScrcpyModel.Stage.setup
    private var wanted = ScrcpyModel.Stage.setup
    private var busy = false
    /// On its way to the first screen: nothing else is started any more
    private var leaving = false
    private var afterFullScreen: (() -> Void)?
    /// In the borderless full screen: the window covers the whole display, notch strip included
    private(set) var covering = false
    private var savedFrame = NSRect.zero
    private var savedStyle: NSWindow.StyleMask = []
    /// Either full screen
    var isFull: Bool { covering || styleMask.contains(.fullScreen) }
    /// The red button (closing the window quits the app, as everywhere in Selucid)
    var onClose: () -> Void = {}

    private static let setupStyle: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
    static let padSize = NSSize(width: 520, height: 340)

    init(model: ScrcpyModel, back: @escaping () -> Void) {
        self.model = model
        mirror = MirrorView(model: model, chrome: chrome)
        ctl = MirrorChromeController(chrome: chrome, model: model)
        setupHost = NSHostingView(rootView: ScrcpyView(m: model, back: back))
        setupBox = StillContent(live: setupHost)
        super.init(contentRect: NSRect(origin: .zero, size: ScrcpyView.size), styleMask: Self.setupStyle,
                   backing: .buffered, defer: false)
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        title = "scrcpy"
        acceptsMouseMovedEvents = true
        collectionBehavior = [.fullScreenNone]
        hideSystemTitleBar()
        delegate = self

        let act: (WindowAction) -> Void = { [weak self] action in
            switch action {
            case .close: self?.close()
            case .minimize: self?.miniaturize(nil)
            case .fullscreen: if self?.shown == .mirror { self?.toggleFullScreen(nil) }
            }
        }
        setupHost.rootView = ScrcpyView(m: model, back: back, windowAction: act)
        setupHost.sizingOptions = []
        chrome.windowAction = act
        chrome.backToStart = back
        mirror.ctl = ctl

        let stage = NSView(frame: NSRect(origin: .zero, size: ScrcpyView.size))
        stage.wantsLayer = true
        setupBox.allowed = { [weak self] in self?.shown == .setup && self?.busy == false && self?.leaving == false }
        setupBox.follow(model.objectWillChange)
        for v in [mirror, ctl.host, setupBox] as [NSView] {
            v.frame = stage.bounds
            v.autoresizingMask = [.width, .height]
            stage.addSubview(v)
        }
        mirror.isHidden = true; ctl.host.isHidden = true
        contentView = stage
        center()

        model.cover = .plain
        model.onStage = { [weak self] s in self?.go(s) }
        model.onVideoSize = { [weak self] size, own in self?.videoResized(size, own: own) }
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Covering, the window may sit over the menu bar / notch strip
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect {
        covering ? r : super.constrainFrameRect(r, to: s)
    }
    /// Full screen in the kind the options chose (scrcpy options › 창 › 전체 화면 방식): the borderless window
    /// over the whole display, or macOS's own. Leaving goes out of whichever it is in.
    override func toggleFullScreen(_ sender: Any?) { toggleFullScreen(moving: true) }
    /// `moving`: with the motion (by hand). Without it the change is there at once, as it has to be when the
    /// window is on its way somewhere else (to the options, to the first screen); a motion under way is ended first.
    func toggleFullScreen(moving: Bool) {
        guard let scr = screen ?? NSScreen.main else { return }
        if styleMask.contains(.fullScreen) || (!covering && model.o.fullscreenStyle == "macos") {
            super.toggleFullScreen(nil); return
        }
        if coverMoving {
            if moving { return }
            let entering = coverEntering
            coverFinish?()
            // (a way in was under way and is now done: the way out follows; a way out was simply finished)
            if !entering { return }
        }
        mirror.letGo()
        let moves = moving && !CoverMotion.reduced && !mirror.isHidden
        if !covering {
            savedFrame = frame
            savedStyle = styleMask
            mirror.held = moves ? mirror.onScreen(mirror.restRect()) : nil
            covering = true
            NSApp.presentationOptions = [.hideDock, .hideMenuBar]
            styleMask = [.borderless]
            hasShadow = false          // the shadow's edge shows as a thin line
            let there = { [weak self] in
                guard let self else { return }
                self.coverMoving = false
                self.coverFinish = nil
                self.isOpaque = true
                self.backgroundColor = .black
                self.setFrame(scr.frame, display: true)
                self.mirror.needsLayout = true
            }
            coverChanged(scr)
            if moves {
                // (already see-through: the edges go out as glass, then the picture grows: CoverMotion)
                coverMoving = true
                coverEntering = true
                coverFinish = CoverMotion.grow(self, mirror, to: scr.frame, done: there)
            } else {
                there()
            }
        } else {
            let back = { [weak self] in
                guard let self else { return }
                self.coverMoving = false
                self.coverFinish = nil
                self.covering = false
                NSApp.presentationOptions = []
                self.styleMask = self.savedStyle
                self.hideSystemTitleBar()
                self.hasShadow = true
                self.isOpaque = false
                self.backgroundColor = .clear
                self.setFrame(self.savedFrame, display: true)
                self.coverChanged(scr)
                if let next = self.afterFullScreen { self.afterFullScreen = nil; DispatchQueue.main.async(execute: next) }
            }
            if moves {
                coverMoving = true
                coverEntering = false
                isOpaque = false
                backgroundColor = .clear
                ctl.reset()
                coverFinish = CoverMotion.shrink(self, mirror, to: savedFrame, beforeFrame: { NSApp.presentationOptions = [] }, done: back)
            } else {
                back()
            }
        }
    }
    /// On its way into or out of the borderless full screen (which of the two; what ends the motion at once)
    private var coverMoving = false
    private var coverEntering = false
    private var coverFinish: (() -> Void)?
    private func coverChanged(_ scr: NSScreen) {
        chrome.windowed = !covering
        chrome.topInset = covering ? scr.safeAreaInsets.top : 0
        ctl.reset()
        mirror.needsLayout = true
        makeKeyAndOrderFront(nil)
        makeFirstResponder(mirror)
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if mirror.shortcut(e) { return true }
        return super.performKeyEquivalent(with: e)
    }
    /// Keys typed while a control of the pill has the keyboard still go to the phone (Esc stays ours)
    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown || e.type == .flagsChanged { setupBox.wake() }
        if (e.type == .keyDown || e.type == .keyUp || e.type == .flagsChanged), !mirror.isHidden,
           firstResponder !== mirror, !(firstResponder is NSText), !chrome.expanded, !chrome.asking,
           e.keyCode != 53 {
            makeFirstResponder(mirror)
        }
        super.sendEvent(e)
    }

    private func hideSystemTitleBar() {
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        for b: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(b)?.isHidden = true
        }
    }

    /// The window is on screen: what is on it comes in
    func arrived() {
        makeFirstResponder(nil)
        withAnimation(.spring(response: 0.5, dampingFraction: 0.84)) { model.cover = .none }
    }

    // MARK: frames

    private var screenArea: NSRect { (screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame }

    /// A frame of that size around the window's middle, kept on the screen
    func framed(_ size: NSSize) -> NSRect {
        let vf = screenArea
        var r = NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        r.origin.x = min(max(r.minX, vf.minX), max(vf.maxX - r.width, vf.minX))
        r.origin.y = min(max(r.minY, vf.minY), max(vf.maxY - r.height, vf.minY))
        return r.integral
    }

    /// The window for a picture of that many pixels. long: the picture's longer side on screen, to
    /// keep (after the phone was turned); nil: whatever fits the screen comfortably.
    private func mirrorFrame(_ video: CGSize, long: CGFloat? = nil) -> NSRect {
        guard video.width > 0, video.height > 0 else { return framed(frame.size) }
        let vf = screenArea, strip = MirrorChrome.strip
        let maxW = vf.width * (long == nil ? 0.72 : 0.96), maxH = vf.height * (long == nil ? 0.9 : 0.98) - strip
        var s = min(maxW / video.width, maxH / video.height)
        if let long { s = min(s, long / max(video.width, video.height)) } else { s = min(s, 1) }
        // wide enough for the pill
        s = max(s, min(300 / video.width, maxH / video.height))
        return framed(NSSize(width: (video.width * s).rounded(), height: (video.height * s).rounded() + strip))
    }

    // MARK: from one kind of window to another

    private func go(_ s: ScrcpyModel.Stage) {
        wanted = s
        step()
    }

    private func step() {
        guard !busy, !leaving, wanted != shown else { return }
        busy = true
        let to = wanted
        let done = { [weak self] in
            guard let self else { return }
            self.shown = to
            self.busy = false
            self.step()
        }
        if to == .setup { toSetup(done) } else { toMirror(to, done) }
    }

    /// The options screen turns black (or, for the pad, only empties) while the window takes the
    /// picture's shape; then it is taken away and the picture is there.
    private func toMirror(_ s: ScrcpyModel.Stage, _ done: @escaping () -> Void) {
        let target = s == .pad ? framed(Self.padSize) : mirrorFrame(model.videoSize)
        makeFirstResponder(nil)
        chrome.windowed = true
        ctl.reset()
        mirror.isHidden = false; ctl.host.isHidden = false
        mirror.needsLayout = true
        withAnimation(.easeIn(duration: 0.16 * SLOW)) { model.cover = s == .pad ? .plain : .black }
        isMovableByWindowBackground = false
        FrameSpring.run(self, to: target) { [weak self] in
            guard let self else { return }
            if s == .mirror {
                self.styleMask.insert(.resizable)
                self.hideSystemTitleBar()
                self.collectionBehavior = [.fullScreenPrimary]
                self.contentMinSize = NSSize(width: 240, height: 200)
            }
            self.level = self.model.started?.alwaysOnTop == true && s == .mirror ? .floating : .normal
            self.makeFirstResponder(self.mirror)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.16 * SLOW
                self.setupBox.animator().alphaValue = 0
            }, completionHandler: {
                self.setupBox.isHidden = true
                done()
                if s == .mirror, self.shown == .mirror, self.model.started?.fullscreen == true, !self.isFull {
                    self.toggleFullScreen(nil)
                }
            })
        }
    }

    /// The other way round: black comes over the picture, the window goes back to the options' size
    private func toSetup(_ done: @escaping () -> Void) {
        if isFull {
            afterFullScreen = { [weak self] in self?.toSetup(done) }
            toggleFullScreen(moving: false)
            return
        }
        mirror.letGo()
        ctl.reset()
        level = .normal
        model.cover = shown == .pad ? .plain : .black
        setupBox.alphaValue = 0
        setupBox.isHidden = false
        makeFirstResponder(nil)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14 * SLOW
            self.setupBox.animator().alphaValue = 1
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.mirror.isHidden = true; self.ctl.host.isHidden = true
            self.styleMask = Self.setupStyle
            self.hideSystemTitleBar()
            self.collectionBehavior = [.fullScreenNone]
            self.isMovableByWindowBackground = true
            withAnimation(.spring(response: 0.5, dampingFraction: 0.84).delay(0.16 * SLOW)) { self.model.cover = .none }
            FrameSpring.run(self, to: self.framed(ScrcpyView.size), done: done)
        })
    }

    /// The phone was turned (or the virtual display took the size we asked for)
    private func videoResized(_ size: CGSize, own: Bool) {
        mirror.needsLayout = true
        guard shown == .mirror, !busy, !leaving, !own, !isFull else { return }
        let content = contentRect(forFrameRect: frame).size
        let long = max(content.width, content.height - MirrorChrome.strip)
        FrameSpring.run(self, to: mirrorFrame(size, long: long)) { [weak self] in self?.mirror.needsLayout = true }
    }

    /// For the first screen: whatever the window is, it empties and takes that size. done(frame it ended at).
    /// place: where it should end (the first screen's usual place); nil = around the window's middle
    func leave(to size: NSSize, at place: NSRect? = nil, done: @escaping (NSRect) -> Void) {
        guard !leaving else { return }
        leaving = true
        if isFull {
            afterFullScreen = { [weak self] in self?.leaving = false; self?.leave(to: size, at: place, done: done) }
            toggleFullScreen(moving: false)
            return
        }
        mirror.letGo()
        ctl.reset()
        level = .normal
        makeFirstResponder(nil)
        let go = { [weak self] in
            guard let self else { return }
            let target = place ?? self.framed(size)
            FrameSpring.run(self, to: target) { done(target) }
        }
        if setupBox.isHidden {
            model.cover = shown == .pad ? .plain : .black
            setupBox.alphaValue = 0
            setupBox.isHidden = false
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.12 * SLOW
                self.setupBox.animator().alphaValue = 1
            }, completionHandler: {
                self.mirror.isHidden = true; self.ctl.host.isHidden = true
                self.styleMask = Self.setupStyle
                self.hideSystemTitleBar()
                // black is not what the first screen looks like: back to the bare glass on the way
                withAnimation(.easeOut(duration: 0.2 * SLOW)) { self.model.cover = .plain }
                go()
            })
        } else {
            withAnimation(.easeIn(duration: 0.16 * SLOW)) { model.cover = .plain }
            go()
        }
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ n: Notification) {
        if covering { NSApp.presentationOptions = [] }
        mirror.letGo()
        model.stop()
        onClose()
    }

    /// A mirror keeps the picture's shape (plus the strip above it)
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let v = model.videoSize
        guard shown == .mirror, !busy, v.width > 0, v.height > 0 else { return frameSize }
        if model.started?.newDisplay == true, model.started?.flex == true { return frameSize }   // the display follows the window
        let a = v.width / v.height, strip = MirrorChrome.strip
        var w = frameSize.width, h = frameSize.height
        if abs(w - frame.width) >= abs(h - frame.height) { h = (w / a).rounded() + strip }
        else { w = ((h - strip) * a).rounded() }
        return NSSize(width: w, height: h)
    }
    func windowDidEndLiveResize(_ n: Notification) {
        guard shown == .mirror, let o = model.started, o.newDisplay, o.flex, model.controls else { return }
        let s = mirror.bounds.size
        model.send(Ctl.resizeDisplay(Int(s.width), Int(max(s.height - MirrorChrome.strip, 1))))
    }
    func windowDidResize(_ n: Notification) { mirror.needsLayout = true }

    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        [.fullScreen, .hideMenuBar, .hideDock]
    }
    func windowWillEnterFullScreen(_ n: Notification) { mirror.letGo(); ctl.reset() }
    func windowDidEnterFullScreen(_ n: Notification) {
        chrome.windowed = false
        ctl.reset()
        mirror.needsLayout = true
    }
    func windowWillExitFullScreen(_ n: Notification) { ctl.reset() }
    func windowDidExitFullScreen(_ n: Notification) {
        hideSystemTitleBar()
        chrome.windowed = true
        ctl.reset()
        mirror.needsLayout = true
        if let next = afterFullScreen { afterFullScreen = nil; DispatchQueue.main.async(execute: next) }
    }
    func windowDidBecomeKey(_ n: Notification) { model.syncClipboard() }
    func windowDidResignKey(_ n: Notification) { mirror.letGo() }
}

