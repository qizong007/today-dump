#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

struct HeroCopy {
    let dateHeader: String
    let focusingBadge: String
    let big3FocusText: String
    let big3DoneText: String
    let filterAll: String
    let filterTasks: String
    let filterNotes: String
    let clearDone: String
    let inboxDoneText: String
    let inboxTodoText: String
    let inboxNoteText: String
    let capturePlaceholder: String
    let leftCaptionTitle: String
    let leftCaptionSub: String
    let collapsedFocusSnippet: String
    let rightCaptionTitle: String
    let rightCaptionSub: String
    let mdTitle: String
    let mdBig3One: String
    let mdBig3Two: String
    let mdTaskOne: String
    let mdNoteOne: String
}

let enCopy = HeroCopy(
    dateHeader: "Tue · Dec 15",
    focusingBadge: "Focusing",
    big3FocusText: "Ship Today Dump v0.1.0",
    big3DoneText: "Polish organic spring physics",
    filterAll: "All",
    filterTasks: "Tasks",
    filterNotes: "Notes",
    clearDone: "Clear done",
    inboxDoneText: "Design dark obsidian DMG installer",
    inboxTodoText: "Record 30s product launch clip",
    inboxNoteText: "Great tools stay invisible until you need them.",
    capturePlaceholder: "Add a task… Tab for note",
    leftCaptionTitle: "Collapsed Top Strip",
    leftCaptionSub: "Live focus & breathing dots",
    collapsedFocusSnippet: "Ship Today…",
    rightCaptionTitle: "Single Markdown File",
    rightCaptionSub: "Two-way sync · Obsidian ready",
    mdTitle: "# Today Dump · 2026-12-15",
    mdBig3One: "- [ ] Ship Today Dump v0.1.0",
    mdBig3Two: "- [x] Polish organic spring physics",
    mdTaskOne: "- [ ] Record launch clip `10:15`",
    mdNoteOne: "- `10:22` Calm tools stay invisible."
)

let zhCopy = HeroCopy(
    dateHeader: "12月15日 · 周二",
    focusingBadge: "专注中",
    big3FocusText: "发布 Today Dump v0.1.0",
    big3DoneText: "打磨展开非线性弹簧动效",
    filterAll: "全部",
    filterTasks: "待办",
    filterNotes: "闪念",
    clearDone: "清理已完成",
    inboxDoneText: "设计黑曜石 DMG 安装页",
    inboxTodoText: "录制 30 秒产品演示视频",
    inboxNoteText: "好工具平时隐身，需要时一秒到位。",
    capturePlaceholder: "记一条待办… 按 Tab 切闪念",
    leftCaptionTitle: "收起态顶栏",
    leftCaptionSub: "专注任务与三色信号灯常驻",
    collapsedFocusSnippet: "发布 Today…",
    rightCaptionTitle: "纯 Markdown 唯一源文件",
    rightCaptionSub: "双向同步 · 自动识别 Obsidian",
    mdTitle: "# Today Dump · 2026-12-15",
    mdBig3One: "- [ ] 发布 Today Dump v0.1.0",
    mdBig3Two: "- [x] 打磨展开非线性弹簧动效",
    mdTaskOne: "- [ ] 录制 30 秒产品演示 `10:15`",
    mdNoteOne: "- `10:22` 好工具平时隐身。"
)

func renderHero(copy: HeroCopy, outputPath: String) throws {
    let widthPt: CGFloat = 1200
    let heightPt: CGFloat = 680
    let scale: CGFloat = 2
    let widthPx = Int(widthPt * scale)
    let heightPx = Int(heightPt * scale)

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
        fatalError("Bitmap creation failed")
    }
    rep.size = NSSize(width: widthPt, height: heightPt)

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Context creation failed")
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Helper: draw text using unflipped coordinates (converted from top-left y)
    func drawText(
        _ str: String,
        x: CGFloat,
        topY: CGFloat,
        width: CGFloat,
        height: CGFloat = 26,
        font: NSFont,
        color: NSColor,
        align: NSTextAlignment = .left,
        strikethrough: Bool = false
    ) {
        let para = NSMutableParagraphStyle()
        para.alignment = align
        para.lineBreakMode = .byTruncatingTail
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: para
        ]
        if strikethrough {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attrs[.strikethroughColor] = color
        }
        let rect = CGRect(x: x, y: heightPt - topY - height, width: width, height: height)
        (str as NSString).draw(in: rect, withAttributes: attrs)
    }

    // Top-down vector helper block
    func drawVectors(_ block: (CGContext) -> Void) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: heightPt)
        ctx.scaleBy(x: 1, y: -1)
        block(ctx)
        ctx.restoreGState()
    }

    func conciergeBezelPath(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, earR: CGFloat, botR: CGFloat) -> CGMutablePath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x, y: y))
        p.addQuadCurve(to: CGPoint(x: x + earR, y: y + earR), control: CGPoint(x: x + earR, y: y))
        p.addLine(to: CGPoint(x: x + earR, y: y + h - botR))
        p.addQuadCurve(to: CGPoint(x: x + earR + botR, y: y + h), control: CGPoint(x: x + earR, y: y + h))
        p.addLine(to: CGPoint(x: x + w - earR - botR, y: y + h))
        p.addQuadCurve(to: CGPoint(x: x + w - earR, y: y + h - botR), control: CGPoint(x: x + w - earR, y: y + h))
        p.addLine(to: CGPoint(x: x + w - earR, y: y + earR))
        p.addQuadCurve(to: CGPoint(x: x + w, y: y), control: CGPoint(x: x + w - earR, y: y))
        p.closeSubpath()
        return p
    }

    func drawGlowDot(_ c: CGContext, cx: CGFloat, cy: CGFloat, r: CGFloat, color: CGColor, glowAlpha: CGFloat) {
        if glowAlpha > 0 {
            let g = CGGradient(
                colorsSpace: colorSpace,
                colors: [color.copy(alpha: glowAlpha)!, color.copy(alpha: 0)!] as CFArray,
                locations: [0, 1]
            )!
            c.drawRadialGradient(
                g,
                startCenter: CGPoint(x: cx, y: cy),
                startRadius: 0,
                endCenter: CGPoint(x: cx, y: cy),
                endRadius: r * 3.6,
                options: [.drawsBeforeStartLocation]
            )
        }
        c.setFillColor(color)
        c.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }

    // Official Obsidian logomark (obsidian.md/brand, unmodified) — see Resources/Brand/.
    let obsidianLogo: CGImage? = NSImage(contentsOfFile: "Resources/Brand/obsidian-logo-128.png")?
        .cgImage(forProposedRect: nil, context: nil, hints: nil)

    func drawObsidianGem(_ c: CGContext, x: CGFloat, y: CGFloat, size: CGFloat) {
        guard let logo = obsidianLogo else { fatalError("Missing Resources/Brand/obsidian-logo-128.png") }
        // Called inside the top-down (flipped) vector space: flip locally so the mark stays upright.
        c.saveGState()
        c.interpolationQuality = .high
        c.translateBy(x: x, y: y + size)
        c.scaleBy(x: 1, y: -1)
        c.draw(logo, in: CGRect(x: 0, y: 0, width: size, height: size))
        c.restoreGState()
    }

    let goldCG = CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 1.0)
    let greenCG = CGColor(red: 0.20, green: 0.83, blue: 0.60, alpha: 1.0)
    let goldNS = NSColor(calibratedRed: 0.96, green: 0.76, blue: 0.42, alpha: 1.0)
    let greenNS = NSColor(calibratedRed: 0.20, green: 0.83, blue: 0.60, alpha: 1.0)
    let blueNS = NSColor(calibratedRed: 0.58, green: 0.77, blue: 0.99, alpha: 1.0)

    // 1. Atmospheric dark macOS studio backdrop (rounded display stage)
    drawVectors { c in
        let stageRect = CGRect(x: 0, y: 0, width: widthPt, height: heightPt)
        let stageClip = CGPath(roundedRect: stageRect, cornerWidth: 22, cornerHeight: 22, transform: nil)
        c.addPath(stageClip)
        c.clip()

        let bgGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(red: 0.085, green: 0.100, blue: 0.148, alpha: 1.0),
                CGColor(red: 0.130, green: 0.150, blue: 0.215, alpha: 1.0),
                CGColor(red: 0.075, green: 0.088, blue: 0.128, alpha: 1.0)
            ] as CFArray,
            locations: [0.0, 0.55, 1.0]
        )!
        c.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: widthPt, y: heightPt), options: [])

        // Soft ambient studio light orbs
        let orb1 = CGGradient(
            colorsSpace: colorSpace,
            colors: [CGColor(red: 0.96, green: 0.72, blue: 0.36, alpha: 0.14), CGColor(red: 0.96, green: 0.72, blue: 0.36, alpha: 0)] as CFArray,
            locations: [0, 1]
        )!
        c.drawRadialGradient(orb1, startCenter: CGPoint(x: 260, y: 500), startRadius: 0, endCenter: CGPoint(x: 260, y: 500), endRadius: 340, options: [.drawsBeforeStartLocation])

        let orb2 = CGGradient(
            colorsSpace: colorSpace,
            colors: [CGColor(red: 0.38, green: 0.52, blue: 0.96, alpha: 0.18), CGColor(red: 0.38, green: 0.52, blue: 0.96, alpha: 0)] as CFArray,
            locations: [0, 1]
        )!
        c.drawRadialGradient(orb2, startCenter: CGPoint(x: 980, y: 200), startRadius: 0, endCenter: CGPoint(x: 980, y: 200), endRadius: 380, options: [.drawsBeforeStartLocation])

        // Translucent macOS Menu Bar at top
        c.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 0.42))
        c.fill(CGRect(x: 0, y: 0, width: widthPt, height: 32))
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.07))
        c.fill(CGRect(x: 0, y: 31.5, width: widthPt, height: 0.5))

        // Menu bar status dots on right
        drawGlowDot(c, cx: 1094, cy: 16, r: 2.5, color: greenCG, glowAlpha: 0.4)
        drawGlowDot(c, cx: 1104, cy: 16, r: 2.5, color: goldCG, glowAlpha: 0.45)
        drawGlowDot(c, cx: 1114, cy: 16, r: 2.3, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.4), glowAlpha: 0)
    }

    // Menu bar text
    drawText("Finder    File    Edit    View", x: 28, topY: 7, width: 260, font: .systemFont(ofSize: 12, weight: .medium), color: NSColor(white: 0.88, alpha: 0.72))
    drawText("10:24", x: 1134, topY: 7, width: 52, font: .monospacedDigitSystemFont(ofSize: 12, weight: .medium), color: NSColor(white: 0.90, alpha: 0.78), align: .right)

    // 2. CENTERPIECE: Expanded Obsidian Drawer (width 468 incl. 14pt ears, centered at x=600)
    let drawerW: CGFloat = 440
    let earW: CGFloat = 14
    let shellW = drawerW + earW * 2
    let shellX = (widthPt - shellW) / 2
    let shellH: CGFloat = 524
    let innerX = shellX + earW + 16
    let innerW = drawerW - 32

    drawVectors { c in
        // Soft ambient drop glow under drawer
        let shellShadow = conciergeBezelPath(x: shellX, y: 0, w: shellW, h: shellH, earR: earW, botR: 22)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: 22), blur: 48, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.55))
        c.setFillColor(CGColor(red: 0.02, green: 0.02, blue: 0.026, alpha: 1.0))
        c.addPath(shellShadow)
        c.fillPath()
        c.restoreGState()

        // Hairline rim highlight
        c.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.11))
        c.setLineWidth(0.75)
        c.addPath(shellShadow)
        c.strokePath()

        // Big 3 Row 1: Warm Gold Focused Card
        let row1Rect = CGRect(x: innerX, y: 74, width: innerW, height: 44)
        let row1Path = CGPath(roundedRect: row1Rect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        c.setFillColor(CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.085))
        c.addPath(row1Path)
        c.fillPath()
        c.setStrokeColor(CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.42))
        c.setLineWidth(0.9)
        c.addPath(row1Path)
        c.strokePath()

        // Row 1 open gold circle
        c.setStrokeColor(CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.78))
        c.setLineWidth(1.5)
        c.strokeEllipse(in: CGRect(x: innerX + 34, y: 88, width: 16, height: 16))

        // Row 1 focusing pill
        let focusPill = CGPath(roundedRect: CGRect(x: innerX + innerW - 76, y: 85, width: 66, height: 22), cornerWidth: 11, cornerHeight: 11, transform: nil)
        c.setFillColor(CGColor(red: 0.96, green: 0.76, blue: 0.42, alpha: 0.15))
        c.addPath(focusPill)
        c.fillPath()
        drawGlowDot(c, cx: innerX + innerW - 64, cy: 96, r: 2.8, color: goldCG, glowAlpha: 0.65)

        // Big 3 Row 2: Completed Emerald Card
        let row2Rect = CGRect(x: innerX, y: 124, width: innerW, height: 42)
        let row2Path = CGPath(roundedRect: row2Rect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.045))
        c.addPath(row2Path)
        c.fillPath()
        c.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.055))
        c.setLineWidth(0.5)
        c.addPath(row2Path)
        c.strokePath()

        // Emerald filled circle + checkmark
        c.setFillColor(greenCG)
        c.fillEllipse(in: CGRect(x: innerX + 34, y: 137, width: 16, height: 16))
        c.setStrokeColor(CGColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1.0))
        c.setLineWidth(1.8)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.move(to: CGPoint(x: innerX + 38.2, y: 145.2))
        c.addLine(to: CGPoint(x: innerX + 40.9, y: 148.0))
        c.addLine(to: CGPoint(x: innerX + 46.0, y: 142.2))
        c.strokePath()

        // Divider between Big 3 and Inbox
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.09))
        c.fill(CGRect(x: innerX, y: 184, width: innerW, height: 0.6))

        // Filter active pill ("All" / "全部")
        let filterPill = CGPath(roundedRect: CGRect(x: innerX, y: 198, width: 42, height: 22), cornerWidth: 11, cornerHeight: 11, transform: nil)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.11))
        c.addPath(filterPill)
        c.fillPath()

        // Inbox Row 1: Completed todo
        c.setFillColor(greenCG)
        c.fillEllipse(in: CGRect(x: innerX + 8, y: 242, width: 15, height: 15))
        c.setStrokeColor(CGColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1.0))
        c.setLineWidth(1.7)
        c.setLineCap(.round)
        c.move(to: CGPoint(x: innerX + 12.0, y: 249.6))
        c.addLine(to: CGPoint(x: innerX + 14.5, y: 252.2))
        c.addLine(to: CGPoint(x: innerX + 19.2, y: 246.8))
        c.strokePath()

        // Inbox Row 2: Active hovered/crisp todo
        let inboxHover = CGPath(roundedRect: CGRect(x: innerX, y: 274, width: innerW, height: 36), cornerWidth: 8, cornerHeight: 8, transform: nil)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.055))
        c.addPath(inboxHover)
        c.fillPath()
        c.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.44))
        c.setLineWidth(1.4)
        c.strokeEllipse(in: CGRect(x: innerX + 8, y: 284.5, width: 15, height: 15))

        // Inbox Row 3: Quick Note vertical bar
        let noteBar = CGPath(roundedRect: CGRect(x: innerX + 14, y: 326, width: 2.5, height: 14), cornerWidth: 1.25, cornerHeight: 1.25, transform: nil)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
        c.addPath(noteBar)
        c.fillPath()

        // Capture dock at bottom
        let dockRect = CGRect(x: innerX, y: 438, width: innerW, height: 38)
        let dockPath = CGPath(roundedRect: dockRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.068))
        c.addPath(dockPath)
        c.fillPath()
        c.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
        c.setLineWidth(0.7)
        c.addPath(dockPath)
        c.strokePath()

        // Todo blue pill inside capture dock
        let todoPill = CGPath(roundedRect: CGRect(x: innerX + 10, y: 447, width: 40, height: 20), cornerWidth: 5, cornerHeight: 5, transform: nil)
        c.setFillColor(CGColor(red: 0.20, green: 0.52, blue: 0.98, alpha: 0.24))
        c.addPath(todoPill)
        c.fillPath()

        // Obsidian gem in footer
        drawObsidianGem(c, x: innerX, y: 492, size: 12)
    }

    // Drawer typography
    drawText(copy.dateHeader, x: innerX, topY: 11, width: 180, font: .systemFont(ofSize: 12, weight: .medium), color: NSColor(white: 0.72, alpha: 1))
    drawText("BIG 3", x: innerX, topY: 48, width: 46, font: .systemFont(ofSize: 10.5, weight: .bold), color: goldNS.withAlphaComponent(0.90))
    drawText("1 / 2", x: innerX + 46, topY: 48, width: 40, font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium), color: NSColor(white: 0.36, alpha: 1))

    // Big 3 Row 1 text
    drawText("01", x: innerX + 10, topY: 88, width: 22, font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold), color: goldNS.withAlphaComponent(0.62))
    drawText(copy.big3FocusText, x: innerX + 58, topY: 86, width: innerW - 140, font: .systemFont(ofSize: 13.5, weight: .medium), color: goldNS)
    drawText(copy.focusingBadge, x: innerX + innerW - 56, topY: 88, width: 44, font: .systemFont(ofSize: 10, weight: .medium), color: goldNS)

    // Big 3 Row 2 text
    drawText("02", x: innerX + 10, topY: 137, width: 22, font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold), color: goldNS.withAlphaComponent(0.45))
    drawText(copy.big3DoneText, x: innerX + 58, topY: 135, width: innerW - 76, font: .systemFont(ofSize: 13, weight: .regular), color: NSColor(white: 0.36, alpha: 1), strikethrough: true)

    // Filter labels
    drawText(copy.filterAll, x: innerX, topY: 201, width: 42, font: .systemFont(ofSize: 11, weight: .medium), color: NSColor(white: 0.94, alpha: 1), align: .center)
    drawText(copy.filterTasks, x: innerX + 50, topY: 201, width: 44, font: .systemFont(ofSize: 11, weight: .regular), color: NSColor(white: 0.42, alpha: 1))
    drawText(copy.filterNotes, x: innerX + 98, topY: 201, width: 44, font: .systemFont(ofSize: 11, weight: .regular), color: NSColor(white: 0.42, alpha: 1))
    drawText(copy.clearDone, x: innerX + innerW - 84, topY: 201, width: 84, font: .systemFont(ofSize: 11, weight: .regular), color: NSColor(white: 0.40, alpha: 1), align: .right)

    // Inbox rows text
    drawText(copy.inboxDoneText, x: innerX + 34, topY: 240, width: innerW - 86, font: .systemFont(ofSize: 13, weight: .regular), color: NSColor(white: 0.36, alpha: 1), strikethrough: true)
    drawText("09:42", x: innerX + innerW - 44, topY: 242, width: 40, font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), color: NSColor(white: 0.30, alpha: 1), align: .right)

    drawText(copy.inboxTodoText, x: innerX + 34, topY: 283, width: innerW - 86, font: .systemFont(ofSize: 13, weight: .regular), color: NSColor(white: 0.92, alpha: 1))
    drawText("10:15", x: innerX + innerW - 44, topY: 285, width: 40, font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), color: NSColor(white: 0.34, alpha: 1), align: .right)

    drawText(copy.inboxNoteText, x: innerX + 34, topY: 324, width: innerW - 86, font: .systemFont(ofSize: 13, weight: .regular), color: NSColor(white: 0.86, alpha: 1))
    drawText("10:22", x: innerX + innerW - 44, topY: 326, width: 40, font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), color: NSColor(white: 0.30, alpha: 1), align: .right)

    // Capture dock text
    drawText("Todo", x: innerX + 10, topY: 449, width: 40, font: .systemFont(ofSize: 10, weight: .semibold), color: blueNS, align: .center)
    drawText(copy.capturePlaceholder, x: innerX + 60, topY: 448, width: innerW - 72, font: .systemFont(ofSize: 13, weight: .regular), color: NSColor(white: 0.36, alpha: 1))

    // Footer filename
    drawText("2026-12-15.md", x: innerX + 18, topY: 490, width: 140, font: .systemFont(ofSize: 11, weight: .regular), color: NSColor(white: 0.42, alpha: 1))

    // 3. LEFT FLOATING CALLOUT: Collapsed Top Bezel Focus Strip
    let leftCardX: CGFloat = 46
    let leftCardY: CGFloat = 178
    let leftCardW: CGFloat = 266
    let leftCardH: CGFloat = 138

    drawVectors { c in
        let cardPath = CGPath(roundedRect: CGRect(x: leftCardX, y: leftCardY, width: leftCardW, height: leftCardH), cornerWidth: 16, cornerHeight: 16, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: 14), blur: 28, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34))
        c.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 0.78))
        c.addPath(cardPath)
        c.fillPath()
        c.restoreGState()

        c.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
        c.setLineWidth(0.75)
        c.addPath(cardPath)
        c.strokePath()

        // Mini collapsed top bezel strip sitting cleanly inside top of left card
        let stripW: CGFloat = 216
        let stripH: CGFloat = 34
        let stripX = leftCardX + (leftCardW - stripW) / 2
        let stripY = leftCardY + 18
        let stripPath = conciergeBezelPath(x: stripX, y: stripY, w: stripW, h: stripH, earR: 10, botR: 11)
        c.setFillColor(CGColor(red: 0.015, green: 0.015, blue: 0.02, alpha: 1.0))
        c.addPath(stripPath)
        c.fillPath()
        c.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
        c.setLineWidth(0.6)
        c.addPath(stripPath)
        c.strokePath()

        // Glowing dots on right of mini strip
        drawGlowDot(c, cx: stripX + stripW - 42, cy: stripY + 17, r: 3.1, color: goldCG, glowAlpha: 0.65)
        drawGlowDot(c, cx: stripX + stripW - 30, cy: stripY + 17, r: 3.1, color: greenCG, glowAlpha: 0.65)
    }

    drawText(copy.collapsedFocusSnippet, x: leftCardX + 46, topY: leftCardY + 26, width: 112, font: .systemFont(ofSize: 12, weight: .medium), color: goldNS)
    drawText(copy.leftCaptionTitle, x: leftCardX + 20, topY: leftCardY + 76, width: leftCardW - 40, font: .systemFont(ofSize: 13, weight: .semibold), color: NSColor(white: 0.92, alpha: 1))
    drawText(copy.leftCaptionSub, x: leftCardX + 20, topY: leftCardY + 98, width: leftCardW - 40, font: .systemFont(ofSize: 11.5, weight: .regular), color: NSColor(white: 0.56, alpha: 1))

    // 4. RIGHT FLOATING CALLOUT: Live Markdown File Card
    let rightCardX: CGFloat = 886
    let rightCardY: CGFloat = 178
    let rightCardW: CGFloat = 268
    let rightCardH: CGFloat = 224

    drawVectors { c in
        let cardPath = CGPath(roundedRect: CGRect(x: rightCardX, y: rightCardY, width: rightCardW, height: rightCardH), cornerWidth: 16, cornerHeight: 16, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: 14), blur: 28, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34))
        c.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 0.80))
        c.addPath(cardPath)
        c.fillPath()
        c.restoreGState()

        c.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
        c.setLineWidth(0.75)
        c.addPath(cardPath)
        c.strokePath()

        // Inner markdown code block well
        let codePath = CGPath(roundedRect: CGRect(x: rightCardX + 14, y: rightCardY + 14, width: rightCardW - 28, height: 138), cornerWidth: 10, cornerHeight: 10, transform: nil)
        c.setFillColor(CGColor(red: 0.02, green: 0.024, blue: 0.036, alpha: 0.92))
        c.addPath(codePath)
        c.fillPath()
        c.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.07))
        c.setLineWidth(0.6)
        c.addPath(codePath)
        c.strokePath()

        drawObsidianGem(c, x: rightCardX + rightCardW - 30, y: rightCardY + 168, size: 13)
    }

    let monoSmall = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
    let monoBold = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
    let codeX = rightCardX + 24
    let codeW = rightCardW - 48
    drawText(copy.mdTitle, x: codeX, topY: rightCardY + 24, width: codeW, font: monoBold, color: NSColor(white: 0.88, alpha: 1))
    drawText("## Big 3", x: codeX, topY: rightCardY + 46, width: codeW, font: monoBold, color: goldNS.withAlphaComponent(0.9))
    drawText(copy.mdBig3One, x: codeX, topY: rightCardY + 63, width: codeW, font: monoSmall, color: NSColor(white: 0.78, alpha: 1))
    drawText(copy.mdBig3Two, x: codeX, topY: rightCardY + 79, width: codeW, font: monoSmall, color: greenNS.withAlphaComponent(0.85))
    drawText("## Tasks & Notes", x: codeX, topY: rightCardY + 101, width: codeW, font: monoBold, color: blueNS.withAlphaComponent(0.9))
    drawText(copy.mdTaskOne, x: codeX, topY: rightCardY + 118, width: codeW, font: monoSmall, color: NSColor(white: 0.74, alpha: 1))
    drawText(copy.mdNoteOne, x: codeX, topY: rightCardY + 134, width: codeW, font: monoSmall, color: NSColor(white: 0.62, alpha: 1))

    drawText(copy.rightCaptionTitle, x: rightCardX + 20, topY: rightCardY + 166, width: rightCardW - 56, font: .systemFont(ofSize: 13, weight: .semibold), color: NSColor(white: 0.92, alpha: 1))
    drawText(copy.rightCaptionSub, x: rightCardX + 20, topY: rightCardY + 188, width: rightCardW - 40, font: .systemFont(ofSize: 11.5, weight: .regular), color: NSColor(white: 0.56, alpha: 1))

    NSGraphicsContext.restoreGraphicsState()

    let url = URL(fileURLWithPath: outputPath)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("PNG encoding failed")
    }
    try pngData.write(to: url)
    print("Generated hero: \(outputPath) (\(widthPx)x\(heightPx))")
}

try renderHero(copy: enCopy, outputPath: "docs/hero-en.png")
try renderHero(copy: zhCopy, outputPath: "docs/hero-zh.png")
