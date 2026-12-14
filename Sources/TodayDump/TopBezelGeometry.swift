import AppKit
import CoreGraphics

struct DisplayBezelMetrics: Equatable {
    let screenFrame: NSRect
    let cameraHousingSize: NSSize
    let hasCameraHousing: Bool

    var compactWidth: CGFloat {
        if hasCameraHousing {
            return max(cameraHousingSize.width + 76, 250)
        }
        return 192
    }

    var compactHeight: CGFloat {
        if hasCameraHousing {
            return max(cameraHousingSize.height, 32)
        }
        return 28
    }

    var compactFrame: NSRect {
        let width = compactWidth
        let height = compactHeight
        let originX = screenFrame.midX - width / 2
        let originY = screenFrame.maxY - height
        return NSRect(x: round(originX), y: round(originY), width: round(width), height: round(height))
    }

    func expandedFrame(drawerWidth: CGFloat = 440, canvasHeight: CGFloat = 560, earWidth: CGFloat = 14) -> NSRect {
        let totalWidth = drawerWidth + earWidth * 2
        let clampedHeight = min(canvasHeight, screenFrame.height - 40)
        let originX = screenFrame.midX - totalWidth / 2
        let originY = screenFrame.maxY - clampedHeight
        return NSRect(x: round(originX), y: round(originY), width: round(totalWidth), height: round(clampedHeight))
    }

    var hoverTriggerRect: NSRect {
        let triggerWidth = max(compactWidth, 210)
        let triggerHeight = max(compactHeight + 4, 34)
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
