#!/usr/bin/env swift
//
// Draws Resources/AppIcon.icns from scratch. The .icns is committed, so this
// only needs re-running when the artwork changes:
//
//     swift scripts/make_icon.swift
//
// Every size is drawn from the vector description rather than downsampled from
// 1024, which keeps the small variants from turning to mush.

import AppKit
import Foundation

// MARK: - Palette

/// Night sky, top to bottom.
let skyTop = NSColor(srgbRed: 0.216, green: 0.259, blue: 0.478, alpha: 1)
let skyBottom = NSColor(srgbRed: 0.075, green: 0.086, blue: 0.184, alpha: 1)
let moonColor = NSColor(srgbRed: 0.976, green: 0.925, blue: 0.792, alpha: 1)
let zColor = NSColor(srgbRed: 0.976, green: 0.925, blue: 0.792, alpha: 0.92)

// MARK: - Drawing

/// - Parameter size: edge length of the square canvas, in points.
func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    defer { image.unlockFocus() }

    guard let context = NSGraphicsContext.current else { return image }
    context.imageInterpolation = .high

    // Everything below is expressed as a fraction of the canvas so the whole
    // composition scales exactly.
    let u = size / 1024

    // macOS icon geometry: the art is a rounded square inset from the canvas,
    // leaving room for the system's drop shadow.
    let inset = 100 * u
    let plateRect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = plateRect.width * 0.2237

    let plate = NSBezierPath(roundedRect: plateRect, xRadius: cornerRadius, yRadius: cornerRadius)

    context.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
    shadow.shadowOffset = NSSize(width: 0, height: -12 * u)
    shadow.shadowBlurRadius = 24 * u
    shadow.set()
    skyBottom.setFill()
    plate.fill()
    context.restoreGraphicsState()

    context.saveGraphicsState()
    plate.addClip()
    NSGradient(starting: skyBottom, ending: skyTop)?.draw(in: plateRect, angle: 90)

    drawMoon(unit: u, in: plateRect)
    drawZs(unit: u, in: plateRect)
    context.restoreGraphicsState()

    // A hairline rim keeps the plate from dissolving into a dark desktop.
    NSColor.white.withAlphaComponent(0.10).setStroke()
    plate.lineWidth = 2 * u
    plate.stroke()

    return image
}

/// A crescent: one disc with a second, offset disc punched out of it.
/// It sits low and left, leaving the upper right clear for the z's.
func drawMoon(unit u: CGFloat, in rect: NSRect) {
    let radius = rect.width * 0.255
    let center = NSPoint(x: rect.minX + rect.width * 0.35, y: rect.minY + rect.height * 0.37)

    let outer = NSRect(x: center.x - radius, y: center.y - radius,
                       width: radius * 2, height: radius * 2)
    // Punched up and to the right, so the crescent opens toward the z's and
    // the two elements read as one diagonal composition. The bite is slightly
    // *larger* than the disc and offset well off-centre — a smaller or more
    // concentric bite leaves a closed ring rather than a crescent.
    let biteRadius = radius * 1.05
    let biteCenter = NSPoint(x: center.x + radius * 0.50, y: center.y + radius * 0.45)
    let bite = NSRect(x: biteCenter.x - biteRadius, y: biteCenter.y - biteRadius,
                      width: biteRadius * 2, height: biteRadius * 2)

    // Subtracting by clipping, not by even-odd filling a two-oval path: the
    // bite is larger than the disc and hangs off its edge, and even-odd would
    // happily fill that overhang, turning the crescent into a lopsided blob.
    guard let context = NSGraphicsContext.current else { return }
    context.saveGraphicsState()
    defer { context.restoreGraphicsState() }

    let everythingButTheBite = NSBezierPath(rect: rect.insetBy(dx: -rect.width, dy: -rect.height))
    everythingButTheBite.appendOval(in: bite)
    everythingButTheBite.windingRule = .evenOdd
    everythingButTheBite.addClip()

    moonColor.setFill()
    NSBezierPath(ovalIn: outer).fill()
}

/// Three z's climbing away from the moon — the universal shorthand for sleep,
/// and the one element that reads instantly at small sizes.
func drawZs(unit u: CGFloat, in rect: NSRect) {
    // (relative x, relative y, point size as a fraction of the plate). Kept
    // clear of the crescent's horns so nothing overlaps at any size.
    let zs: [(CGFloat, CGFloat, CGFloat)] = [
        (0.615, 0.505, 0.135),
        (0.715, 0.645, 0.185),
        (0.825, 0.805, 0.245),
    ]

    for (x, y, scale) in zs {
        let fontSize = rect.width * scale
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: zColor]
        let text = NSAttributedString(string: "z", attributes: attributes)
        let textSize = text.size()
        let origin = NSPoint(
            x: rect.minX + rect.width * x - textSize.width / 2,
            y: rect.minY + rect.height * y - textSize.height / 2
        )
        text.draw(at: origin)
    }
}

// MARK: - Output

func writePNG(_ image: NSImage, pixels: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ) else {
        throw NSError(domain: "make_icon", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "could not allocate a \(pixels)px bitmap"])
    }
    // The rep is drawn at 1x with a pixel-sized canvas, so `size` in points
    // equals pixels and the vector geometry lands on exact pixel boundaries.
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    drawIcon(size: CGFloat(pixels)).draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make_icon", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
    }
    try data.write(to: url)
}

let repoRoot = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : FileManager.default.currentDirectoryPath)
let resources = repoRoot.appendingPathComponent("Resources")
let iconset = resources.appendingPathComponent("AppIcon.iconset")

try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

// The exact filenames iconutil expects.
let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

for variant in variants {
    let url = iconset.appendingPathComponent("\(variant.name).png")
    try writePNG(drawIcon(size: CGFloat(variant.pixels)), pixels: variant.pixels, to: url)
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = [
    "-c", "icns",
    iconset.path,
    "-o", resources.appendingPathComponent("AppIcon.icns").path,
]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    FileHandle.standardError.write(Data("iconutil failed\n".utf8))
    exit(iconutil.terminationStatus)
}

// The .iconset is a build intermediate; only the .icns is committed.
try FileManager.default.removeItem(at: iconset)
print("Wrote Resources/AppIcon.icns")
