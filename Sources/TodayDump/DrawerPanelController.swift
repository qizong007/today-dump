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
    var hasActiveDraftText: Bool = false
    var focusCaptureTrigger: Int = 0
    var focusBig3SlotTrigger: (slot: Int, token: Int) = (0, 0)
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
    var onCommandShortcut: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { allowsKeyActivation }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Keep the top-bezel drawer flush against the physical top display edge (above the menu bar).
        pinnedTargetFrame ?? super.constrainFrameRect(frameRect, to: screen)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            // Escape key (respecting active IME composition such as Chinese Pinyin)
            if event.keyCode == 53 {
                let isComposing = (firstResponder as? NSTextView)?.hasMarkedText() == true
                if !isComposing, onEscapeKey?() == true {
                    return
                }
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
    private let expandedCanvasHeight: CGFloat = 560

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
        hoverExitTask?.cancel()
        collapseShrinkTask?.cancel()

        store.checkMidnightRollover()
        store.reloadFromDisk(force: false)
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

        panel.pinnedTargetFrame = expandedFrame
        panel.setFrame(expandedFrame, display: true)
        panel.allowsKeyActivation = true
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)

        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            uiState.isExpanded = true
        }

        // Focus capture input right after expansion settles
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, self.uiState.isExpanded else { return }
            self.panel.makeKey()
            self.uiState.focusCaptureTrigger += 1
        }
    }

    func collapse() {
        hoverDwellTask?.cancel()
        hoverExitTask?.cancel()
        collapseShrinkTask?.cancel()

        guard uiState.isExpanded else { return }

        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            uiState.isExpanded = false
            uiState.showArchiveView = false
        }

        panel.allowsKeyActivation = false
        panel.resignKey()

        collapseShrinkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(270))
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

    private func setupPanel() {
        let initialScreen = TopBezelGeometry.targetScreen() ?? NSScreen.main ?? NSScreen.screens.first
        let initialFrame = initialScreen?.bezelMetrics.compactFrame ?? NSRect(x: 500, y: 800, width: 250, height: 32)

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
            if self.uiState.showArchiveView {
                withAnimation(.easeOut(duration: 0.18)) {
                    self.uiState.showArchiveView = false
                }
                return true
            }
            self.collapse()
            return true
        }

        panel.onCommandShortcut = { [weak self] event in
            guard let self, self.uiState.isExpanded else { return false }
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            switch chars {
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
                self.uiState.focusBig3SlotTrigger = (0, self.uiState.focusBig3SlotTrigger.token + 1)
                return true
            case "2":
                self.uiState.focusBig3SlotTrigger = (1, self.uiState.focusBig3SlotTrigger.token + 1)
                return true
            case "3":
                self.uiState.focusBig3SlotTrigger = (2, self.uiState.focusBig3SlotTrigger.token + 1)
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
        uiState.compactWidth = metrics.compactWidth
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
        let frame = metrics.compactFrame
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

        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            self?.handlePointerMove(NSEvent.mouseLocation)
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.handleGlobalClick(NSEvent.mouseLocation)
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
        guard uiState.isExpanded, !uiState.isPinned else { return }
        let activeDrawerRect = activeDrawerHitRect()
        if !activeDrawerRect.contains(location) {
            collapse()
        }
    }

    private func handlePointerMove(_ pointer: NSPoint) {
        let mode = store.settings.triggerMode
        guard mode != .menuBarAndShortcut else { return }

        if uiState.isExpanded {
            // Auto-collapse on pointer exit only when opened via hover, not pinned, and user isn't mid-draft
            guard openSource == .hover, !uiState.isPinned, !uiState.hasActiveDraftText else {
                hoverExitTask?.cancel()
                hoverExitTask = nil
                return
            }

            let expandedHit = activeDrawerHitRect().insetBy(dx: -18, dy: -18)
            if expandedHit.contains(pointer) {
                hoverExitTask?.cancel()
                hoverExitTask = nil
            } else if hoverExitTask == nil {
                hoverExitTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(260))
                    guard let self, !Task.isCancelled else { return }
                    self.hoverExitTask = nil
                    if self.uiState.isExpanded, !self.uiState.isPinned, !self.uiState.hasActiveDraftText {
                        self.collapse()
                    }
                }
            }
            return
        }

        // Follow pointer across multiple monitors while collapsed
        if let screen = TopBezelGeometry.targetScreen(forPointer: pointer) {
            if currentScreen != screen {
                applyScreenMetrics(screen)
                settleCollapsedFrame()
            }
        }

        guard let metrics = currentMetrics else { return }
        let inTriggerZone = metrics.hoverTriggerRect.contains(pointer)
        if uiState.isHoveringTrigger != inTriggerZone {
            uiState.isHoveringTrigger = inTriggerZone
        }

        guard mode == .hoverAndShortcut else { return }

        if inTriggerZone {
            if hoverDwellTask == nil {
                let dwellMs = max(80, min(600, store.settings.hoverDwellMilliseconds))
                hoverDwellTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(dwellMs))
                    guard let self, !Task.isCancelled else { return }
                    self.hoverDwellTask = nil
                    guard let latestMetrics = self.currentMetrics,
                          latestMetrics.hoverTriggerRect.contains(NSEvent.mouseLocation) else {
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
        // Generous hit rect matching the visible drawer box inside the panel
        let width = drawerWidth + earWidth * 2
        let height: CGFloat = 520
        return NSRect(
            x: metrics.screenFrame.midX - width / 2,
            y: metrics.screenFrame.maxY - height,
            width: width,
            height: height
        )
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        if uiState.isExpanded && !uiState.isPinned {
            // Delay slightly so clicks on internal popovers/buttons don't race
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, self.uiState.isExpanded, !self.uiState.isPinned else { return }
                if !self.panel.isKeyWindow {
                    self.collapse()
                }
            }
        }
    }
}
