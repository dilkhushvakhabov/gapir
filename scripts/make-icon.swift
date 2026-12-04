#!/usr/bin/env swift
// SPDX-License-Identifier: GPL-3.0-or-later
// Draws Gapir's app icon (the capsule's seven bars on a rounded square) at every size macOS
// asks for, and writes the asset catalog entry.
//
//   swift scripts/make-icon.swift Gapir/Resources/Assets.xcassets/AppIcon.appiconset

import AppKit

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <AppIcon.appiconset>\n".utf8))
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func drawIcon(pixels: Int) -> Data {
    let size = CGFloat(pixels)
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
        fatalError("cannot create a \(pixels) px bitmap")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    let context = graphics.cgContext
    context.clear(CGRect(x: 0, y: 0, width: size, height: size))

    // The macOS icon grid: an 824 pt rounded square inside a 1024 pt canvas.
    let unit = size / 1024
    let plate = CGRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 186 * unit, cornerHeight: 186 * unit, transform: nil)

    // Soft drop shadow under the plate.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 24 * unit,
                      color: NSColor.black.withAlphaComponent(0.30).cgColor)
    context.addPath(platePath)
    context.setFillColor(NSColor.black.cgColor)
    context.fillPath()
    context.restoreGState()

    // The plate: a deep indigo-to-violet gradient.
    context.saveGState()
    context.addPath(platePath)
    context.clip()
    let colors = [
        NSColor(srgbRed: 0.33, green: 0.30, blue: 0.96, alpha: 1).cgColor,
        NSColor(srgbRed: 0.52, green: 0.28, blue: 0.93, alpha: 1).cgColor,
        NSColor(srgbRed: 0.16, green: 0.14, blue: 0.52, alpha: 1).cgColor,
    ] as CFArray
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.45, 1])!
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: plate.minX, y: plate.maxY),
        end: CGPoint(x: plate.maxX, y: plate.minY),
        options: []
    )
    // A highlight from above, as if the plate were lit.
    let glow = CGGradient(colorsSpace: space, colors: [
        NSColor.white.withAlphaComponent(0.30).cgColor,
        NSColor.white.withAlphaComponent(0).cgColor,
    ] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: plate.midX, y: plate.maxY), startRadius: 0,
        endCenter: CGPoint(x: plate.midX, y: plate.maxY), endRadius: 620 * unit,
        options: []
    )
    context.restoreGState()

    // Seven bars, tallest in the middle: the capsule's waveform.
    let heights: [CGFloat] = [0.26, 0.48, 0.74, 1.0, 0.66, 0.42, 0.22]
    let barWidth = 58 * unit
    let gap = 38 * unit
    let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    let tallest = 440 * unit
    var x = plate.midX - total / 2
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -6 * unit), blur: 18 * unit,
                      color: NSColor.black.withAlphaComponent(0.25).cgColor)
    for height in heights {
        let barHeight = max(barWidth, tallest * height)
        let rect = CGRect(x: x, y: plate.midY - barHeight / 2, width: barWidth, height: barHeight)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
        x += barWidth + gap
    }
    context.setFillColor(NSColor.white.cgColor)
    context.fillPath()
    context.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("cannot encode PNG")
    }
    return png
}

// (points, scale) pairs of a macOS app icon.
let variants: [(points: Int, scale: Int)] = [
    (16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2),
]

var images: [[String: String]] = []
for variant in variants {
    let pixels = variant.points * variant.scale
    let name = "icon_\(variant.points)x\(variant.points)\(variant.scale == 2 ? "@2x" : "").png"
    try drawIcon(pixels: pixels).write(to: output.appendingPathComponent(name))
    images.append([
        "filename": name,
        "idiom": "mac",
        "scale": "\(variant.scale)x",
        "size": "\(variant.points)x\(variant.points)",
    ])
}

let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: output.appendingPathComponent("Contents.json"))
print("Wrote \(variants.count) icons to \(output.path)")
