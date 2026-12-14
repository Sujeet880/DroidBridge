#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_app_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DB_IconSet_\(UUID().uuidString)", isDirectory: true)
let iconsetURL = tempRoot.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempRoot) }

func rgb(_ hex: UInt32) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
}

let charcoalBg = rgb(0x191B18)
let surfaceFill = rgb(0x282B24)
let borderStroke = rgb(0x393D34)
let sageAccent = rgb(0xC2CB9C)
let softIvory = rgb(0xEEEBDD)

func renderIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        return nil
    }

    let ctx = nsCtx.cgContext
    let s = CGFloat(pixelSize) / 1024.0
    ctx.scaleBy(x: s, y: s)

    // macOS standard squircle canvas (100 pt margin on 1024 canvas)
    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: 184, cornerHeight: 184, transform: nil)

    ctx.addPath(tilePath)
    ctx.setFillColor(charcoalBg)
    ctx.fillPath()

    ctx.addPath(tilePath)
    ctx.setStrokeColor(borderStroke)
    ctx.setLineWidth(14)
    ctx.strokePath()

    // Left endpoint: minimal desktop display pillar
    let leftRect = CGRect(x: 204, y: 368, width: 176, height: 288)
    let leftPath = CGPath(roundedRect: leftRect, cornerWidth: 34, cornerHeight: 34, transform: nil)
    ctx.addPath(leftPath)
    ctx.setFillColor(surfaceFill)
    ctx.fillPath()
    ctx.addPath(leftPath)
    ctx.setStrokeColor(sageAccent)
    ctx.setLineWidth(28)
    ctx.strokePath()

    // Right endpoint: minimal phone pillar
    let rightRect = CGRect(x: 644, y: 344, width: 176, height: 336)
    let rightPath = CGPath(roundedRect: rightRect, cornerWidth: 38, cornerHeight: 38, transform: nil)
    ctx.addPath(rightPath)
    ctx.setFillColor(surfaceFill)
    ctx.fillPath()
    ctx.addPath(rightPath)
    ctx.setStrokeColor(sageAccent)
    ctx.setLineWidth(28)
    ctx.strokePath()

    // Bridge arch connecting the two devices (upper curve)
    let bridgePath = CGMutablePath()
    bridgePath.move(to: CGPoint(x: 340, y: 584))
    bridgePath.addQuadCurve(to: CGPoint(x: 684, y: 584), control: CGPoint(x: 512, y: 740))
    ctx.addPath(bridgePath)
    ctx.setStrokeColor(sageAccent)
    ctx.setLineCap(.round)
    ctx.setLineWidth(38)
    ctx.strokePath()

    // Rightward arrow head at upper bridge right end
    let upperArrow = CGMutablePath()
    upperArrow.move(to: CGPoint(x: 632, y: 634))
    upperArrow.addLine(to: CGPoint(x: 690, y: 580))
    upperArrow.addLine(to: CGPoint(x: 626, y: 544))
    ctx.addPath(upperArrow)
    ctx.setStrokeColor(sageAccent)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(34)
    ctx.strokePath()

    // Return deck span (lower subtle bridge span in soft ivory)
    let returnPath = CGMutablePath()
    returnPath.move(to: CGPoint(x: 684, y: 440))
    returnPath.addQuadCurve(to: CGPoint(x: 340, y: 440), control: CGPoint(x: 512, y: 284))
    ctx.addPath(returnPath)
    ctx.setStrokeColor(softIvory)
    ctx.setLineCap(.round)
    ctx.setLineWidth(36)
    ctx.strokePath()

    // Leftward arrow head at lower bridge left end
    let lowerArrow = CGMutablePath()
    lowerArrow.move(to: CGPoint(x: 392, y: 390))
    lowerArrow.addLine(to: CGPoint(x: 334, y: 444))
    lowerArrow.addLine(to: CGPoint(x: 398, y: 480))
    ctx.addPath(lowerArrow)
    ctx.setStrokeColor(softIvory)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(34)
    ctx.strokePath()

    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, size) in specs {
    guard let png = renderIcon(pixelSize: size) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetURL.appendingPathComponent(filename))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputICNS.path]
try process.run()
process.waitUntilExit()
if process.terminationStatus != 0 {
    exit(process.terminationStatus)
}
print("Generated icon:", outputICNS.path)
