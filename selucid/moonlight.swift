// Selucid: the Moonlight side of the app.
// Moonlight here is moonlight-macos-enhanced (github.com/skyhua0224/moonlight-macos-enhanced), built from
// source with Selucid's patch (moonlight/selucid.patch): its program is the program of Selucid.app, and this
// library is loaded into it (build.sh). This file decides WHEN its windows are on screen, and dresses them
// like Selucid's own:
//   - at launch its main window is held back, so the first screen comes up instead
//   - picking Moonlight on the first screen: the first screen turns into its main window (main.swift)
//   - its windows get Selucid's look: dark, the blurred desktop behind, the glass window buttons and the
//     "홈 화면" pill in the corner (the patch makes its pages see-through so that this shows)
//   - "홈 화면" (the pill, or the menu) puts its windows away again
// Moonlight is reached by name (class, method, window identifier), since there is no source-level link
// to it. If a later Moonlight renames these, holdMainWindow() reports it and the windows are simply
// hidden after launch instead.

import AppKit
import ObjectiveC
import os
import SwiftUI

final class MoonlightSide: NSObject, NSMenuItemValidation {
    static let shared = MoonlightSide()

    /// "홈 화면으로" was picked in Moonlight's menu
    var onBack: () -> Void = {}

    /// Moonlight's own menu bar (the first screen and the Android side have Selucid's)
    private var menu: NSMenu?
    /// Moonlight may open its main window (false while something else is on screen)
    private var allowMainWindow = false
    private var held = false
    /// Windows put away when leaving for the first screen
    private var parked: [NSWindow] = []
    private var shownOnce = false

    private static let delegateClass = "AppDelegateForAppKit"
    private static let createMainWindow = NSSelectorFromString("createMainWindow")
    private static let showWelcome = NSSelectorFromString("showWelcomePermissionsIfNeeded")
    private static let streamWindow = "ClientStreamWindow"
    /// log show --last 5m --info --predicate 'subsystem == "app.selucid"'
    private static let log = Logger(subsystem: "app.selucid", category: "moonlight")

    // MARK: launch

    /// Moonlight's app delegate opens the main window from applicationDidFinishLaunching (and when the
    /// Dock icon is clicked with no window open). That one method is wrapped: it does nothing unless
    /// Moonlight is the side on screen.
    func holdMainWindow() {
        guard !held else { return }
        guard let cls = NSClassFromString(Self.delegateClass),
              let method = class_getInstanceMethod(cls, Self.createMainWindow) else {
            Self.log.error("Moonlight's \(Self.delegateClass, privacy: .public).createMainWindow was not found; its window will be hidden after launch instead")
            return
        }
        held = true
        typealias Fn = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Fn.self)
        let sel = Self.createMainWindow
        let wrapped: @convention(block) (AnyObject) -> Void = { [weak self] obj in
            guard let self, self.allowMainWindow else { return }
            original(obj, sel)
        }
        method_setImplementation(method, imp_implementationWithBlock(wrapped))
    }

    /// Called once, when the app has launched: Moonlight's menu bar is kept for later, and gets the way back
    func adoptMenu() {
        menu = NSApp.mainMenu
        if let appMenu = menu?.items.first?.submenu {
            let item = NSMenuItem(title: T("홈 화면으로"), action: #selector(backPicked), keyEquivalent: "H")
            item.keyEquivalentModifierMask = [.command, .shift]
            item.target = self
            // (Moonlight sets its menu's titles again when the language changes; this one is set after it)
            NotificationCenter.default.addObserver(forName: Lang.changed, object: nil, queue: .main) { [weak self, weak item] _ in
                // Moonlight only sets the titles of the menu bar that is up; while Selucid's own is up, its
                // menu waits here and is set too (it came back in the old language before)
                if let self, let menu = self.menu, NSApp.mainMenu !== menu {
                    _ = (NSApp.delegate as? NSObject)?.perform(NSSelectorFromString("localizeMenu:"), with: menu)
                }
                DispatchQueue.main.async { item?.title = T("홈 화면으로") }   // (after Moonlight's own pass)
            }
            // above "Quit", with a line of its own
            let at = max(0, appMenu.items.count - 1)
            appMenu.insertItem(item, at: at)
            appMenu.insertItem(.separator(), at: at + 1)
        }
        // the wrap did not take: whatever Moonlight opened at launch is put away now
        if !held { parked = ordinaryWindows(); parked.forEach { $0.orderOut(nil) } }
    }

    // MARK: on and off the screen

    /// A stream is running (it has a window of its own)
    var streaming: Bool {
        NSApp.windows.contains { $0.isVisible && $0.identifier?.rawValue == Self.streamWindow }
    }

    /// Moonlight's windows that are on screen now. Selucid's own are never up at the same time.
    private func ordinaryWindows() -> [NSWindow] {
        NSApp.windows.filter { w in
            guard w.isVisible, w.parent == nil, !w.isSheet else { return false }
            let name = NSStringFromClass(type(of: w))
            if name.hasPrefix("SelucidCore.") { return false }
            // the menu bar's and the system's own helpers
            if name.hasPrefix("NSStatusBar") || name.hasPrefix("_NS") || name.hasPrefix("NSMenu")
                || name.hasPrefix("NSToolbarFullScreen") || name.hasPrefix("NSTouchBar") { return false }
            return true
        }
    }

    /// Puts Moonlight's windows on screen, dressed, but still fully see-through (alpha 0), so that the
    /// first screen can turn into the main one first. Returns the main window (nil = there is none).
    func prepare() -> NSWindow? {
        allowMainWindow = true
        if let menu { NSApp.mainMenu = menu }
        let back = parked
        parked = []
        for w in back { w.alphaValue = 0; w.orderFront(nil) }
        if ordinaryWindows().isEmpty, let d = NSApp.delegate as AnyObject?, d.responds(to: Self.createMainWindow) {
            _ = d.perform(Self.createMainWindow)
        }
        // (nothing is drawn before this turn of the run loop ends: set now, the window never flashes)
        let windows = ordinaryWindows()
        for w in windows { w.alphaValue = 0; dress(w) }
        return mainWindow
    }

    /// The windows from prepare() come in (the main one becomes the active window)
    func reveal(fade: Double = 0.14) {
        let windows = ordinaryWindows()
        mainWindow?.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = fade * SLOW
            for w in windows { w.animator().alphaValue = 1 }
        }
        // Moonlight's first-run sheet (permissions) wants a window to sit on; at launch there was none
        if !shownOnce, let d = NSApp.delegate as AnyObject?, d.responds(to: Self.showWelcome) {
            _ = d.perform(Self.showWelcome)
        }
        shownOnce = true
        NSApp.activate(ignoringOtherApps: true)
        report("shown")
    }

    /// Puts Moonlight on screen at once (no first screen to turn into it). False = there is no window to show.
    func show() -> Bool {
        guard prepare() != nil || !ordinaryWindows().isEmpty else { return false }
        reveal(fade: 0)
        return true
    }

    /// Moonlight's main window (hosts and apps), if it is open
    var mainWindow: NSWindow? {
        let windows = ordinaryWindows()
        return windows.first { $0.frameAutosaveName == "Main Window" } ?? windows.first { $0.identifier?.rawValue != Self.streamWindow }
    }

    /// Everything but the main window goes away now; the main window stays until `away` is called
    /// (the first screen comes up over it first). Nil: the plain way (hide) has to be taken.
    func parkButMain() -> (window: NSWindow, away: () -> Void)? {
        guard let main = mainWindow, !main.styleMask.contains(.fullScreen), !streaming else { return nil }
        allowMainWindow = false
        let windows = ordinaryWindows()
        parked = windows
        for w in windows where w !== main { w.orderOut(nil) }
        report("put away")
        return (main, { main.orderOut(nil); main.alphaValue = 1 })
    }

    /// Puts Moonlight's windows away; `then` runs when they are gone (leaving full screen takes a moment)
    func hide(then: @escaping () -> Void) {
        allowMainWindow = false
        for w in parked { w.alphaValue = 1 }
        let windows = ordinaryWindows()
        parked = windows
        var waiting = 0
        for w in windows {
            guard w.styleMask.contains(.fullScreen) else { w.orderOut(nil); continue }
            // a full screen window cannot simply be hidden (its Space would stay behind, empty)
            waiting += 1
            var token: NSObjectProtocol?
            token = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { _ in
                if let token { NotificationCenter.default.removeObserver(token) }
                token = nil
                w.orderOut(nil)
                waiting -= 1
                if waiting == 0 { then() }
            }
            w.toggleFullScreen(nil)
        }
        if waiting == 0 { then() }
        report("put away")
    }

    /// The app is quitting from Selucid's side. macOS refuses to quit while a window has a sheet up, and
    /// a sheet on a window that was put away cannot be answered: those are closed as "cancelled".
    func letGoForQuit() {
        for w in parked { if let sheet = w.attachedSheet { w.endSheet(sheet, returnCode: .cancel) } }
    }

    private func report(_ what: String) {
        let list = NSApp.windows.filter { !NSStringFromClass(type(of: $0)).hasPrefix("SelucidCore.") }.map { w in
            "\(w.title.isEmpty ? NSStringFromClass(type(of: w)) : w.title)[\(w.isVisible ? "on" : "off")\(w.attachedSheet != nil ? ", sheet \(w.attachedSheet!.isVisible ? "on" : "off")" : "")\(w.isSheet ? ", is sheet" : "")]"
        }
        Self.log.info("Moonlight \(what, privacy: .public): \(list.joined(separator: " "), privacy: .public)")
    }

    // MARK: Selucid's look

    /// What a window gets the first time it is seen
    private var dressed = Set<ObjectIdentifier>()
    /// The first screen (close = quit the app)
    var quit: () -> Void = { NSApp.terminate(nil) }

    /// Selucid's look on one of Moonlight's windows: dark, plain grey behind it, and for the main
    /// window Selucid's glass window buttons with the way back to the first screen beside them.
    /// The stream window is left alone (its picture fills it).
    func dress(_ w: NSWindow) {
        guard w.identifier?.rawValue != Self.streamWindow, !dressed.contains(ObjectIdentifier(w)),
              let content = w.contentView, let frame = content.superview else { return }
        dressed.insert(ObjectIdentifier(w))
        w.appearance = nil   // (follows the app: light / dark is picked on the first screen)
        w.isOpaque = false
        w.backgroundColor = .clear
        // the grey, under everything of Moonlight's (a view, not the window's colour: Moonlight sets the
        // window's colour again itself, and its pages then show white where they are see-through)
        let back = NSHostingView(rootView: MoonlightBackdrop())
        back.safeAreaRegions = []
        back.frame = frame.bounds
        back.autoresizingMask = [.width, .height]
        frame.addSubview(back, positioned: .below, relativeTo: nil)
        // only windows with the system's three buttons get Selucid's (not panels, not sheets)
        guard w.styleMask.contains(.titled), w.standardWindowButton(.closeButton) != nil else { return }
        // no title in the bar (each page says what it is), and nothing shown as focused when it opens
        w.titleVisibility = .hidden
        DispatchQueue.main.async { [weak w] in w?.makeFirstResponder(nil) }
        let isMain = w === mainWindow || w.frameAutosaveName == "Main Window"
        if isMain { MoonlightFlat.keepFlat(w) }
        // where the system's buttons were: the middle of the title bar (of the toolbar, when there is one)
        let close = w.standardWindowButton(.closeButton)
        let top: CGFloat = {
            guard let close, let sv = close.superview else { return 14 }
            let r = sv.convert(close.frame, to: frame)
            return max(4, frame.bounds.height - r.maxY - (24 - r.height) / 2)   // the pill (24 high) centred on the button
        }()
        // the system's buttons make way for Selucid's
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        let canZoom = w.styleMask.contains(.resizable) && w.collectionBehavior.contains(.fullScreenNone) == false
        let corner = NSHostingView(rootView: MoonlightCorner(
            canFullscreen: canZoom,
            action: { [weak self, weak w] a in
                guard let self, let w else { return }
                switch a {
                // the main window closing is the app quitting (as with Selucid's own screens); another one just closes
                case .close: if isMain { self.quit() } else { w.performClose(nil) }
                case .minimize: w.miniaturize(nil)
                case .fullscreen: w.toggleFullScreen(nil)
                }
            },
            back: isMain ? { [weak self] in self?.onBack() } : nil))
        // (the title bar's safe area would push it down under the toolbar)
        corner.safeAreaRegions = []
        corner.sizingOptions = []
        // just around the buttons (it takes every click inside it: the window is dragged everywhere else)
        let size = NSSize(width: isMain ? 182 : 84, height: 28)
        corner.frame = NSRect(x: 0, y: frame.bounds.height - top - 26, width: size.width, height: size.height)
        corner.autoresizingMask = [.minYMargin, .maxXMargin]
        frame.addSubview(corner, positioned: .above, relativeTo: nil)
        // the system's buttons come back on their own now and then (full screen, a new toolbar): kept hidden
        let hideAgain: (Notification) -> Void = { [weak w] _ in
            guard let w else { return }
            for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        }
        for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: w, queue: .main, using: hideAgain)
        }
    }

    /// Moonlight's other windows (settings, its add-a-computer window …) get the look when they first come up
    func watchNewWindows() {
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let w = n.object as? NSWindow else { return }
            // a stream: Selucid's chrome over the picture (moonlight_stream.swift)
            if w.identifier?.rawValue == Self.streamWindow { MoonlightStreamDress.shared.dress(w); return }
            guard self.allowMainWindow, !w.isSheet,
                  !NSStringFromClass(type(of: w)).hasPrefix("SelucidCore."), w.contentView != nil,
                  !NSStringFromClass(type(of: w)).hasPrefix("NS") || NSStringFromClass(type(of: w)) == "NSWindow" else { return }
            self.dress(w)
        }
    }

    // MARK: menu

    @objc private func backPicked() { onBack() }

    /// Not in the middle of a stream: the picture would be hidden while the PC is still being played
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(backPicked) ? !streaming : true
    }
}

// MARK: - "민감 정보 가리기"

/// The switch on Moonlight's toolbar that takes addresses and other network details off the screen.
/// Moonlight's own code keeps it (MLPrivacy, DeckKit.swift) and hides them on its pages; this is the
/// same setting for the one place of Selucid's that shows an address (the stream's connection info).
final class Privacy: ObservableObject {
    static let shared = Privacy()
    @Published private(set) var hidden = UserDefaults.standard.bool(forKey: "hideSensitiveInfo")
    private init() {
        NotificationCenter.default.addObserver(forName: Notification.Name("MLPrivacyChanged"), object: nil, queue: .main) { [weak self] _ in
            self?.hidden = UserDefaults.standard.bool(forKey: "hideSensitiveInfo")
        }
    }
}

// MARK: - The pieces drawn on Moonlight's windows

/// Behind Moonlight's pages: the same plain grey as behind the first screen
struct MoonlightBackdrop: View {
    var body: some View {
        Color.selucidGrey.ignoresSafeArea()
    }
}

/// Top left of Moonlight's windows: the glass window buttons, and on the main window the way back to
/// the first screen beside them
struct MoonlightCorner: View {
    var canFullscreen = true
    var action: (WindowAction) -> Void
    var back: (() -> Void)?
    /// From the top of the view (Moonlight's windows place the view itself; Soras's PC list draws it over the page)
    var top: CGFloat = 2
    @State private var overBack = false
    // (made again when the language changes: this view's own texts, and everything under it)
    @ObservedObject var language = Lang.shared
    var body: some View { languageBody.followsLanguage() }

    @ViewBuilder private var languageBody: some View {
        HStack(spacing: 12) {
            TrafficLights(canFullscreen: canFullscreen, action: action)
            if let back { Button(action: back) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 10.5, weight: .bold))
                    Text(T("홈 화면")).font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 10).frame(height: 24)
                // (plain, no glass: glass on Moonlight's pages kept the GPU busy while nothing moved)
                .background(Capsule().fill(Color.ink.opacity(overBack ? 0.18 : 0.09)))
                .overlay(Capsule().stroke(Color.ink.opacity(0.10), lineWidth: 0.5))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { overBack = $0 }
            .accessibilityLabel(T("홈 화면으로")) }
        }
        .frame(height: 24)
        .padding(.leading, 14).padding(.top, top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.12), value: overBack)
    }
}


// MARK: - no Liquid Glass in Moonlight's main window

/// macOS puts its own Liquid Glass on a window's sidebar, toolbar buttons and scroll edges. Each of those
/// samples and blurs what is behind it, so the whole window is composited again whenever anything on
/// the display changes (about 20% of the GPU with the computer page showing). There is no setting that
/// turns it off for one window, so it is taken away piece by piece: toolbar buttons lose their glass, and the
/// blurring layers (under the title bar, along scroll edges) are hidden. AppKit rebuilds those views now and
/// then, so it is done again after each update. (The sidebar is made a plain column in Moonlight's own code.)
enum MoonlightFlat {
    private enum Kind { case leave, hide, glass, mine }
    private static var kinds: [ObjectIdentifier: Kind] = [:]
    private static let fillID = NSUserInterfaceItemIdentifier("selucid.flatFill")

    private static func kind(_ v: NSView) -> Kind {
        let t: AnyClass = type(of: v)
        if let k = kinds[ObjectIdentifier(t)] { return k }
        let name = NSStringFromClass(t)
        let k: Kind
        if name.contains("SelucidCore") { k = .mine }                                    // Selucid's own views: not looked into
        else if name.contains("NSScrollPocket") { k = .hide }                            // the blur along a scroll view's edge
        else if name == "NSGlassEffectView" { k = .glass }
        else { k = .leave }
        kinds[ObjectIdentifier(t)] = k
        return k
    }

    static func keepFlat(_ w: NSWindow) {
        let again: (Notification) -> Void = { [weak w] _ in if let w { flatten(w) } }
        for name in [NSWindow.didUpdateNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: w, queue: .main, using: again)
        }
        flatten(w)
    }

    static func flatten(_ w: NSWindow) {
        guard let frame = w.contentView?.superview else { return }
        // toolbar buttons without the glass they sit on (the one switch AppKit has for it)
        // (set once on each, even where it already reads false: a button made around a view of its own says
        // false and has glass all the same until it is told)
        for item in w.toolbar?.items ?? [] where !told.contains(item) { told.add(item); item.isBordered = false }
        walk(frame, inToolbar: false)
        lead(w)
    }

    private static let told = NSHashTable<NSToolbarItem>.weakObjects()

    /// The toolbar's buttons start right of the sidebar (and of Selucid's own buttons when it is folded away):
    /// the empty item in front of them is made as wide as that takes.
    private static func lead(_ w: NSWindow) {
        guard let space = w.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "SelucidLeadingSpace" })?.view,
              space.window === w, let width = space.constraints.first(where: { $0.identifier == "selucid.width" }),
              let content = w.contentView else { return }
        func split(_ v: NSView, _ depth: Int) -> NSSplitView? {
            if let s = v as? NSSplitView { return s }
            if depth > 6 { return nil }
            for c in v.subviews { if let s = split(c, depth + 1) { return s } }
            return nil
        }
        var edge: CGFloat = 0
        if let s = split(content, 0), s.arrangedSubviews.count > 1, let side = s.arrangedSubviews.first, !s.isSubviewCollapsed(side) {
            edge = side.convert(side.bounds, to: nil).maxX
        }
        let want = max(edge, 186)
        let now = space.convert(space.bounds, to: nil).maxX
        let next = max(1, width.constant + want - now)
        if abs(next - width.constant) > 0.5 { width.constant = next }
    }

    private static func walk(_ v: NSView, inToolbar: Bool) {
        var k = kind(v)
        // a layer that shows what is behind it, blurred (under the title bar, at scroll edges)
        if k == .leave, let l = v.layer, l.isKind(of: backdropLayer) { k = .hide }
        switch k {
        case .mine: return
        case .hide: if !v.isHidden { v.isHidden = true }; return
        case .glass: if inToolbar { fill(v) }
        case .leave: break
        }
        let toolbar = inToolbar || NSStringFromClass(type(of: v)) == "NSToolbarView"
        for s in v.subviews { walk(s, inToolbar: toolbar) }
    }

    private static let backdropLayer: AnyClass = NSClassFromString("CABackdropLayer") ?? CAEmitterLayer.self

    /// The plain shape a toolbar button sits on, in place of its glass
    private static func fill(_ glass: NSView) {
        if glass.subviews.contains(where: { $0.identifier == fillID }) { return }
        let f = FlatFill(frame: glass.bounds)
        f.identifier = fillID
        f.autoresizingMask = [.width, .height]
        glass.addSubview(f, positioned: .below, relativeTo: nil)
    }

    private final class FlatFill: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.borderWidth = 0.5
            colour()
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); colour() }
        /// white on dark, black on light (layers do not follow the appearance by themselves)
        private func colour() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = NSColor.selucidInk.withAlphaComponent(0.09).cgColor
                layer?.borderColor = NSColor.selucidInk.withAlphaComponent(0.10).cgColor
            }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() { super.layout(); layer?.cornerRadius = bounds.height / 2 }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
