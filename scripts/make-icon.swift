// Draws the SwingTrader app icon and writes Resources/AppIcon.icns.
// Run from the project root:  swift scripts/make-icon.swift
import AppKit
import CoreGraphics

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

func drawIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s / 1024, y: s / 1024)   // draw in a 1024 space (origin bottom-left)

    // macOS icon grid: 824×824 rounded square centred in 1024.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.45))
    ctx.addPath(tilePath); ctx.setFillColor(rgb(20, 24, 60)); ctx.fillPath()
    ctx.restoreGState()

    // Background gradient: deep navy → indigo
    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    let bg = CGGradient(colorsSpace: nil, colors: [rgb(12, 17, 46), rgb(38, 40, 112), rgb(70, 56, 160)] as CFArray,
                        locations: [0, 0.6, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 200, y: 100), end: CGPoint(x: 824, y: 924), options: [])

    // Subtle grid lines
    ctx.setStrokeColor(rgb(255, 255, 255, 0.06)); ctx.setLineWidth(4)
    for y in stride(from: 260, through: 800, by: 135) {
        ctx.move(to: CGPoint(x: 100, y: CGFloat(y))); ctx.addLine(to: CGPoint(x: 924, y: CGFloat(y)))
    }
    ctx.strokePath()

    // Candlesticks: (centerX, low, open, close, high, bullish)
    let candles: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, Bool)] = [
        (300, 250, 300, 470, 530, true),
        (470, 360, 560, 420, 610, false),
        (640, 400, 440, 700, 770, true),
    ]
    let green = rgb(46, 214, 128), red = rgb(255, 82, 92)
    for (x, low, open, close, high, up) in candles {
        let col = up ? green : red
        ctx.setStrokeColor(col); ctx.setLineWidth(14); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: x, y: low)); ctx.addLine(to: CGPoint(x: x, y: high)); ctx.strokePath()
        let body = CGRect(x: x - 45, y: min(open, close), width: 90, height: abs(close - open))
        ctx.addPath(CGPath(roundedRect: body, cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.setFillColor(col); ctx.fillPath()
    }

    // Swing arrow: curve dipping then rising to top-right
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 200, y: 420))
    arrow.addCurve(to: CGPoint(x: 770, y: 790),
                   control1: CGPoint(x: 380, y: 180), control2: CGPoint(x: 560, y: 640))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 30, color: rgb(255, 214, 90, 0.6))
    ctx.addPath(arrow)
    ctx.setStrokeColor(rgb(255, 205, 70)); ctx.setLineWidth(42); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.strokePath()
    // Arrow head pointing along the end tangent
    let tip = CGPoint(x: 820, y: 838)
    let dir = CGVector(dx: 770 - 560, dy: 790 - 640)
    let len = hypot(dir.dx, dir.dy)
    let ux = dir.dx / len, uy = dir.dy / len
    let back = CGPoint(x: tip.x - ux * 150, y: tip.y - uy * 150)
    let head = CGMutablePath()
    head.move(to: tip)
    head.addLine(to: CGPoint(x: back.x - uy * 85, y: back.y + ux * 85))
    head.addLine(to: CGPoint(x: back.x + uy * 85, y: back.y - ux * 85))
    head.closeSubpath()
    ctx.addPath(head); ctx.setFillColor(rgb(255, 205, 70)); ctx.fillPath()
    ctx.restoreGState()

    // Top gloss
    let gloss = CGGradient(colorsSpace: nil, colors: [rgb(255, 255, 255, 0.14), rgb(255, 255, 255, 0)] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 600), options: [])
    ctx.restoreGState()

    return ctx.makeImage()!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: "build-icon/AppIcon.iconset")
try? fm.removeItem(at: iconset.deletingLastPathComponent())
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let rep = NSBitmapImageRep(cgImage: drawIcon(size: px))
        try! rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
let preview = NSBitmapImageRep(cgImage: drawIcon(size: 1024))
try! preview.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build-icon/AppIcon-1024.png"))
print("Wrote \(iconset.path)")
