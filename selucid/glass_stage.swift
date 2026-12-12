// The way into a stream and out of it (both sides: Soras's picture window and Moonlight's):
//
//   in:  what was in the window fades away and the window is clear Liquid Glass, with a soft light behind it:
//        light grey, coming like drops of paint that fall and spread. The glass goes to the middle of the
//        screen at 70 % of it, 16:10 (or to the side of the screen the split picture has), and waits there
//        until the picture can be shown (so the loading has a place). One picture of the stream is then taken
//        and its average colour worked out: a light of that colour drops in the middle, spreads over the
//        glass, and only once it has does the picture come in on it, while the glass fades away.
//   out: the same backwards. The glass comes on over the whole picture, lit wide in the last picture's colour,
//        and the picture fades into it; the colour draws back to the middle and is gone, and the grey drops
//        are what is left. (Ending the session: the glass waits like this until the session is known to be
//        over.) The glass then goes to where the window with the computers was, and that window's content
//        comes in as the glass fades.
//
// Nothing here has to be quick: each step waits for the one before, and for what it shows to be ready.
//
// The glass is a window of its own (GlassStage) under the window that is changing: that one is made
// see-through for the time (SeeThrough).

import AppKit
import AVFoundation
import CoreImage
import QuartzCore

/// How the glass of an empty place looks (behind a stream that is coming or going, around a picture that
/// does not fill its window): the system's clear glass as it is (what SwiftUI's .glassEffect(.clear) gives),
/// and the same whatever look the app or the system is set to.
enum GlassLook {
    static let alpha: CGFloat = 1
    static func dress(_ g: NSGlassEffectView, lens: Bool = false) {
        g.style = .clear
        g.appearance = NSAppearance(named: .darkAqua)
        g.alphaValue = alpha
        if lens { Self.lens(g) }
    }
    /// Glass like a drop of water: nothing of its own colour and no blur, only what is under it bent hard at
    /// the rim (and that also when what is under it is the desktop or another app's window). The public
    /// styles do not go this far and follow the system's "tint" slider; this is one of the system's own kinds
    /// of glass, asked for by number. If a later macOS does not know it, the glass stays the clear style.
    static func lens(_ g: NSGlassEffectView) {
        g.style = .clear
        guard g.responds(to: NSSelectorFromString("set_variant:")) else { return }
        g.setValue(11, forKey: "_variant")
    }
}

/// Clear Liquid Glass with a soft light behind it. The light is a few round glows that come like drops of
/// paint (small and bright, then spreading and fading), and one large glow that can spread over everything.
/// All of it is moved by the render server (nothing is drawn by hand per frame).
final class GlassLight: NSView {
    static let grey = NSColor(white: 0.84, alpha: 1)

    private let glass = NSGlassEffectView()
    private let back = NSView()
    private let lights = CALayer()
    private let bed = CAGradientLayer()
    private let flood = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let rimShape = CAShapeLayer()
    private var drops: [CAGradientLayer] = []
    /// (where in the view, how large against its shorter side, how long one fall takes, when in that it starts)
    private static let kinds: [(x: CGFloat, y: CGFloat, size: CGFloat, seconds: Double, at: Double)] = [
        (0.24, 0.66, 0.95, 4.6, 0.00),
        (0.71, 0.38, 1.10, 5.3, 0.31),
        (0.47, 0.22, 0.80, 4.1, 0.58),
        (0.84, 0.74, 0.85, 5.9, 0.12),
        (0.14, 0.27, 0.75, 4.9, 0.74),
        (0.57, 0.79, 1.00, 5.5, 0.45),
    ]
    private(set) var colour = GlassLight.grey
    private(set) var wide = false
    private var gatherEnd = 0.0
    var radius: CGFloat { didSet { glass.cornerRadius = radius; lights.cornerRadius = radius; place() } }

    init(frame: NSRect, radius: CGFloat) {
        self.radius = radius
        super.init(frame: frame)
        wantsLayer = true
        // under the glass: the light
        back.frame = bounds
        back.autoresizingMask = [.width, .height]
        back.wantsLayer = true
        addSubview(back)
        lights.masksToBounds = true
        lights.cornerRadius = radius
        lights.cornerCurve = .continuous
        back.layer?.addSublayer(lights)
        for g in [bed, flood] {
            g.type = .radial
            g.startPoint = CGPoint(x: 0.5, y: 0.5)
            g.endPoint = CGPoint(x: 1, y: 1)
            lights.addSublayer(g)
        }
        bed.opacity = 0.16
        flood.opacity = 0
        flood.transform = CATransform3DMakeScale(0.3, 0.3, 1)
        for _ in Self.kinds {
            let d = CAGradientLayer()
            d.type = .radial
            d.startPoint = CGPoint(x: 0.5, y: 0.5)
            d.endPoint = CGPoint(x: 1, y: 1)
            d.opacity = 0
            lights.addSublayer(d)
            drops.append(d)
        }
        paint(colour)
        for d in drops { d.colors = Self.stops(Self.grey, soft: true); d.locations = [0, 0.4, 1] }
        bed.colors = Self.stops(Self.grey, soft: true); bed.locations = [0, 0.5, 1]
        GlassLook.dress(glass, lens: true)
        glass.cornerRadius = radius
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
        // a faint line on the edge of the glass, over the glass's own
        let edge = NSView(frame: bounds)
        edge.autoresizingMask = [.width, .height]
        edge.wantsLayer = true
        addSubview(edge)
        rim.colors = [NSColor(white: 1, alpha: 0.22).cgColor, NSColor(white: 1, alpha: 0.04).cgColor, NSColor(white: 1, alpha: 0.12).cgColor]
        rim.locations = [0, 0.5, 1]
        rim.startPoint = CGPoint(x: 0.2, y: 1); rim.endPoint = CGPoint(x: 0.8, y: 0)
        rimShape.fillColor = nil
        rimShape.strokeColor = NSColor.white.cgColor
        rimShape.lineWidth = 1
        rim.mask = rimShape
        edge.layer?.addSublayer(rim)
        place()
        fall()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private static func stops(_ c: NSColor, soft: Bool) -> [CGColor] {
        soft ? [c.withAlphaComponent(0.9).cgColor, c.withAlphaComponent(0.42).cgColor, c.withAlphaComponent(0).cgColor]
             : [c.withAlphaComponent(1).cgColor, c.withAlphaComponent(0.8).cgColor, c.withAlphaComponent(0).cgColor]
    }
    /// (the drops stay grey: the colour is the large light's alone)
    private func paint(_ c: NSColor) { paint(PictureTones(c)) }
    /// The large light in the picture's own colours: its middle's in the middle, around that the colour of
    /// what is around the middle, and the colour of its edges outermost, each running into the next. The
    /// light is 2.1 times the glass's longer side across, so the picture's middle fifth ends about a tenth
    /// of the way out, the ring around it at three tenths, and the edges near a half.
    private func paint(_ t: PictureTones) {
        flood.colors = [t.centre.cgColor, t.centre.cgColor, t.ring.cgColor, t.outer.cgColor,
                        t.outer.withAlphaComponent(0.8).cgColor, t.outer.withAlphaComponent(0).cgColor]
        flood.locations = [0, 0.05, 0.2, 0.4, 0.62, 1]
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lights.frame = bounds
        let short = min(bounds.width, bounds.height), long = max(bounds.width, bounds.height)
        for (d, k) in zip(drops, Self.kinds) {
            d.bounds = CGRect(x: 0, y: 0, width: short * k.size, height: short * k.size)
            d.position = CGPoint(x: bounds.width * k.x, y: bounds.height * k.y)
        }
        for g in [bed, flood] {
            g.bounds = CGRect(x: 0, y: 0, width: long * 2.1, height: long * 2.1)
            g.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        rim.frame = bounds
        rimShape.frame = bounds
        rimShape.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: max(radius - 0.5, 0), cornerHeight: max(radius - 0.5, 0), transform: nil)
        rim.isHidden = radius <= 0
        CATransaction.commit()
    }
    override func layout() { super.layout(); place() }

    /// The drops: each lands small and bright, spreads, and fades, over and over, each in its own time
    private func fall() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            for d in drops { d.opacity = 0.35 }
            return
        }
        for (d, k) in zip(drops, Self.kinds) {
            let spread = CAKeyframeAnimation(keyPath: "transform.scale")
            spread.values = [0.06, 0.62, 1.0, 1.12]
            spread.keyTimes = [0, 0.22, 0.7, 1]
            spread.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear)]
            let glow = CAKeyframeAnimation(keyPath: "opacity")
            glow.values = [0, 0.95, 0.6, 0]
            glow.keyTimes = [0, 0.1, 0.55, 1]
            let both = CAAnimationGroup()
            both.animations = [spread, glow]
            both.duration = k.seconds * SLOW
            both.repeatCount = .infinity
            both.timeOffset = k.seconds * SLOW * k.at
            d.add(both, forKey: "fall")
        }
    }

    /// The large light is there at once, spread over the whole glass, in this colour (the way out starts so)
    func flood(_ c: NSColor) { flood(PictureTones(c)) }
    func flood(_ t: PictureTones) {
        colour = t.ring
        wide = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flood.removeAllAnimations()
        paint(t)
        flood.transform = CATransform3DIdentity
        flood.opacity = 0.95
        CATransaction.commit()
    }

    /// A light of this colour drops in the middle of the glass and spreads over it; `then` once it has
    /// spread over nearly all of it
    func drop(_ c: NSColor, then: @escaping () -> Void) { drop(PictureTones(c), then: then) }
    /// (in the picture's colours: the drop lands in the colour of its middle, and as it spreads the colours
    /// of what is around the middle and of the edges follow it out)
    func drop(_ t: PictureTones, then: @escaping () -> Void) {
        guard !GlassStage.reduced else { flood(t); then(); return }
        colour = t.ring
        wide = true
        let seconds = 1.9 * SLOW
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        paint(t)
        flood.transform = CATransform3DIdentity
        flood.opacity = 0.95
        CATransaction.commit()
        // lands as a small bright dot (a little too large, and back), rests a moment, and spreads
        let grow = CAKeyframeAnimation(keyPath: "transform.scale")
        grow.values = [0.0, 0.085, 0.065, 0.07, 1.0]
        grow.keyTimes = [0, 0.09, 0.16, 0.26, 1]
        grow.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut),
                                CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(controlPoints: 0.5, 0, 0.2, 1)]
        let glow = CAKeyframeAnimation(keyPath: "opacity")
        glow.values = [0, 1, 1, 0.95]
        glow.keyTimes = [0, 0.07, 0.3, 1]
        let both = CAAnimationGroup()
        both.animations = [grow, glow]
        both.duration = seconds
        flood.add(both, forKey: "drop")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds * 0.9, execute: then)
    }

    /// The large light draws back to the middle and is gone (the grey drops are what is left); then `then`
    func gather(then: @escaping () -> Void = {}) {
        guard wide else {
            // (already drawing back: `then` when that is over)
            let left = gatherEnd - CACurrentMediaTime()
            if left > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + left, execute: then) } else { then() }
            return
        }
        wide = false
        guard !GlassStage.reduced else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            flood.opacity = 0
            CATransaction.commit()
            then(); return
        }
        let seconds = 1.2 * SLOW
        gatherEnd = CACurrentMediaTime() + seconds
        let now = flood.presentation() ?? flood
        let shrink = CAKeyframeAnimation(keyPath: "transform.scale")
        shrink.values = [now.value(forKeyPath: "transform.scale") ?? 1, 0.07, 0.0]
        shrink.keyTimes = [0, 0.82, 1]
        shrink.timingFunctions = [CAMediaTimingFunction(controlPoints: 0.6, 0, 0.3, 1), CAMediaTimingFunction(name: .easeIn)]
        let glow = CAKeyframeAnimation(keyPath: "opacity")
        glow.values = [now.opacity, 0.95, 0]
        glow.keyTimes = [0, 0.8, 1]
        let both = CAAnimationGroup()
        both.animations = [shrink, glow]
        both.duration = seconds
        flood.add(both, forKey: "drop")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flood.opacity = 0
        flood.transform = CATransform3DMakeScale(0.01, 0.01, 1)
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: then)
    }
}

/// The window of glass under a window that is on its way into or out of a stream
final class GlassStage: NSWindow {
    static let radius: CGFloat = 18
    let light: GlassLight

    init(frame: NSRect) {
        light = GlassLight(frame: NSRect(origin: .zero, size: frame.size), radius: Self.radius)
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        light.autoresizingMask = [.width, .height]
        contentView = light
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }

    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Where a stream waits: 70 % of the screen each way, cut to 16:10, in the middle
    static func place(on scr: NSScreen) -> NSRect {
        let f = scr.frame, v = scr.visibleFrame
        var w = f.width * 0.7, h = f.height * 0.7
        if w / h > 1.6 { w = h * 1.6 } else { h = w / 1.6 }
        w = w.rounded(); h = h.rounded()
        return NSRect(x: (v.midX - w / 2).rounded(), y: (v.midY - h / 2).rounded(), width: w, height: h)
    }
    /// The largest piece of `box` in the shape `shape` (width / height), in its middle
    static func fit(_ shape: CGFloat, in box: NSRect) -> NSRect {
        guard shape > 0 else { return box }
        var w = box.width, h = box.height
        if w / h > shape { w = h * shape } else { h = w / shape }
        w = w.rounded(); h = h.rounded()
        return NSRect(x: (box.midX - w / 2).rounded(), y: (box.midY - h / 2).rounded(), width: w, height: h)
    }

    /// Under `w`, where it is. `fade`: the glass comes on over that long (0: it is there at once)
    func show(under w: NSWindow, fade: Double = 0) {
        setFrame(w.frame, display: true)
        alphaValue = fade > 0 ? 0 : 1
        order(.below, relativeTo: w.windowNumber)
        if fade > 0 { Fade.window(self, to: 1, fade) }
    }
    /// Fades away and is gone
    func leave(_ seconds: Double = 0.5, then: @escaping () -> Void = {}) {
        Fade.window(self, to: 0, seconds) { [self] in parent?.removeChildWindow(self); orderOut(nil); then() }
    }
}

/// Things that come and go by fading
enum Fade {
    static func window(_ w: NSWindow, to alpha: CGFloat, _ seconds: Double, then: @escaping () -> Void = {}) {
        if GlassStage.reduced || seconds <= 0 { w.alphaValue = alpha; then(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = seconds * SLOW
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            w.animator().alphaValue = alpha
        }, completionHandler: then)
    }
    static func view(_ v: NSView?, to alpha: CGFloat, _ seconds: Double, then: @escaping () -> Void = {}) {
        guard let v else { then(); return }
        if GlassStage.reduced || seconds <= 0 { v.alphaValue = alpha; then(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = seconds * SLOW
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            v.animator().alphaValue = alpha
        }, completionHandler: then)
    }
    /// A layer that is not a view's own to animate through the view (the picture's layer)
    static func layer(_ l: CALayer?, to alpha: Float, _ seconds: Double, then: @escaping () -> Void = {}) {
        guard let l else { then(); return }
        if GlassStage.reduced || seconds <= 0 { l.opacity = alpha; then(); return }
        CATransaction.begin()
        CATransaction.setCompletionBlock(then)
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = (l.presentation() ?? l).opacity
        a.toValue = alpha
        a.duration = seconds * SLOW
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        l.add(a, forKey: "fade")
        l.opacity = alpha
        CATransaction.commit()
    }
}

/// The average colour of a picture (Core Image's CIAreaAverage), a little lifted so that a dark picture
/// still gives a light that can be seen
enum PictureColour {
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    static func of(_ image: CIImage) -> NSColor? {
        guard !image.extent.isEmpty, !image.extent.isInfinite,
              let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: image.extent)]),
              let out = f.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        context.render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let c = NSColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: min(1, s * 1.15), brightness: max(b, 0.38), alpha: 1)
    }
    static func of(_ buffer: CVPixelBuffer) -> NSColor? { of(CIImage(cvPixelBuffer: buffer)) }

    /// The average of a part of a picture, as it is (not lifted): red, green, blue, 0...1
    private static func average(_ image: CIImage, _ part: CGRect) -> (CGFloat, CGFloat, CGFloat)? {
        guard !part.isEmpty,
              let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: part)]),
              let out = f.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        context.render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (CGFloat(px[0]) / 255, CGFloat(px[1]) / 255, CGFloat(px[2]) / 255)
    }
    private static func lifted(_ c: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        let k = { (v: CGFloat) in min(max(v, 0), 1) }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        NSColor(srgbRed: k(c.0), green: k(c.1), blue: k(c.2), alpha: 1).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: min(1, s * 1.15), brightness: max(b, 0.38), alpha: 1)
    }
    /// The picture cut in five by five: the colour of the piece in the middle, of the eight pieces around
    /// it, and of the sixteen at the edges (each the average of its pieces)
    static func tones(of image: CIImage) -> PictureTones? {
        let e = image.extent
        guard !e.isEmpty, !e.isInfinite else { return nil }
        let w = e.width / 5, h = e.height / 5
        guard let all = average(image, e),
              let nine = average(image, CGRect(x: e.minX + w, y: e.minY + h, width: w * 3, height: h * 3)),
              let one = average(image, CGRect(x: e.minX + w * 2, y: e.minY + h * 2, width: w, height: h)) else { return nil }
        // (the ring is the nine without the one, the edge all twenty-five without the nine)
        let ring = ((nine.0 * 9 - one.0) / 8, (nine.1 * 9 - one.1) / 8, (nine.2 * 9 - one.2) / 8)
        let outer = ((all.0 * 25 - nine.0 * 9) / 16, (all.1 * 25 - nine.1 * 9) / 16, (all.2 * 25 - nine.2 * 9) / 16)
        var t = PictureTones(centre: lifted(one), ring: lifted(ring), outer: lifted(outer))
        t.raw = [one.0, one.1, one.2, ring.0, ring.1, ring.2, outer.0, outer.1, outer.2]
        return t
    }
    static func tones(of buffer: CVPixelBuffer) -> PictureTones? { tones(of: CIImage(cvPixelBuffer: buffer)) }
    /// (of the picture a display layer is showing now: nil until it has shown one)
    static func tones(of layer: AVSampleBufferDisplayLayer) -> PictureTones? {
        layer.sampleBufferRenderer.displayedPixelBuffer().flatMap { tones(of: $0) }
    }
    static func of(_ image: CGImage) -> NSColor? { of(CIImage(cgImage: image)) }
    /// The picture a display layer is showing now (nil until it has shown one)
    static func of(_ layer: AVSampleBufferDisplayLayer) -> NSColor? {
        let b = layer.sampleBufferRenderer.displayedPixelBuffer()
        let c = b.flatMap { of($0) }
        if UserDefaults.standard.bool(forKey: "stageDemo") {
            let line = "\(Date()) buffer \(b != nil) colour \(String(describing: c))\n"
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Soras-stage.log")
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
            else { try? line.write(to: url, atomically: true, encoding: .utf8) }
        }
        return c
    }
}

/// A picture's colours for the light under the glass: of its middle, of what is around the middle, and of
/// its edges (PictureColour.tones)
struct PictureTones {
    var centre: NSColor, ring: NSColor, outer: NSColor
    /// The three as they were in the picture (not lifted), red green blue each: for telling two pictures apart
    var raw: [CGFloat] = []
    init(centre: NSColor, ring: NSColor, outer: NSColor) { self.centre = centre; self.ring = ring; self.outer = outer }
    /// (one colour all over)
    init(_ c: NSColor) { centre = c; ring = c; outer = c }
    static let grey = PictureTones(GlassLight.grey)
    /// Nearly black all over (a screen that is changing its resolution, a picture not there yet)
    var dark: Bool { !raw.isEmpty && (raw.max() ?? 1) < 0.05 }
    /// How far apart two pictures' colours are (0: the same; the largest difference of any one value)
    func differs(from o: PictureTones) -> CGFloat {
        guard raw.count == o.raw.count, !raw.isEmpty else { return 1 }
        return zip(raw, o.raw).map { abs($0 - $1) }.max() ?? 1
    }
}

/// A window that is see-through for a while (what is under it is the glass), and as it was again
struct SeeThrough {
    private weak var window: NSWindow?
    private let opaque: Bool, colour: NSColor?, shadow: Bool
    init(_ w: NSWindow) {
        window = w
        opaque = w.isOpaque; colour = w.backgroundColor; shadow = w.hasShadow
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
    }
    func restore() {
        guard let w = window else { return }
        w.isOpaque = opaque
        w.backgroundColor = colour
        w.hasShadow = shadow
        w.invalidateShadow()
    }
}
