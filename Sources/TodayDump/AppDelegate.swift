import AppKit
import SwiftUI
import TodayDumpCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: DumpStore!
    private var panelController: DrawerPanelController!
    private var hotKeyManager: GlobalHotKeyManager!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var updateController: UpdateController!
    private let settingsWindowState = SettingsWindowState()
    private var dayChangeObserver: Any?
    private var wakeObserver: Any?
    private var reminderTimer: Timer?
    private enum StatusDotState: Equatable {
        case done
        case focused
        case pending
        case empty
    }
    private var lastIconSignature: [StatusDotState]?
    private var themeChangeObserver: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()

        store = DumpStore()
        panelController = DrawerPanelController(store: store) { [weak self] in
            self?.openSettingsWindow()
        }

        hotKeyManager = GlobalHotKeyManager { [weak self] in
            self?.panelController.toggleFromShortcut()
        }
        hotKeyManager.register(preset: store.settings.hotKeyPreset)

        setupStatusItem()
        store.onBig3DidChange = { [weak self] in
            self?.updateStatusItemIcon()
            self?.panelController.refreshVisibilityAndPosition(animated: false)
        }
        store.onReminderTriggered = { [weak self] reminder in
            self?.panelController.triggerReminderPopOut(for: reminder)
        }
        updateStatusItemIcon()
        installDayRolloverObservers()
        startReminderTicker()

        updateController = UpdateController { [weak self] in
            self?.store.l10n ?? L10n(resolved: .en)
        }
        updateController.startAutomaticChecks()

        if store.document.big3Items.isEmpty && store.document.inbox.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.panelController.expand(source: .menuBar)
            }
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Today Dump")
        appMenu.addItem(withTitle: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Today Dump", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: 30)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Today Dump"
        }

        // Observe system light/dark theme switches instead of KVO on the status button itself
        // (KVO on NSStatusBarButton.effectiveAppearance re-triggers on setImage and causes a 100% CPU loop).
        themeChangeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateStatusItemIcon(force: true)
            }
        }
    }

    /// Menu bar icon: a small capsule (a nod to the notch drawer) holding three fixed Big 3 slots,
    /// so it stays recognisable even with one or zero items.
    /// Emerald = done, Warm Gold = in focus, Ring = pending, faint pip = open slot.
    /// Reads live NSAppearance.currentDrawing() inside drawingHandler for zero-CPU wallpaper adaptation.
    private func updateStatusItemIcon(force: Bool = false) {
        guard let button = statusItem.button else { return }

        let items = store.document.big3Items
        let slotCount = max(3, items.count)
        let dotStates: [StatusDotState] = (0..<slotCount).map { idx in
            guard idx < items.count else { return .empty }
            let item = items[idx]
            if item.isDone { return .done }
            if item.isFocused { return .focused }
            return .pending
        }

        if force || dotStates != lastIconSignature {
            lastIconSignature = dotStates

            let width: CGFloat = 28
            let height: CGFloat = 18
            let capsuleRect = NSRect(x: 1.5, y: 3.0, width: width - 3, height: 12)
            let dotDiameter: CGFloat = 4.8
            let spacing: CGFloat = 2.8
            let contentWidth = CGFloat(slotCount) * dotDiameter + CGFloat(slotCount - 1) * spacing
            let startX = capsuleRect.midX - contentWidth / 2
            let allDone = !items.isEmpty && dotStates.prefix(items.count).allSatisfy { $0 == .done }

            let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
                let isDarkBar = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let ink: NSColor = isDarkBar ? .white : .black

                // Capsule frame: soft fill + hairline outline; turns emerald once every Big 3 is done.
                let capsule = NSBezierPath(
                    roundedRect: capsuleRect.insetBy(dx: 0.5, dy: 0.5),
                    xRadius: (capsuleRect.height - 1) / 2,
                    yRadius: (capsuleRect.height - 1) / 2
                )
                let doneGreen = NSColor(calibratedRed: 0.22, green: 0.85, blue: 0.60, alpha: 1.0)
                (allDone ? doneGreen.withAlphaComponent(0.16) : ink.withAlphaComponent(isDarkBar ? 0.10 : 0.07)).setFill()
                capsule.fill()
                (allDone ? doneGreen.withAlphaComponent(0.85) : ink.withAlphaComponent(isDarkBar ? 0.55 : 0.50)).setStroke()
                capsule.lineWidth = 1.0
                capsule.stroke()

                let centerY = capsuleRect.midY
                for i in 0..<slotCount {
                    let x = startX + CGFloat(i) * (dotDiameter + spacing)
                    let dotRect = NSRect(x: x, y: centerY - dotDiameter / 2, width: dotDiameter, height: dotDiameter)

                    switch dotStates[i] {
                    case .done:
                        doneGreen.setFill()
                        NSBezierPath(ovalIn: dotRect).fill()

                    case .focused:
                        NSColor(calibratedRed: 0.97, green: 0.77, blue: 0.42, alpha: 1.0).setFill()
                        NSBezierPath(ovalIn: dotRect).fill()

                    case .pending:
                        ink.withAlphaComponent(isDarkBar ? 0.85 : 0.75).setStroke()
                        let path = NSBezierPath(ovalIn: dotRect.insetBy(dx: 0.6, dy: 0.6))
                        path.lineWidth = 1.2
                        path.stroke()

                    case .empty:
                        // Open slot: a small faint pip, clearly quieter than a real task.
                        ink.withAlphaComponent(isDarkBar ? 0.30 : 0.26).setFill()
                        NSBezierPath(ovalIn: dotRect.insetBy(dx: 1.1, dy: 1.1)).fill()
                    }
                }
                return true
            }
            image.isTemplate = false
            button.image = image
        }

        let doneCount = store.completedBig3Count
        let total = store.activeBig3Count
        if let activeReminder = store.primaryActiveReminder {
            button.toolTip = "Today Dump · @\(activeReminder.reminderTime.formatted) \(activeReminder.text)"
        } else if let focused = items.first(where: { $0.isFocused && !$0.isDone }) {
            button.toolTip = "Today Dump · \(focused.text)"
        } else {
            button.toolTip = total > 0 ? "Today Dump · Big 3 (\(doneCount)/\(total))" : "Today Dump"
        }
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            showStatusMenu()
            return
        }

        if event.type == .rightMouseUp {
            showStatusMenu()
        } else if store.settings.triggerMode == .menuBarAndShortcut {
            panelController.toggleFromMenuBar(anchor: statusItemScreenFrame)
        } else {
            showStatusMenu()
        }
    }

    private func showStatusMenu() {
        let t = store.l10n
        let menu = NSMenu()

        let toggleItem = NSMenuItem(
            title: t.menuToggleTitle(store.settings.hotKeyPreset.displayTitle),
            action: #selector(menuToggleDrawer),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let settingsItem = NSMenuItem(
            title: t.menuSettings,
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let routineItem = NSMenuItem(
            title: t.menuRoutineSettings,
            action: #selector(menuOpenRoutines),
            keyEquivalent: ""
        )
        routineItem.target = self
        menu.addItem(routineItem)

        let openFolderItem = NSMenuItem(
            title: t.menuRevealMarkdown,
            action: #selector(menuRevealMarkdown),
            keyEquivalent: ""
        )
        openFolderItem.target = self
        menu.addItem(openFolderItem)

        menu.addItem(.separator())

        if let release = updateController.availableRelease {
            let updateItem = NSMenuItem(
                title: t.menuUpdateAvailable(release.version),
                action: #selector(menuShowAvailableUpdate),
                keyEquivalent: ""
            )
            updateItem.target = self
            menu.addItem(updateItem)
        } else {
            let checkItem = NSMenuItem(
                title: t.menuCheckForUpdates,
                action: #selector(menuCheckForUpdates),
                keyEquivalent: ""
            )
            checkItem.target = self
            menu.addItem(checkItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: t.menuQuit,
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggleDrawer() {
        panelController.toggleFromMenuBar(anchor: statusItemScreenFrame)
    }

    /// Where the menu bar icon sits on screen, so the drawer can open right under it.
    private var statusItemScreenFrame: NSRect? {
        guard let window = statusItem.button?.window else { return nil }
        return window.frame
    }

    @objc private func menuOpenSettings() {
        openSettingsWindow(tab: .general)
    }

    @objc private func menuOpenRoutines() {
        openSettingsWindow(tab: .routine)
    }

    @objc private func menuRevealMarkdown() {
        let fileURL = store.activeMarkdownFileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(store.activeStorageDirectoryURL)
        }
    }

    @objc private func menuCheckForUpdates() {
        updateController.checkNow()
    }

    @objc private func menuShowAvailableUpdate() {
        guard let release = updateController.availableRelease else { return }
        updateController.presentAvailable(release)
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private func openSettingsWindow(tab: SettingsTab = .general) {
        settingsWindowState.selectedTab = tab

        if let existing = settingsWindow {
            existing.title = store.l10n.settingsWindowTitle
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let settingsView = SettingsView(
            store: store,
            windowState: settingsWindowState,
            updates: updateController,
            onHotKeyChanged: { [weak self] preset in
                self?.hotKeyManager.register(preset: preset)
            },
            onTriggerModeChanged: { [weak self] in
                self?.panelController.refreshVisibilityAndPosition(animated: false)
            },
            onLanguageChanged: { [weak self] in
                guard let self else { return }
                self.settingsWindow?.title = self.store.l10n.settingsWindowTitle
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 540),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = store.l10n.settingsWindowTitle
        window.center()
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: settingsView)
        window.makeKeyAndOrderFront(nil)

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = window
    }

    private func installDayRolloverObservers() {
        dayChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.store.checkMidnightRollover()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.store.checkMidnightRollover()
                self?.store.evaluateReminders(emitTrigger: true)
                self?.panelController.refreshVisibilityAndPosition(animated: false)
            }
        }
    }

    private func startReminderTicker() {
        reminderTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.store.checkMidnightRollover()
                self.store.evaluateReminders(emitTrigger: true)
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        reminderTimer = timer
    }
}
