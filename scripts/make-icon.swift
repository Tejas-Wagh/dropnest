// Draws the app icon. Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func shadow(_ alpha: CGFloat, _ blur: CGFloat, _ dy: CGFloat) {
    let s = NSShadow()
    s.shadowColor = .black.withAlphaComponent(alpha)
    s.shadowBlurRadius = blur
    s.shadowOffset = NSSize(width: 0, height: dy)
    s.set()
}
func isolated(_ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    body()
    NSGraphicsContext.restoreGraphicsState()
}

/// A sheet of paper with three lines of text, turned around its center.
func paper(center: NSPoint, size: NSSize, degrees: CGFloat, fill: Int, ink: Int) {
    isolated {
        let turn = NSAffineTransform()
        turn.translateX(by: center.x, yBy: center.y)
        turn.rotate(byDegrees: degrees)
        turn.concat()
        shadow(0.22, 22, -8)
        rgb(fill).setFill()
        rounded(-size.width / 2, -size.height / 2, size.width, size.height, 30).fill()
        NSShadow().set()
        rgb(ink, 0.45).setFill()
        for line in 0..<3 {
            rounded(-size.width / 2 + 38, size.height / 2 - 70 - CGFloat(line) * 48,
                    line == 2 ? size.width * 0.4 : size.width - 76, 18, 9).fill()
        }
    }
}

/// Files tucked into a pocket, drawn on a 1024-point canvas.
func draw() {
    let tile = rounded(100, 100, 824, 824, 185)
    NSGradient(starting: rgb(0x8B6CFF), ending: rgb(0x4B2FD6))!.draw(in: tile, angle: -90)
    tile.addClip()

    paper(center: NSPoint(x: 380, y: 590), size: NSSize(width: 270, height: 350), degrees: 14, fill: 0xFFD166, ink: 0x8A5A00)
    paper(center: NSPoint(x: 644, y: 590), size: NSSize(width: 270, height: 350), degrees: -14, fill: 0x7CE7D6, ink: 0x0B6B5E)
    paper(center: NSPoint(x: 512, y: 630), size: NSSize(width: 280, height: 370), degrees: 0, fill: 0xFFFFFF, ink: 0x4B2FD6)

    isolated {
        let pocket = NSBezierPath()
        pocket.move(to: NSPoint(x: 196, y: 520))
        pocket.curve(to: NSPoint(x: 828, y: 520), controlPoint1: NSPoint(x: 380, y: 430), controlPoint2: NSPoint(x: 644, y: 430))
        pocket.line(to: NSPoint(x: 828, y: 300))
        pocket.curve(to: NSPoint(x: 728, y: 200), controlPoint1: NSPoint(x: 828, y: 240), controlPoint2: NSPoint(x: 788, y: 200))
        pocket.line(to: NSPoint(x: 296, y: 200))
        pocket.curve(to: NSPoint(x: 196, y: 300), controlPoint1: NSPoint(x: 236, y: 200), controlPoint2: NSPoint(x: 196, y: 240))
        pocket.close()
        shadow(0.35, 40, 10)
        rgb(0x9B82FA).setFill()
        pocket.fill() // casts the shadow; the gradient goes on top
        NSShadow().set()
        NSGradient(starting: rgb(0xB9A6FF), ending: rgb(0x7F62F5))!.draw(in: pocket, angle: -90)
    }
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let fit = NSAffineTransform()
        fit.scale(by: CGFloat(pixels) / 1024)
        fit.concat()
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
    }
}
