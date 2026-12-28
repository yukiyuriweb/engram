import AppKit
import Foundation

guard CommandLine.arguments.count > 1 else {
    fputs("usage: make-icon.swift <output.png> [--android|--monochrome]\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let isAndroid = CommandLine.arguments.contains("--android")
let isMonochrome = CommandLine.arguments.contains("--monochrome")

let size = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

if !isAndroid && !isMonochrome {
    // macOS rounded-square crimson (enji) icon background
    let rect = NSRect(x: 64, y: 64, width: 896, height: 896)
    let bg = NSBezierPath(roundedRect: rect, xRadius: 200, yRadius: 200)
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.62, green: 0.16, blue: 0.23, alpha: 1),
        ending: NSColor(calibratedRed: 0.43, green: 0.10, blue: 0.15, alpha: 1)
    )!
    gradient.draw(in: bg, angle: -90)
} else if isAndroid {
    // Transparent foreground scaled into Android adaptive icon safe zone (66% center)
    let transform = NSAffineTransform()
    transform.translateX(by: 512, yBy: 512)
    transform.scale(by: 0.66)
    transform.translateX(by: -512, yBy: -512)
    transform.concat()
} else if isMonochrome {
    // Monochrome glyph scaled into Android themed icon safe zone
    let transform = NSAffineTransform()
    transform.translateX(by: 512, yBy: 512)
    transform.scale(by: 0.66)
    transform.translateX(by: -512, yBy: -512)
    transform.concat()
}

if isMonochrome {
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 248, y: 268, width: 244, height: 488), xRadius: 28, yRadius: 28).fill()
    NSBezierPath(roundedRect: NSRect(x: 532, y: 268, width: 244, height: 488), xRadius: 28, yRadius: 28).fill()
} else {
    // Minimal open-book / bookmark glyph evoking durable saved articles
    let pageColor = NSColor(calibratedWhite: 0.99, alpha: 0.98)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedRed: 0.25, green: 0.04, blue: 0.07, alpha: 0.30)
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowBlurRadius = 24
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    pageColor.setFill()

    let leftPage = NSBezierPath(roundedRect: NSRect(x: 248, y: 268, width: 244, height: 488), xRadius: 28, yRadius: 28)
    leftPage.fill()
    let rightPage = NSBezierPath(roundedRect: NSRect(x: 532, y: 268, width: 244, height: 488), xRadius: 28, yRadius: 28)
    rightPage.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Accent lines on pages
    let lineColor = NSColor(calibratedRed: 0.55, green: 0.16, blue: 0.22, alpha: 0.24)
    lineColor.setFill()
    for y in [650, 585, 520, 455, 390] {
        NSBezierPath(roundedRect: NSRect(x: 288, y: y, width: 164, height: 18), xRadius: 9, yRadius: 9).fill()
        if y != 390 {
            NSBezierPath(roundedRect: NSRect(x: 572, y: y, width: 164, height: 18), xRadius: 9, yRadius: 9).fill()
        }
    }

    // Amber bookmark ribbon
    let ribbon = NSBezierPath()
    ribbon.move(to: NSPoint(x: 620, y: 756))
    ribbon.line(to: NSPoint(x: 700, y: 756))
    ribbon.line(to: NSPoint(x: 700, y: 510))
    ribbon.line(to: NSPoint(x: 660, y: 550))
    ribbon.line(to: NSPoint(x: 620, y: 510))
    ribbon.close()
    NSColor(calibratedRed: 0.95, green: 0.62, blue: 0.22, alpha: 1).setFill()
    ribbon.fill()
}

NSGraphicsContext.restoreGraphicsState()

let png = rep.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: outputPath))
