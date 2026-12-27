import AppKit
import Foundation

guard CommandLine.arguments.count > 1 else {
    fputs("usage: make-icon.swift <output.png>\n", stderr)
    exit(1)
}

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

let rect = NSRect(x: 64, y: 64, width: 896, height: 896)
let bg = NSBezierPath(roundedRect: rect, xRadius: 200, yRadius: 200)
let gradient = NSGradient(
    starting: NSColor(calibratedRed: 0.14, green: 0.24, blue: 0.36, alpha: 1),
    ending: NSColor(calibratedRed: 0.08, green: 0.13, blue: 0.20, alpha: 1)
)!
gradient.draw(in: bg, angle: -90)

// Minimal open-book / bookmark glyph evoking durable saved articles
let pageColor = NSColor(calibratedWhite: 0.96, alpha: 0.95)
pageColor.setFill()

let leftPage = NSBezierPath(roundedRect: NSRect(x: 248, y: 268, width: 244, height: 488), xRadius: 28, yRadius: 28)
leftPage.fill()
let rightPage = NSBezierPath(roundedRect: NSRect(x: 532, y: 268, width: 244, height: 488), xRadius: 28, yRadius: 28)
rightPage.fill()

// Accent lines on pages
let lineColor = NSColor(calibratedRed: 0.14, green: 0.24, blue: 0.36, alpha: 0.22)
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

NSGraphicsContext.restoreGraphicsState()

let png = rep.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
