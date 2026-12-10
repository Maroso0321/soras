// Selucid: keeping its own screens (the first screen, the scrcpy screen) light on the GPU.
// What is behind them is plain grey now (Color.selucidGrey: nothing behind a window is captured or
// blurred any more). What is left here is the glass itself:
//
//  - StillContent: every piece of Liquid Glass bends what is under it, and the window server redraws it
//    on every frame. When the first animations are over and the pointer is not on the window, the whole
//    window is captured as one picture and the live views are hidden: then there is nothing left to draw.
//    The pointer coming in, a key, or anything the screen shows changing brings the live views back at
//    once; a moment after things are quiet again, the picture is taken anew.
//
// It needs the Screen Recording permission (it captures the window). Without it the live glass is used,
// as before.

import AppKit
import Combine
import ScreenCaptureKit
import SwiftUI

enum ScreenGrab {
    static var allowed: Bool { CGPreflightScreenCaptureAccess() && !DEBUG_OFF.contains("capture") }

    /// The displays and windows, kept for a while (asking the system for them costs more than the capture itself)
    private static var cached: (time: Double, content: SCShareableContent)?
    static func content(_ done: @escaping (SCShareableContent?) -> Void) {
        if let c = cached, CACurrentMediaTime() - c.time < 20 { done(c.content); return }
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            DispatchQueue.main.async {
                if let content { cached = (CACurrentMediaTime(), content) }
                done(content)
            }
        }
    }
    static func forget() { cached = nil }

    /// Asks macOS for the Screen Recording permission once (the first time Selucid starts). Without it
    /// everything works as before, only heavier on the GPU; the app menu then offers to open the settings.
    static func askOnce() {
        guard !PREVIEW, !CGPreflightScreenCaptureAccess(), !UserDefaults.standard.bool(forKey: "askedScreenRecording") else { return }
        UserDefaults.standard.set(true, forKey: "askedScreenRecording")
        CGRequestScreenCaptureAccess()
    }
    /// System Settings, at Screen Recording
    static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(u) }
    }

}

// MARK: - The window as one still picture

/// Shows a picture and takes no clicks
final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Holds live views (a SwiftUI screen); when nothing happens for a moment they are stood in for by a
/// picture of the window, so that the glass in them is not drawn again and again.
final class StillContent: NSView {
    let live: NSView
    private let still = PassThroughView()
    private(set) var stillShown = false
    /// Besides being quiet: whether a picture may be taken now (e.g. the scrcpy window only on its options screen)
    var allowed: () -> Bool = { true }
    /// How long after the last change the picture is taken
    var quiet: TimeInterval = 1.2
    private var settle: DispatchWorkItem?
    private var tracking: NSTrackingArea?
    /// Counts changes, so that a picture taken while something changed is not used
    private var generation = 0
    /// The hash of the last picture taken (0: none yet)
    private var lastLook: UInt64 = 0
    private var bag: [AnyCancellable] = []
    private var observers: [NSObjectProtocol] = []

    init(live: NSView) {
        self.live = live
        super.init(frame: live.frame)
        wantsLayer = true
        live.frame = bounds
        live.autoresizingMask = [.width, .height]
        addSubview(live)
        still.wantsLayer = true
        still.layer!.contentsGravity = .resize
        still.frame = bounds
        still.autoresizingMask = [.width, .height]
        still.isHidden = true
        addSubview(still)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Wakes the live views whenever this model changes
    func follow<P: Publisher>(_ p: P) where P.Failure == Never {
        p.sink { [weak self] _ in self?.poke() }.store(in: &bag)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let w = window else { return }
        let nc = NotificationCenter.default
        // the window changing size is drawn live; what is behind changing needs a new picture
        observers.append(nc.addObserver(forName: NSWindow.didResizeNotification, object: w, queue: .main) { [weak self] _ in self?.poke() })
        observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
            self?.settleSoon()
        })
        poke()
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with e: NSEvent) { wake() }
    /// A click (or anything else looking for a view here) wakes the live views first, so it lands on them
    override func hitTest(_ point: NSPoint) -> NSView? {
        if stillShown, let t = NSApp.currentEvent?.type, [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel].contains(t) {
            wake(); settleSoon()
        }
        return super.hitTest(point)
    }
    override func mouseExited(with e: NSEvent) { settleSoon() }

    /// While the window springs to another size and what is on it is not shown anyway (the first screen
    /// turning into another window, or back): the live views keep the size they have, in the middle, so
    /// they are not laid out again for every frame of the spring (on a 60 Hz, slower Mac that cost 2-3
    /// frames each). `over` (e.g. the window's three buttons) stays in the window's top left corner meanwhile.
    private(set) var held = false
    private var over: NSView?
    func hold(_ on: Bool, over top: NSView? = nil) {
        guard on != held else { return }
        held = on
        over?.removeFromSuperview(); over = nil
        if on {
            wake()
            live.autoresizingMask = []
            centreLive()
            if let top {
                top.frame.origin = NSPoint(x: 0, y: bounds.height - top.frame.height)
                top.autoresizingMask = [.minYMargin, .maxXMargin]
                addSubview(top)
                over = top
            }
        } else {
            live.frame = bounds
            live.autoresizingMask = [.width, .height]
        }
    }
    private func centreLive() {
        live.setFrameOrigin(NSPoint(x: ((bounds.width - live.frame.width) / 2).rounded(), y: ((bounds.height - live.frame.height) / 2).rounded()))
    }
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        if held { centreLive() }
    }

    /// The live views, now
    func wake() {
        generation += 1
        lastLook = 0
        settle?.cancel(); settle = nil
        guard stillShown else { return }
        stillShown = false
        live.isHidden = false
        still.isHidden = true
    }

    /// Something changed: live views, and a new picture once it is quiet again
    func poke(quiet q: TimeInterval? = nil) {
        wake()
        settleSoon(q)
    }

    private func settleSoon(_ q: TimeInterval? = nil) {
        settle?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.takePicture() }
        settle = job
        DispatchQueue.main.asyncAfter(deadline: .now() + (q ?? quiet) * SLOW, execute: job)
    }

    private var pointerInside: Bool {
        guard let w = window else { return false }
        return bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil))
    }

    private func takePicture() {
        settle = nil
        // (not with VoiceOver: a hidden view is gone for it too)
        guard !stillShown, !held, ScreenGrab.allowed, !DEBUG_OFF.contains("still"), !NSWorkspace.shared.isVoiceOverEnabled, allowed(), !isHiddenOrHasHiddenAncestor, !pointerInside,
              let w = window, w.isVisible, !w.isMiniaturized, w.occlusionState.contains(.visible),
              !w.styleMask.contains(.fullScreen) else { return }
        let gen = generation
        let id = CGWindowID(w.windowNumber)
        let size = w.frame.size, scale = w.backingScaleFactor
        ScreenGrab.content { [weak self] content in
            guard let self, gen == self.generation else { return }
            guard let scw = content?.windows.first(where: { $0.windowID == id }) else {
                ScreenGrab.forget()   // a window this new is not in the kept list yet
                self.settleSoon()
                return
            }
            let c = SCStreamConfiguration()
            c.width = Int(size.width * scale)
            c.height = Int(size.height * scale)
            c.showsCursor = false
            c.ignoreShadowsSingleWindow = true
            SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: scw), configuration: c) { [weak self] img, _ in
                let h = img.map(StillContent.hash) ?? 0
                DispatchQueue.main.async {
                    guard let self, let img, gen == self.generation, !self.pointerInside, self.allowed(),
                          w.frame.size == size else { return }
                    // still moving (an animation of its own, nothing the model said)? look again in a moment;
                    // only a picture the same as the one before is used
                    guard h == self.lastLook else {
                        self.lastLook = h
                        self.settleSoon(0.3)
                        return
                    }
                    self.still.layer!.contents = img
                    self.still.isHidden = false
                    self.live.isHidden = true
                    self.stillShown = true
                }
            }
        }
    }

    /// Hash of the picture: a few bytes of each row are enough to see whether anything moved
    private static func hash(_ img: CGImage) -> UInt64 {
        guard let data = img.dataProvider?.data, let b = CFDataGetBytePtr(data) else { return 0 }
        let n = CFDataGetLength(data)
        var h: UInt64 = 0xcbf29ce484222325, i = 0
        while i < n { h = (h ^ UInt64(b[i])) &* 0x100000001b3; i += 7 }
        return h | 1
    }
}
