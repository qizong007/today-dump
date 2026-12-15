import AppKit
import CoreGraphics

struct DisplayBezelMetrics: Equatable {
    let screenFrame: NSRect
    let visibleFrame: NSRect
    let cameraHousingSize: NSSize
    let hasCameraHousing: Bool

    /// Exact macOS menu bar height on this screen so the collapsed silhouette sits flush.
    var menuBarHeight: CGFloat {
        let measured = screenFrame.maxY - visibleFrame.maxY
        if measured >= 22 && measured <= 48 {
            return measured
        }
        return hasCameraHousing ? 34 : 26
    }

    func compactWidth(leadingLabelWidth: CGFloat = 0, trailingLabelWidth: CGFloat = 0) -> CGFloat {
        if hasCameraHousing {
            // Symmetric ears flanking physical camera housing; widen gently for focused task or reminder label/time
            let maxSide = max(leadingLabelWidth, trailingLabelWidth)
            let neededEar = max(52, ceil(maxSide) + 34)
            let clampedEar = min(neededEar, 156)
            return max(cameraHousingSize.width + clampedEar * 2, 284)
        }
        let trailingSpace = max(48, ceil(trailingLabelWidth) + 22)
        let needed = ceil(leadingLabelWidth) + trailingSpace + 48
        return min(max(172, needed), 348)
    }

    var compactHeight: CGFloat {
        if hasCameraHousing {
            return max(cameraHousingSize.height, menuBarHeight)
        }
        return menuBarHeight
    }

    func compactFrame(leadingLabelWidth: CGFloat = 0, trailingLabelWidth: CGFloat = 0) -> NSRect {
        let width = compactWidth(leadingLabelWidth: leadingLabelWidth, trailingLabelWidth: trailingLabelWidth)
        let height = compactHeight
        let originX = screenFrame.midX - width / 2
        let originY = screenFrame.maxY - height
        return NSRect(x: round(originX), y: round(originY), width: round(width), height: round(height))
    }

    func reminderPopCanvasFrame(compactWidth: CGFloat, extraWidth: CGFloat = 48, extraHeight: CGFloat = 24) -> NSRect {
        let width = min(compactWidth + extraWidth, screenFrame.width - 40)
        let height = compactHeight + extraHeight
        let originX = screenFrame.midX - width / 2
        let originY = screenFrame.maxY - height
        return NSRect(x: round(originX), y: round(originY), width: round(width), height: round(height))
    }

    func expandedFrame(drawerWidth: CGFloat = 440, canvasHeight: CGFloat = 580, earWidth: CGFloat = 14) -> NSRect {
        let totalWidth = drawerWidth + earWidth * 2
        let clampedHeight = min(canvasHeight, screenFrame.height - 40)
        let originX = screenFrame.midX - totalWidth / 2
        let originY = screenFrame.maxY - clampedHeight
        return NSRect(x: round(originX), y: round(originY), width: round(totalWidth), height: round(clampedHeight))
    }

    func hoverTriggerRect(leadingLabelWidth: CGFloat = 0, trailingLabelWidth: CGFloat = 0) -> NSRect {
        let triggerWidth = max(compactWidth(leadingLabelWidth: leadingLabelWidth, trailingLabelWidth: trailingLabelWidth), 180)
        let triggerHeight = max(compactHeight + 4, 30)
        let originX = screenFrame.midX - triggerWidth / 2
        let originY = screenFrame.maxY - triggerHeight
        return NSRect(x: originX, y: originY, width: triggerWidth, height: triggerHeight)
    }
}

extension NSScreen {
    var measuredCameraHousingSize: NSSize {
        guard safeAreaInsets.top > 0,
              let leftArea = auxiliaryTopLeftArea,
              let rightArea = auxiliaryTopRightArea else {
            return .zero
        }
        let width = frame.width - leftArea.width - rightArea.width
        guard width > 0, width < frame.width else { return .zero }
        return NSSize(width: width, height: safeAreaInsets.top)
    }

    var bezelMetrics: DisplayBezelMetrics {
        let measured = measuredCameraHousingSize
        return DisplayBezelMetrics(
            screenFrame: frame,
            visibleFrame: visibleFrame,
            cameraHousingSize: measured,
            hasCameraHousing: measured.width > 0 && measured.height > 0
        )
    }
}

@MainActor
enum TopBezelGeometry {
    static func targetScreen(forPointer pointer: NSPoint = NSEvent.mouseLocation) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        if let matched = screens.first(where: { $0.frame.contains(pointer) }) {
            return matched
        }
        if let edgeMatched = screens.first(where: {
            pointer.x >= $0.frame.minX && pointer.x <= $0.frame.maxX &&
            pointer.y >= $0.frame.minY && pointer.y <= $0.frame.maxY
        }) {
            return edgeMatched
        }
        return NSScreen.main ?? screens.first
    }
}
