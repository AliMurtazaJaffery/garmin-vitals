#!/usr/bin/env swift
// make_icon.swift
// Draws a 1024x1024 Garmin Vitals app icon (emerald→sky rounded square, dark heart, pulse line).
// Usage: swift make_icon.swift /path/to/icon_master.png

import AppKit

guard CommandLine.arguments.count >= 2 else {
    fputs("usage: make_icon.swift <output.png>\n", stderr)
    exit(1)
}
let outPath = CommandLine.arguments[1]
let size = 1024
let side = CGFloat(size)

guard let rep = NSBitmapImageRep(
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
) else {
    fputs("could not allocate bitmap\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
guard let graphics = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("could not create graphics context\n", stderr)
    exit(1)
}
NSGraphicsContext.current = graphics
let ctx = graphics.cgContext
ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))

// macOS-style rounded square with generous margin.
let inset: CGFloat = 100
let tile = CGRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
ctx.addPath(tilePath)
ctx.clip()

// Gradient background (emerald -> sky), diagonal.
let colors = [
    CGColor(red: 0.114, green: 0.714, blue: 0.561, alpha: 1),
    CGColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1),
    CGColor(red: 0.220, green: 0.741, blue: 0.973, alpha: 1)
] as CFArray
if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.45, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 140, y: side - 120),
        end: CGPoint(x: side - 100, y: 120),
        options: []
    )
}

// Soft highlight in the top-left.
if let highlight = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.22), CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
    locations: [0, 1]
) {
    ctx.drawRadialGradient(
        highlight,
        startCenter: CGPoint(x: 330, y: 760),
        startRadius: 10,
        endCenter: CGPoint(x: 330, y: 760),
        endRadius: 520,
        options: []
    )
}

// Heart glyph (SF Symbol, tinted deep ink).
let heartConfig = NSImage.SymbolConfiguration(pointSize: 560, weight: .bold)
if let symbol = NSImage(systemSymbolName: "heart.fill", accessibilityDescription: nil)?.withSymbolConfiguration(heartConfig) {
    let tinted = NSImage(size: symbol.size, flipped: false) { rect in
        symbol.draw(in: rect)
        NSColor(red: 0.024, green: 0.071, blue: 0.051, alpha: 0.94).set()
        rect.fill(using: .sourceAtop)
        return true
    }
    let w = tinted.size.width
    let h = tinted.size.height
    let drawRect = NSRect(x: (side - w) / 2, y: (side - h) / 2 - 12, width: w, height: h)
    tinted.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
}

// ECG pulse line across the heart.
let pulse = NSBezierPath()
pulse.move(to: NSPoint(x: 330, y: 506))
pulse.line(to: NSPoint(x: 424, y: 506))
pulse.line(to: NSPoint(x: 468, y: 586))
pulse.line(to: NSPoint(x: 520, y: 420))
pulse.line(to: NSPoint(x: 566, y: 562))
pulse.line(to: NSPoint(x: 598, y: 506))
pulse.line(to: NSPoint(x: 700, y: 506))
pulse.lineWidth = 36
pulse.lineCapStyle = .round
pulse.lineJoinStyle = .round
NSColor(red: 0.93, green: 1.0, blue: 0.965, alpha: 0.97).setStroke()
pulse.stroke()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("could not encode png\n", stderr)
    exit(1)
}
do {
    try png.write(to: URL(fileURLWithPath: outPath))
    print("icon master: \(outPath)")
} catch {
    fputs("write failed: \(error)\n", stderr)
    exit(1)
}
