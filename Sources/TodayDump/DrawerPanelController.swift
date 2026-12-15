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

@MainActor
@Observable
final class DrawerUIState {
    var isExpanded: Bool = false
    var isPinned: Bool = false
    var isHoveringTrigger: Bool = false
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
    var compactWidth: CGFloat = 250
    var compactHeight: CGFloat = 32
    var hasCameraHousing: Bool = true
    var cameraHousingWidth: CGFloat = 180
}

@MainActor
final class ObsidianDrawerPanel: NSPanel {
    var pinnedTargetFrame: NSRect?
    var allowsKeyActivation: Bool = false
    var onEscapeKey: (() -> Bool)?
    var onTabKey: (() -> Bool)?
    var onCommandShortcut: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { allowsKeyActivation }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        pinnedTargetFrame ?? super.constrainFrameRect(frameRect, to: screen)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown,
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

            // Tab key (plain Tab without modifiers) switches Todo <-> Note cleanly
            let cleanMods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 48, cleanMods.isEmpty, !isComposing, onTabKey?() == true {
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

    private let onOpenSettings: @MainActor () -> Void
    private let drawerWidth: CGFloat = 440
    private let earWidth: CGFloat = 14
    private let expandedCanvasHeight: CGFloat = 580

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

    func toggleFromMenuBar() {
        if uiState.isExpanded {
            collapse()
        } else {
            expand(source: .menuBar)
        }
    }

    func expand(source: DrawerOpenSource) {
        hoverDwellTask?.cancel()
        hoverDwellTask = nil
        hoverExitTask?.cancel()
        hoverExitTask = nil
        collapseShrinkTask?.cancel()
        collapseShrinkTask = nil

        store.checkMidnightRollover()
        openSource = source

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

    func refreshVisibilityAndPosition(animated: Bool = false) {
        if let screen = TopBezelGeometry.targetScreen() ?? NSScreen.main ?? NSScreen.screens.first {
            applyScreenMetrics(screen)
        }
        if uiState.isExpanded {
            guard let metrics = currentMetrics else { return }
            let expandedFrame = metrics.expandedFrame(
                drawerWidth: drawerWidth,
                canvasHeight: expandedCanvasHeight,
                earWidth: earWidth
            )
            panel.pinnedTargetFrame = expandedFrame
            panel.setFrame(expandedFrame, display: true, animate: animated)
            panel.orderFrontRegardless()
        } else {
            settleCollapsedFrame()
        }
    }

    // MARK: - Setup

    private func currentCollapsedLabelWidth() -> CGFloat {
        let text = store.collapsedFocusLabel ?? "Today"
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    private func setupPanel() {
        let initialScreen = TopBezelGeometry.targetScreen() ?? NSScreen.main ?? NSScreen.screens.first
        let labelW = currentCollapsedLabelWidth()
        let initialFrame = initialScreen?.bezelMetrics.compactFrame(leadingLabelWidth: labelW)
            ?? NSRect(x: 500, y: 800, width: 250, height: 32)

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
            self.uiState.toggleCaptureModeTrigger += 1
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
        let labelW = currentCollapsedLabelWidth()
        uiState.compactWidth = metrics.compactWidth(leadingLabelWidth: labelW)
        uiState.compactHeight = metrics.compactHeight
        uiState.hasCameraHousing = metrics.hasCameraHousing
        uiState.cameraHousingWidth = metrics.hasCameraHousing ? metrics.cameraHousingSize.width : 0
    }

    private func settleCollapsedFrame() {
        if store.settings.triggerMode == .menuBarAndShortcut {
            panel.orderOut(nil)
            return
        }

        guard let metrics = currentMetrics else { return }
        let labelW = currentCollapsedLabelWidth()
        uiState.compactWidth = metrics.compactWidth(leadingLabelWidth: labelW)
        let frame = metrics.compactFrame(leadingLabelWidth: labelW)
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
        guard mode != .menuBarAndShortcut else { return }

        if uiState.isExpanded {
            guard openSource == .hover, !uiState.isPinned, !uiState.hasActiveDraftText, !uiState.isDraggingItem else {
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
                    if self.uiState.isExpanded, !self.uiState.isPinned, !self.uiState.hasActiveDraftText, !self.uiState.isDraggingItem {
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
        let labelW = currentCollapsedLabelWidth()
        let inTriggerZone = metrics.hoverTriggerRect(leadingLabelWidth: labelW).contains(pointer)
        if uiState.isHoveringTrigger != inTriggerZone {
            uiState.isHoveringTrigger = inTriggerZone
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
                    let currentW = self.currentCollapsedLabelWidth()
                    guard let latestMetrics = self.currentMetrics,
                          latestMetrics.hoverTriggerRect(leadingLabelWidth: currentW).contains(NSEvent.mouseLocation) else {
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
