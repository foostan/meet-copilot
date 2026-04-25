#!/usr/bin/env swift
// Renders a 1024x1024 PNG MeetCopilot icon, then uses sips + iconutil
// to expand it into a full .iconset and pack it as AppIcon.icns under
// Resources/.

import AppKit
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resourcesDir = root.appendingPathComponent("Resources")
let iconsetDir = resourcesDir.appendingPathComponent("AppIcon.iconset")
let masterPNG = resourcesDir.appendingPathComponent("AppIcon-1024.png")
let outputICNS = resourcesDir.appendingPathComponent("AppIcon.icns")

try? FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)

// MARK: - Render master 1024x1024 icon

let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()

// Background: rounded square with a vertical gradient.
let bgPath = NSBezierPath(
    roundedRect: NSRect(origin: .zero, size: size),
    xRadius: 220, yRadius: 220
)
let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.15, green: 0.45, blue: 0.85, alpha: 1.0),
    NSColor(srgbRed: 0.10, green: 0.20, blue: 0.55, alpha: 1.0),
])!
gradient.draw(in: bgPath, angle: 270)

// Foreground: a stylized speech bubble + sound waves.
let bubbleRect = NSRect(x: 220, y: 360, width: 580, height: 380)
let bubblePath = NSBezierPath(roundedRect: bubbleRect, xRadius: 80, yRadius: 80)
NSColor.white.setFill()
bubblePath.fill()

// Bubble tail.
let tail = NSBezierPath()
tail.move(to: NSPoint(x: 360, y: 380))
tail.line(to: NSPoint(x: 320, y: 280))
tail.line(to: NSPoint(x: 460, y: 380))
tail.close()
NSColor.white.setFill()
tail.fill()

// Waveform inside the bubble: 5 vertical bars of varying heights.
let barColor = NSColor(srgbRed: 0.10, green: 0.30, blue: 0.65, alpha: 1.0)
barColor.setFill()
let barWidths: CGFloat = 50
let barXs: [CGFloat] = [320, 410, 500, 590, 680]
let barHeights: [CGFloat] = [110, 200, 260, 200, 130]
for (i, x) in barXs.enumerated() {
    let h = barHeights[i]
    let barRect = NSRect(
        x: x,
        y: 550 - h / 2,
        width: barWidths,
        height: h
    )
    let path = NSBezierPath(roundedRect: barRect, xRadius: 22, yRadius: 22)
    path.fill()
}

image.unlockFocus()

// MARK: - Save master PNG

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("error: failed to encode PNG\n".data(using: .utf8)!)
    exit(1)
}
try png.write(to: masterPNG)
print("wrote \(masterPNG.path)")

// MARK: - Build .iconset and .icns

try? FileManager.default.removeItem(at: iconsetDir)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

let sizes: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func run(_ args: [String]) throws {
    let p = Process()
    p.launchPath = "/usr/bin/env"
    p.arguments = args
    try p.run()
    p.waitUntilExit()
    if p.terminationStatus != 0 {
        throw NSError(domain: "icon", code: Int(p.terminationStatus), userInfo: [
            NSLocalizedDescriptionKey: "command failed: \(args.joined(separator: " "))",
        ])
    }
}

for entry in sizes {
    let dest = iconsetDir.appendingPathComponent(entry.name)
    try run([
        "sips", "-z", "\(entry.px)", "\(entry.px)",
        masterPNG.path, "--out", dest.path,
    ])
}

try run(["iconutil", "--convert", "icns", iconsetDir.path, "--output", outputICNS.path])
print("wrote \(outputICNS.path)")

// Clean up the intermediate iconset (the .icns is what we ship).
try? FileManager.default.removeItem(at: iconsetDir)
try? FileManager.default.removeItem(at: masterPNG)
