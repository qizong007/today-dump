import AppKit
import Observation
import SwiftUI
import TodayDumpCore

enum DrawerOpenSource {
    case hover
    case click
    case shortcut
    case menuBar
}

enum MentionNavDirection {
    case left
    case right
    case up
    case down
}

@MainActor
@Observable
final class DrawerUIState {
    var isExpanded: Bool = false
    var isPinned: Bool = false
    var isHoveringTrigger: Bool = false
    /// Opened from the menu bar icon: shown as a card under the icon instead of the notch drawer.
    var isDetached: Bool = false
    var showArchiveView: Bool = false
    var selectedArchiveDateKey: String? = nil
    var hasActiveDraftText: Bool = false
    var isDraggingItem: Bool = false
    var dragEndTrigger: Int = 0
    var isEditingInline: Bool = false
    var cancelInlineEditTrigger: Int = 0
    var hasPendingDeleteConfirmation: Bool = false
    var cancelDeleteConfirmationTrigger: Int = 0
    var focusCaptureTrigger: Int = 0
    var focusBig3IndexTrigger: (index: Int, token: Int) = (0, 0)
    var toggleCaptureModeTrigger: Int = 0
    var isReminderMentionOpen: Bool = false
    var shouldInterceptReturnForMention: Bool = false
    var reminderMentionMoveTrigger: (direction: MentionNavDirection, token: Int) = (.right, 0)
    var reminderMentionConfirmTrigger: Int = 0
    var reminderMentionDismissTrigger: Int = 0
    var compactWidth: CGFloat = 250
    var compactHeight: CGFloat = 32
    var hasCameraHousing: Bool = true
    var cameraHousingWidth: CGFloat = 180
    var isReminderPopped: Bool = false
    var reminderPopExtraWidth: CGFloat = 28
    var reminderPopExtraHeight: CGFloat = 10
    var scrollToReminderTrigger: (id: UUID?, token: Int) = (nil, 0)
}

@MainActor
final class ObsidianDrawerPanel: NSPanel {
    var pinnedTargetFrame: NSRect?
    var allowsKeyActivation: Bool = false
    var onEscapeKey: (() -> Bool)?
    var onTabKey: (() -> Bool)?
    var onArrowKey: ((MentionNavDirection) -> Bool)?
    var onReturnKey: (() -> Bool)?
    var onCommandShortcut: ((NSEvent) -> Bool)?
    var shouldPreserveFocusOnClick: (() -> Bool)?

    override var canBecomeKey: Bool { allowsKeyActivation }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        pinnedTargetFrame ?? super.constrainFrameRect(frameRect, to: screen)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown,
           shouldPreserveFocusOnClick?() != true,
           let textView = firstResponder as? NSTextView,
           let hitView = contentView?.hitTest(event.locationInWindow) {
            // Clicking anywhere outside the currently active text field resigns focus so inline edits auto-save.
            let activeContainer: NSView = textView.superview?.superview ?? textView
            if !hitView.isDescendant(of: activeContainer) {
                makeFirstResponder(nil)
            }
        }

        if event.type == .keyDown {
            let isComposing = (firstResponder as? NSTextView)?.hasMarkedText() == true

            // Escape key (respecting active IME composition)
            if event.keyCode == 53, !isComposing, onEscapeKey?() == true {
                return
            }

            // Tab key (plain Tab without modifiers) confirms @ mention or switches Todo <-> Note
            let cleanMods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 48, cleanMods.isEmpty, !isComposing, onTabKey?() == true {
                return
            }

            // Arrow keys (Left/Right/Down/Up) navigate open 2x2 @ reminder menu
            if cleanMods.isEmpty, !isComposing {
                let arrowDir: MentionNavDirection? = switch event.keyCode {
                case 123: .left
                case 124: .right
                case 125: .down
                case 126: .up
                default: nil
                }
                if let arrowDir, onArrowKey?(arrowDir) == true {
                    return
                }
            }

            // Return / Enter confirms highlighted @ reminder suggestion when active
            if (event.keyCode == 36 || event.keyCode == 76), cleanMods.isEmpty, !isComposing, onReturnKey?() == true {
                return
            }

            if event.modifierFlags.contains(.command), onCommandShortcut?(event) == true {
                return
            }
        }
        super.sendEvent(event)
    }
}

@MainActor
final class DrawerHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
final class DrawerPanelController: NSObject, NSWindowDelegate {
    let store: DumpStore
    let uiState = DrawerUIState()

    private var panel: ObsidianDrawerPanel!
    private var currentScreen: NSScreen?
    private var currentMetrics: DisplayBezelMetrics?
    private var openSource: DrawerOpenSource = .shortcut

    nonisolated(unsafe) private var globalMouseMoveMonitor: Any?
    nonisolated(unsafe) private var localMouseMoveMonitor: Any?
    nonisolated(unsafe) private var globalClickMonitor: Any?

    private var hoverDwellTask: Task<Void, Never>?
    private var hoverExitTask: Task<Void, Never>?
    private var collapseShrinkTask: Task<Void, Never>?
    private var reminderPopTask: Task<Void, Never>?

    private let onOpenSettings: @MainActor () -> Void
    private let drawerWidth: CGFloat = 440
    private let earWidth: CGFloat = 14
    private let expandedCanvasHeight: CGFloat = 580
    /// Transparent room around the detached card so its drop shadow is not clipped by the panel edge.
    private let detachedShadowMargin: CGFloat = 18
    private var detachedFrame: NSRect?
    private var isDetachedClosing = false

    init(store: DumpStore, onOpenSettings: @escaping @MainActor () -> Void) {
        self.store = store
        self.onOpenSettings = onOpenSettings
        super.init()
        setupPanel()
        installMonitors()
        refreshVisibilityAndPosition(animated: false)
    }

    deinit {
        if let m = globalMouseMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = localMouseMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m) }
    }

    // MARK: - Public Controls

    func toggleFromShortcut() {
        if uiState.isExpanded {
            collapse()
        } else {
            expand(source: .shortcut)
        }
    }

    /// `anchor` is the status item's frame in screen coordinates; when given, the drawer opens right under it.
    func toggleFromMenuBar(anchor: NSRect? = nil) {
        if uiState.isExpanded {
            collapse()
        } else {
            expand(source: .menuBar, anchor: anchor)
        }
    }

    func expand(source: DrawerOpenSource, anchor: NSRect? = nil) {
        hoverDwellTask?.cancel()
        hoverDwellTask = nil
        hoverExitTask?.cancel()
        hoverExitTask = nil
        collapseShrinkTask?.cancel()
        collapseShrinkTask = nil
        reminderPopTask?.cancel()
        reminderPopTask = nil
        uiState.isReminderPopped = false

        store.checkMidnightRollover()
        store.evaluateReminders(emitTrigger: false)
        openSource = source

        if let activeReminder = store.primaryActiveReminder {
            uiState.showArchiveView = false
            uiState.selectedArchiveDateKey = nil
            uiState.scrollToReminderTrigger = (
                activeReminder.isBig3 ? nil : activeReminder.itemID,
                uiState.scrollToReminderTrigger.token + 1
            )
        }

        if source == .menuBar, let anchor {
            expandDetached(below: anchor)
            return
        }

        let screen = TopBezelGeometry.targetScreen() ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            applyScreenMetrics(screen)
        }

        guard let metrics = currentMetrics else { return }
        let expandedFrame = metrics.expandedFrame(
            drawerWidth: drawerWidth,
            canvasHeight: expandedCanvasHeight,
            earWidth: earWidth
        )

        // Stage 1: Expand the transparent canvas window while SwiftUI is still in its exact collapsed silhouette.
        // Zero visual jump: give WindowServer 1 clean frame to commit the new backing store before starting the spring.
        let needsFrameResize = panel.frame != expandedFrame
        if needsFrameResize {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.pinnedTargetFrame = expandedFrame
            panel.setFrame(expandedFrame, display: false)
            CATransaction.commit()
        }

        panel.allowsKeyActivation = true
        panel.orderFrontRegardless()
        if source != .hover {
            panel.makeKeyAndOrderFront(nil)
        }

        let triggerSpring: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            // Organic Apple-style non-linear spring: fluid emergence with velvety deceleration.
            withAnimation(.spring(response: 0.44, dampingFraction: 0.82, blendDuration: 0.12)) {
                self.uiState.isExpanded = true
            }

            // Defer keyboard focus + IME activation until the fluid spring glides to rest on hover
            // so macOS text-input setup never disturbs the opening curve.
            let focusDelay: TimeInterval = (source == .hover) ? 0.38 : 0.08
            DispatchQueue.main.asyncAfter(deadline: .now() + focusDelay) { [weak self] in
                guard let self, self.uiState.isExpanded else { return }
                self.panel.makeKey()
                self.uiState.focusCaptureTrigger += 1
            }

            // Belt-and-suspenders disk refresh strictly after the animation settles.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.48) { [weak self] in
                guard let self, self.uiState.isExpanded else { return }
                self.store.reloadFromDisk(force: false)
            }
        }

        if needsFrameResize {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: triggerSpring)
        } else {
            triggerSpring()
        }
    }

    func collapse() {
        hoverDwellTask?.cancel()
        hoverDwellTask = nil
        hoverExitTask?.cancel()
        hoverExitTask = nil
        collapseShrinkTask?.cancel()
        collapseShrinkTask = nil

        guard uiState.isExpanded else { return }

        if uiState.isDetached {
            collapseDetached()
            return
        }

        // Asymmetric collapse curve: slightly crisper, taut glide back into the top bezel.
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88, blendDuration: 0.10)) {
            uiState.isExpanded = false
            uiState.showArchiveView = false
            uiState.selectedArchiveDateKey = nil
        }

        panel.allowsKeyActivation = false
        panel.resignKey()

        collapseShrinkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            guard let self, !Task.isCancelled, !self.uiState.isExpanded else { return }
            self.settleCollapsedFrame()
        }
    }

    // MARK: - Detached (menu bar icon) posture

    private func detachedCardFrame(below anchor: NSRect, on screen: NSScreen) -> NSRect {
        let width = drawerWidth + earWidth * 2 + detachedShadowMargin * 2
        let gap: CGFloat = 5
        let top = min(anchor.minY, screen.visibleFrame.maxY) - gap
        let height = min(expandedCanvasHeight, top - screen.visibleFrame.minY - 8)
        let minX = screen.frame.minX + 4
        let maxX = screen.frame.maxX - width - 4
        let originX = min(max(anchor.midX - width / 2, minX), maxX)
        return NSRect(x: round(originX), y: round(top - height), width: round(width), height: round(height))
    }

    private func expandDetached(below anchor: NSRect) {
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) })
            ?? currentScreen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        applyScreenMetrics(screen)

        isDetachedClosing = false
        let frame = detachedCardFrame(below: anchor, on: screen)
        detachedFrame = frame

        // Hide first, then swap layout + frame in one go, then fade in: no morph from the notch pill.
        panel.alphaValue = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.pinnedTargetFrame = frame
        panel.setFrame(frame, display: false)
        CATransaction.commit()

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            uiState.isDetached = true
            uiState.isExpanded = true
        }

        panel.allowsKeyActivation = true
        panel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self, self.uiState.isExpanded else { return }
            self.panel.makeKey()
            self.uiState.focusCaptureTrigger += 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.uiState.isExpanded else { return }
            self.store.reloadFromDisk(force: false)
        }
    }

    private func collapseDetached() {
        guard !isDetachedClosing else { return }
        isDetachedClosing = true
        panel.allowsKeyActivation = false
        panel.resignKey()

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.13
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.finishDetachedCollapse()
            }
        })
    }

    private func finishDetachedCollapse() {
        guard isDetachedClosing else { return }
        isDetachedClosing = false
        detachedFrame = nil

        panel.orderOut(nil)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            uiState.isExpanded = false
            uiState.isDetached = false
            uiState.showArchiveView = false
            uiState.selectedArchiveDateKey = nil
        }
        panel.alphaValue = 1

        // Let SwiftUI lay out the collapsed pill before the notch strip (hover mode / active reminder) reappears.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.uiState.isExpanded else { return }
            self.settleCollapsedFrame()
        }
    }

    /// Organic Dynamic Island pop-out pulse when a scheduled reminder reaches its time.
    /// Gently widens and dips the top pill, holds briefly, then glides back flush while keeping the red alert active.
    func triggerReminderPopOut(for reminder: ActiveReminder) {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        if store.settings.playSubtleSound {
            if let sound = NSSound(named: NSSound.Name("Glass")) ?? NSSound(named: NSSound.Name("Tink")) {
                sound.volume = 0.28
                sound.play()
            }
        }

        if uiState.isExpanded {
            uiState.showArchiveView = false
            uiState.selectedArchiveDateKey = nil
            uiState.scrollToReminderTrigger = (
                reminder.isBig3 ? nil : reminder.itemID,
                uiState.scrollToReminderTrigger.token + 1
            )
            return
        }

        reminderPopTask?.cancel()
        reminderPopTask = nil
        collapseShrinkTask?.cancel()
        collapseShrinkTask = nil

        if let screen = currentScreen ?? TopBezelGeometry.targetScreen() ?? NSScreen.main ?? NSScreen.screens.first {
            applyScreenMetrics(screen)
        }
        guard let metrics = currentMetrics else { return }

        let popCanvas = metrics.reminderPopCanvasFrame(
            compactWidth: uiState.compactWidth,
            extraWidth: 48,
            extraHeight: 24
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.pinnedTargetFrame = popCanvas
        panel.setFrame(popCanvas, display: false)
        CATransaction.commit()

        panel.allowsKeyActivation = false
        panel.orderFrontRegardless()

        reminderPopTask = Task { @MainActor [weak self] in
            // 1 frame for WindowServer to commit the expanded transparent canvas before springing
            try? await Task.sleep(for: .milliseconds(16))
            guard let self, !Task.isCancelled, !self.uiState.isExpanded else { return }

            withAnimation(.spring(response: 0.40, dampingFraction: 0.66, blendDuration: 0.10)) {
                self.uiState.isReminderPopped = true
            }

            // Hold the popped Dynamic Island posture briefly so it catches the eye without nagging
            try? await Task.sleep(for: .milliseconds(2400))
            guard !Task.isCancelled, !self.uiState.isExpanded else { return }

            withAnimation(.spring(response: 0.38, dampingFraction: 0.84, blendDuration: 0.10)) {
                self.uiState.isReminderPopped = false
            }

            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled, !self.uiState.isExpanded else { return }
            self.settleCollapsedFrame()
        }
    }

    func refreshVisibilityAndPosition(animated: Bool = false) {
        if let screen = TopBezelGeometry.targetScreen() ?? NSScreen.main ?? NSScreen.screens.first {
            applyScreenMetrics(screen)
        }
        if uiState.isExpanded, uiState.isDetached {
            // Stay put under the menu bar icon; a Big 3 change must not yank the card back to the notch.
            if let detachedFrame, !isDetachedClosing {
                panel.pinnedTargetFrame = detachedFrame
                panel.setFrame(detachedFrame, display: true)
            }
        } else if uiState.isExpanded {
            guard let metrics = currentMetrics else { return }
            let expandedFrame = metrics.expandedFrame(
                drawerWidth: drawerWidth,
                canvasHeight: expandedCanvasHeight,
                earWidth: earWidth
            )
            panel.pinnedTargetFrame = expandedFrame
            panel.setFrame(expandedFrame, display: true, animate: animated)
            panel.orderFrontRegardless()
        } else if uiState.isReminderPopped {
            guard let metrics = currentMetrics else { return }
            let popCanvas = metrics.reminderPopCanvasFrame(
                compactWidth: uiState.compactWidth,
                extraWidth: 48,
                extraHeight: 24
            )
            panel.pinnedTargetFrame = popCanvas
            panel.setFrame(popCanvas, display: true, animate: animated)
            panel.orderFrontRegardless()
        } else {
            settleCollapsedFrame()
        }
    }

    // MARK: - Setup

    private func currentCollapsedSideWidths() -> (leading: CGFloat, trailing: CGFloat) {
        if let active = store.primaryActiveReminder {
            let leadingText = store.collapsedReminderLabel ?? active.text
            let leadingFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
            let leadingW = (leadingText as NSString).size(withAttributes: [.font: leadingFont]).width + 12

            let trailingText = active.reminderTime.formatted
            let trailingFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            let trailingW = (trailingText as NSString).size(withAttributes: [.font: trailingFont]).width + 4
            return (leadingW, trailingW)
        }

        let text = store.collapsedFocusLabel ?? "Today"
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let leadingW = (text as NSString).size(withAttributes: [.font: font]).width
        return (leadingW, 0)
    }

    private func setupPanel() {
        let initialScreen = TopBezelGeometry.targetScreen() ?? NSScreen.main ?? NSScreen.screens.first
        let widths = currentCollapsedSideWidths()
        let initialFrame = initialScreen?.bezelMetrics.compactFrame(
            leadingLabelWidth: widths.leading,
            trailingLabelWidth: widths.trailing
        ) ?? NSRect(x: 500, y: 800, width: 250, height: 32)

        let panel = ObsidianDrawerPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.delegate = self

        panel.onEscapeKey = { [weak self] in
            guard let self, self.uiState.isExpanded else { return false }
            if self.uiState.isReminderMentionOpen {
                self.uiState.reminderMentionDismissTrigger += 1
                return true
            }
            if self.uiState.hasPendingDeleteConfirmation {
                self.uiState.cancelDeleteConfirmationTrigger += 1
                return true
            }
            if self.uiState.isEditingInline {
                self.uiState.cancelInlineEditTrigger += 1
                return true
            }
            if self.uiState.selectedArchiveDateKey != nil {
                withAnimation(.easeOut(duration: 0.18)) {
                    self.uiState.selectedArchiveDateKey = nil
                }
                return true
            }
            if self.uiState.showArchiveView {
                withAnimation(.easeOut(duration: 0.18)) {
                    self.uiState.showArchiveView = false
                }
                return true
            }
            self.collapse()
            return true
        }

        panel.onTabKey = { [weak self] in
            guard let self, self.uiState.isExpanded, !self.uiState.showArchiveView else { return false }
            if self.uiState.isReminderMentionOpen {
                self.uiState.reminderMentionConfirmTrigger += 1
                return true
            }
            guard !self.uiState.isEditingInline else { return false }
            self.uiState.toggleCaptureModeTrigger += 1
            return true
        }

        panel.onArrowKey = { [weak self] direction in
            guard let self, self.uiState.isExpanded, self.uiState.isReminderMentionOpen else { return false }
            self.uiState.reminderMentionMoveTrigger = (direction, self.uiState.reminderMentionMoveTrigger.token + 1)
            return true
        }

        panel.shouldPreserveFocusOnClick = { [weak self] in
            self?.uiState.isReminderMentionOpen == true
        }

        panel.onReturnKey = { [weak self] in
            guard let self,
                  self.uiState.isExpanded,
                  self.uiState.isReminderMentionOpen,
                  self.uiState.shouldInterceptReturnForMention else {
                return false
            }
            self.uiState.reminderMentionConfirmTrigger += 1
            return true
        }

        panel.onCommandShortcut = { [weak self] event in
            guard let self, self.uiState.isExpanded else { return false }
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            switch chars {
            case "q":
                NSApp.terminate(nil)
                return true
            case "w":
                self.collapse()
                return true
            case ",":
                self.onOpenSettings()
                return true
            case "t":
                self.uiState.toggleCaptureModeTrigger += 1
                return true
            case "1":
                self.uiState.focusBig3IndexTrigger = (0, self.uiState.focusBig3IndexTrigger.token + 1)
                return true
            case "2":
                self.uiState.focusBig3IndexTrigger = (1, self.uiState.focusBig3IndexTrigger.token + 1)
                return true
            case "3":
                self.uiState.focusBig3IndexTrigger = (2, self.uiState.focusBig3IndexTrigger.token + 1)
                return true
            default:
                return false
            }
        }

        let rootView = InboxDrawerView(
            store: store,
            uiState: uiState,
            drawerWidth: drawerWidth,
            earWidth: earWidth,
            onRequestExpand: { [weak self] in
                self?.expand(source: .click)
            },
            onRequestCollapse: { [weak self] in
                self?.collapse()
            },
            onOpenSettings: onOpenSettings
        )

        let hostingView = DrawerHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView

        self.panel = panel
    }

    private func applyScreenMetrics(_ screen: NSScreen) {
        currentScreen = screen
        let metrics = screen.bezelMetrics
        currentMetrics = metrics
        let widths = currentCollapsedSideWidths()
        uiState.compactWidth = metrics.compactWidth(
            leadingLabelWidth: widths.leading,
            trailingLabelWidth: widths.trailing
        )
        uiState.compactHeight = metrics.compactHeight
        uiState.hasCameraHousing = metrics.hasCameraHousing
        uiState.cameraHousingWidth = metrics.hasCameraHousing ? metrics.cameraHousingSize.width : 0
    }

    private func settleCollapsedFrame() {
        if store.settings.triggerMode == .menuBarAndShortcut && store.primaryActiveReminder == nil {
            panel.orderOut(nil)
            return
        }

        guard let metrics = currentMetrics else { return }
        let widths = currentCollapsedSideWidths()
        uiState.compactWidth = metrics.compactWidth(
            leadingLabelWidth: widths.leading,
            trailingLabelWidth: widths.trailing
        )
        let frame = metrics.compactFrame(
            leadingLabelWidth: widths.leading,
            trailingLabelWidth: widths.trailing
        )
        panel.pinnedTargetFrame = frame
        panel.setFrame(frame, display: true)
        panel.allowsKeyActivation = false
        panel.orderFrontRegardless()
    }

    // MARK: - Pointer & Hover Monitoring

    private func installMonitors() {
        globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in
                self?.handlePointerMove(NSEvent.mouseLocation)
            }
        }

        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseUp]) { [weak self] event in
            if event.type == .leftMouseUp, let self, self.uiState.isDraggingItem {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    guard let self, self.uiState.isDraggingItem else { return }
                    self.uiState.isDraggingItem = false
                    self.uiState.dragEndTrigger += 1
                }
            } else {
                self?.handlePointerMove(NSEvent.mouseLocation)
            }
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp]) { [weak self] event in
            Task { @MainActor in
                if event.type == .leftMouseUp {
                    if let self, self.uiState.isDraggingItem {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                            guard let self, self.uiState.isDraggingItem else { return }
                            self.uiState.isDraggingItem = false
                            self.uiState.dragEndTrigger += 1
                        }
                    }
                } else {
                    self?.handleGlobalClick(NSEvent.mouseLocation)
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshVisibilityAndPosition(animated: false)
            }
        }
    }

    private func handleGlobalClick(_ location: NSPoint) {
        guard uiState.isExpanded, !uiState.isPinned, !uiState.isDraggingItem else { return }
        let activeDrawerRect = activeDrawerHitRect()
        if !activeDrawerRect.contains(location) {
            collapse()
        }
    }

    private func handlePointerMove(_ pointer: NSPoint) {
        let mode = store.settings.triggerMode
        guard mode != .menuBarAndShortcut || store.primaryActiveReminder != nil else { return }

        if uiState.isExpanded {
            guard openSource == .hover, !uiState.isPinned, !uiState.hasActiveDraftText, !uiState.isDraggingItem, !uiState.isEditingInline else {
                hoverExitTask?.cancel()
                hoverExitTask = nil
                return
            }

            let expandedHit = activeDrawerHitRect().insetBy(dx: -20, dy: -20)
            if expandedHit.contains(pointer) {
                hoverExitTask?.cancel()
                hoverExitTask = nil
            } else if hoverExitTask == nil {
                hoverExitTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(240))
                    guard let self, !Task.isCancelled else { return }
                    self.hoverExitTask = nil
                    if self.uiState.isExpanded, !self.uiState.isPinned, !self.uiState.hasActiveDraftText, !self.uiState.isDraggingItem, !self.uiState.isEditingInline {
                        self.collapse()
                    }
                }
            }
            return
        }

        // Follow pointer across multiple displays while collapsed
        if let screen = TopBezelGeometry.targetScreen(forPointer: pointer) {
            if currentScreen != screen {
                applyScreenMetrics(screen)
                settleCollapsedFrame()
            }
        }

        guard let metrics = currentMetrics else { return }
        let widths = currentCollapsedSideWidths()
        let inTriggerZone = metrics.hoverTriggerRect(
            leadingLabelWidth: widths.leading,
            trailingLabelWidth: widths.trailing
        ).contains(pointer)
        if uiState.isHoveringTrigger != inTriggerZone {
            uiState.isHoveringTrigger = inTriggerZone
            if inTriggerZone {
                // Subtle tactile feedback only on entering the Dynamic Island; silent on exit.
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }

        guard mode == .hoverAndShortcut else { return }

        if inTriggerZone {
            let dwellMs = max(0, min(400, store.settings.hoverDwellMilliseconds))
            if dwellMs == 0 {
                expand(source: .hover)
            } else if hoverDwellTask == nil {
                hoverDwellTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(dwellMs))
                    guard let self, !Task.isCancelled else { return }
                    self.hoverDwellTask = nil
                    let currentWidths = self.currentCollapsedSideWidths()
                    guard let latestMetrics = self.currentMetrics,
                          latestMetrics.hoverTriggerRect(
                            leadingLabelWidth: currentWidths.leading,
                            trailingLabelWidth: currentWidths.trailing
                          ).contains(NSEvent.mouseLocation) else {
                        return
                    }
                    self.expand(source: .hover)
                }
            }
        } else {
            hoverDwellTask?.cancel()
            hoverDwellTask = nil
        }
    }

    private func activeDrawerHitRect() -> NSRect {
        if uiState.isDetached, let detachedFrame {
            return detachedFrame.insetBy(dx: detachedShadowMargin, dy: 0)
        }
        guard let metrics = currentMetrics else { return panel.frame }
        let width = drawerWidth + earWidth * 2
        let height: CGFloat = 540
        return NSRect(
            x: metrics.screenFrame.midX - width / 2,
            y: metrics.screenFrame.maxY - height,
            width: width,
            height: height
        )
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        if uiState.isExpanded && !uiState.isPinned && !uiState.isDraggingItem {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, self.uiState.isExpanded, !self.uiState.isPinned, !self.uiState.isDraggingItem else { return }
                if !self.panel.isKeyWindow {
                    self.collapse()
                }
            }
        }
    }
}
