#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let widthPt: CGFloat = 660
let heightPt: CGFloat = 400
let scale: CGFloat = 2
let widthPx = Int(widthPt * scale)
let heightPx = Int(heightPt * scale)

let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Resources/DMGBackground.png"

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: widthPx,
    pixelsHigh: heightPx,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to create bitmap representation\n", stderr)
    exit(1)
}

// Set logical size in points so Finder renders @2x at exact 660x400pt (144 DPI)
rep.size = NSSize(width: widthPt, height: heightPt)

NSGraphicsContext.saveGraphicsState()
guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("Failed to create graphics context\n", stderr)
    exit(1)
}
NSGraphicsContext.current = nsCtx
let ctx = nsCtx.cgContext

// Save unflipped state before flipping for top-down vector geometry
ctx.saveGState()
ctx.translateBy(x: 0, y: heightPt)
ctx.scaleBy(x: 1, y: -1)

let colorSpace = CGColorSpaceCreateDeviceRGB()

// 1. Matte Obsidian vertical gradient canvas
let bgGradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        CGColor(red: 0.040, green: 0.043, blue: 0.055, alpha: 1.0),
        CGColor(red: 0.068, green: 0.074, blue: 0.095, alpha: 1.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(
    bgGradient,
    start: CGPoint(x: widthPt / 2, y: 0),
    end: CGPoint(x: widthPt / 2, y: heightPt),
    options: []
)

// Subtle warm ambient spotlight centered between the two icons
let glowGradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.075),
        CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawRadialGradient(
    glowGradient,
    startCenter: CGPoint(x: widthPt / 2, y: 210),
    startRadius: 0,
    endCenter: CGPoint(x: widthPt / 2, y: 210),
    endRadius: 260,
    options: [.drawsBeforeStartLocation]
)

// 2. Signature top-bezel concave-ear silhouette emblem at top center
let islandW: CGFloat = 154
let islandH: CGFloat = 24
let earR: CGFloat = 10
let botR: CGFloat = 10
let islandX = (widthPt - islandW) / 2

let islandPath = CGMutablePath()
islandPath.move(to: CGPoint(x: islandX, y: 0))
islandPath.addQuadCurve(
    to: CGPoint(x: islandX + earR, y: earR),
    control: CGPoint(x: islandX + earR, y: 0)
)
islandPath.addLine(to: CGPoint(x: islandX + earR, y: islandH - botR))
islandPath.addQuadCurve(
    to: CGPoint(x: islandX + earR + botR, y: islandH),
    control: CGPoint(x: islandX + earR, y: islandH)
)
islandPath.addLine(to: CGPoint(x: islandX + islandW - earR - botR, y: islandH))
islandPath.addQuadCurve(
    to: CGPoint(x: islandX + islandW - earR, y: islandH - botR),
    control: CGPoint(x: islandX + islandW - earR, y: islandH)
)
islandPath.addLine(to: CGPoint(x: islandX + islandW - earR, y: earR))
islandPath.addQuadCurve(
    to: CGPoint(x: islandX + islandW, y: 0),
    control: CGPoint(x: islandX + islandW - earR, y: 0)
)
islandPath.closeSubpath()

ctx.setFillColor(CGColor(red: 0.015, green: 0.016, blue: 0.020, alpha: 1.0))
ctx.addPath(islandPath)
ctx.fillPath()

ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
ctx.setLineWidth(0.75)
ctx.addPath(islandPath)
ctx.strokePath()

// Three signature status dots inside the top bezel emblem
func drawGlowingDot(center: CGPoint, radius: CGFloat, color: CGColor, glowAlpha: CGFloat) {
    if glowAlpha > 0 {
        let g = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                color.copy(alpha: glowAlpha)!,
                color.copy(alpha: 0.0)!
            ] as CFArray,
            locations: [0.0, 1.0]
        )!
        ctx.drawRadialGradient(
            g,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius * 3.2,
            options: []
        )
    }
    ctx.setFillColor(color)
    ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
}

let dotY: CGFloat = 11.5
let dotCenterX = widthPt / 2
drawGlowingDot(
    center: CGPoint(x: dotCenterX - 14, y: dotY),
    radius: 3.1,
    color: CGColor(red: 0.20, green: 0.85, blue: 0.60, alpha: 1.0),
    glowAlpha: 0.45
)
drawGlowingDot(
    center: CGPoint(x: dotCenterX, y: dotY),
    radius: 3.1,
    color: CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 1.0),
    glowAlpha: 0.48
)
drawGlowingDot(
    center: CGPoint(x: dotCenterX + 14, y: dotY),
    radius: 2.9,
    color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.26),
    glowAlpha: 0.0
)

// 3. Recessed glass icon cards (matching Finder icon coordinates: x=185 and x=475, y=198)
let stageY: CGFloat = 198
let leftX: CGFloat = 185
let rightX: CGFloat = 475
let wellWidth: CGFloat = 152
let wellHeight: CGFloat = 166
let wellTopY: CGFloat = 128
let wellRadius: CGFloat = 28

func drawWell(centerX: CGFloat, fill: CGColor, stroke: CGColor, dashed: Bool) {
    let rect = CGRect(
        x: centerX - wellWidth / 2,
        y: wellTopY,
        width: wellWidth,
        height: wellHeight
    )
    let path = CGPath(roundedRect: rect, cornerWidth: wellRadius, cornerHeight: wellRadius, transform: nil)
    ctx.setFillColor(fill)
    ctx.addPath(path)
    ctx.fillPath()

    ctx.saveGState()
    ctx.setStrokeColor(stroke)
    ctx.setLineWidth(1.0)
    if dashed {
        ctx.setLineDash(phase: 0, lengths: [5, 5])
    }
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()

    // Dual-mode neutral titanium label pill behind Finder's filename label (y ≈ 263..285):
    // #848996 yields >4.3:1 contrast for BOTH black text (Light Mode) and white text (Dark Mode).
    let pillW: CGFloat = 126
    let pillH: CGFloat = 22
    let pillRect = CGRect(x: centerX - pillW / 2, y: 256, width: pillW, height: pillH)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 11, cornerHeight: 11, transform: nil)
    ctx.setFillColor(CGColor(red: 0.52, green: 0.54, blue: 0.59, alpha: 0.92))
    ctx.addPath(pillPath)
    ctx.fillPath()
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(0.6)
    ctx.addPath(pillPath)
    ctx.strokePath()
}

drawWell(
    centerX: leftX,
    fill: CGColor(red: 1, green: 1, blue: 1, alpha: 0.032),
    stroke: CGColor(red: 1, green: 1, blue: 1, alpha: 0.09),
    dashed: false
)

drawWell(
    centerX: rightX,
    fill: CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.036),
    stroke: CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.25),
    dashed: true
)

// 4. Minimal warm-gold arrow guiding left -> right
let arrowStartX: CGFloat = 290
let arrowEndX: CGFloat = 370
ctx.saveGState()
let shaftRect = CGRect(x: arrowStartX, y: stageY - 1.1, width: arrowEndX - arrowStartX - 6, height: 2.2)
let shaftPath = CGPath(roundedRect: shaftRect, cornerWidth: 1.1, cornerHeight: 1.1, transform: nil)
ctx.addPath(shaftPath)
ctx.clip()
let arrowGrad = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.14),
        CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.90)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(
    arrowGrad,
    start: CGPoint(x: arrowStartX, y: stageY),
    end: CGPoint(x: arrowEndX, y: stageY),
    options: []
)
ctx.restoreGState()

// Crisp chevron head
ctx.saveGState()
ctx.setStrokeColor(CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.92))
ctx.setLineWidth(2.2)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.move(to: CGPoint(x: arrowEndX - 11, y: stageY - 7.5))
ctx.addLine(to: CGPoint(x: arrowEndX - 2, y: stageY))
ctx.addLine(to: CGPoint(x: arrowEndX - 11, y: stageY + 7.5))
ctx.strokePath()
ctx.restoreGState()

// 5. Crisp typography (drawn in standard unflipped NSGraphicsContext coordinates)
ctx.restoreGState()
func drawCenteredText(
    _ string: String,
    topY: CGFloat,
    font: NSFont,
    color: NSColor,
    kern: CGFloat = 0
) {
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: para,
        .kern: kern
    ]
    let boxHeight: CGFloat = 32
    let rect = CGRect(x: 40, y: heightPt - topY - boxHeight, width: widthPt - 80, height: boxHeight)
    (string as NSString).draw(in: rect, withAttributes: attrs)
}

drawCenteredText(
    "Today Dump",
    topY: 48,
    font: NSFont.systemFont(ofSize: 21, weight: .semibold),
    color: NSColor(white: 0.95, alpha: 1.0),
    kern: -0.3
)

drawCenteredText(
    "Drag to Applications   ·   拖入应用程序即可安装",
    topY: 80,
    font: NSFont.systemFont(ofSize: 12, weight: .regular),
    color: NSColor(white: 0.58, alpha: 1.0),
    kern: 0.1
)

drawCenteredText(
    "macOS 14+  ·  Apple Silicon",
    topY: 360,
    font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
    color: NSColor(white: 0.34, alpha: 1.0),
    kern: 0.4
)

NSGraphicsContext.restoreGraphicsState()

let outputURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: outputURL)
print("Generated DMG background: \(outputPath) (\(widthPx)x\(heightPx) @2x)")
