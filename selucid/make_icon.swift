// Draws the app icon into an .iconset folder: Moonlight's icon with its right half empty (outlines only), a half moon.
//   make_icon <folder>             the Mac app's icon (left half filled)
//   make_icon <folder> --android   the same turned round, for the Android app (right half filled)
//   make_icon <res> --android-res  the Android app's launcher icons into its res folder (mipmap-*):
//                                  ic_launcher (whole icon) and ic_launcher_foreground (the disc alone, for
//                                  the adaptive icon; its slate background is values/ic_launcher_background.xml)
import AppKit
let out = CommandLine.arguments[1]
let androidRes = CommandLine.arguments.contains("--android-res")
let android = androidRes || CommandLine.arguments.contains("--android")
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
/// plate: the slate rounded square is drawn; disc: the disc's radius as a part of the side
func draw(_ px: Int, plate: Bool = true, disc: CGFloat = 0.32, inset: CGFloat = 0.1) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), ctx = NSGraphicsContext.current!.cgContext
    // Moonlight's own icon (slate square, white disc cut into eight), with its right half left empty:
    // only the outlines of those four slices
    let inset = s * inset, rect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    if plate {
        let bg = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
        NSColor(red: 0.333, green: 0.357, blue: 0.388, alpha: 1).setFill()
        bg.fill()
    }
    let c = CGPoint(x: s * 0.5, y: s * 0.5), r = s * disc
    let gap = s * 0.0135                // half a cut
    let line = s * 0.016                // the outline of an empty slice
    // a slice, angles from 12 o'clock clockwise (y up: x = sin, y = cos), its edges pulled in by `pull`
    func slice(_ i: Int, pull: CGFloat) -> CGPath {
        let g = gap + pull, rr = r - pull
        let lean = asin(g / rr)
        func at(_ a: CGFloat, _ d: CGFloat) -> CGPoint { CGPoint(x: c.x + d * sin(a), y: c.y + d * cos(a)) }
        let a0 = CGFloat(i) * .pi / 4, a1 = a0 + .pi / 4
        let p = CGMutablePath()
        p.move(to: at(a0 + .pi / 8, g / sin(.pi / 8)))
        for k in 0...32 {
            p.addLine(to: at((a0 + lean) + (a1 - a0 - 2 * lean) * CGFloat(k) / 32, rr))
        }
        p.closeSubpath()
        return p
    }
    ctx.setFillColor(NSColor.white.cgColor)
    let filled = android ? 0..<4 : 4..<8, empty = android ? 4..<8 : 0..<4
    for i in filled { ctx.addPath(slice(i, pull: 0)) }      // Mac: left half filled (Android: right half)
    ctx.fillPath()
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(line)
    ctx.setLineJoin(.round)
    for i in empty { ctx.addPath(slice(i, pull: line / 2)) }   // the other half: outlines only
    ctx.strokePath()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
if androidRes {
    // launcher icon 48 dp, adaptive foreground 108 dp (of which about 72 dp show): the disc keeps the
    // Mac icon's size against the visible part (0.32 of 0.8 there = 0.4; 0.4 × 72/108 ≈ 0.267)
    for (dpi, scale) in [("mdpi", 1.0), ("hdpi", 1.5), ("xhdpi", 2.0), ("xxhdpi", 3.0), ("xxxhdpi", 4.0)] {
        let dir = "\(out)/mipmap-\(dpi)"
        try! draw(Int(48 * scale), inset: 0.04).write(to: URL(fileURLWithPath: "\(dir)/ic_launcher.png"))
        try! draw(Int(108 * scale), plate: false, disc: 0.267).write(to: URL(fileURLWithPath: "\(dir)/ic_launcher_foreground.png"))
    }
    try! draw(512, inset: 0.04).write(to: URL(fileURLWithPath: "\(out)/../ic_launcher-web.png"))
    exit(0)
}
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
