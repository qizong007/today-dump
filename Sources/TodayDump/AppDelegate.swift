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
    private var dayChangeObserver: Any?
    private var wakeObserver: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        store = DumpStore()
        panelController = DrawerPanelController(store: store) { [weak self] in
            self?.openSettingsWindow()
        }

        hotKeyManager = GlobalHotKeyManager { [weak self] in
            self?.panelController.toggleFromShortcut()
        }
        hotKeyManager.register(preset: store.settings.hotKeyPreset)

        setupStatusItem()
        installDayRolloverObservers()

        // Briefly reveal on first-ever launch so the user immediately discovers where it lives
        if store.document.big3Slots.allSatisfy({ $0 == nil }) && store.document.inbox.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.panelController.expand(source: .menuBar)
            }
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(
                systemSymbolName: "tray.and.arrow.down.fill",
                accessibilityDescription: "Today Dump"
            )
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            panelController.toggleFromMenuBar()
            return
        }

        if event.type == .rightMouseUp {
            showStatusMenu()
        } else {
            panelController.toggleFromMenuBar()
        }
    }

    private func showStatusMenu() {
        let menu = NSMenu()

        let toggleItem = NSMenuItem(
            title: "展开 / 收起 Today Dump  (\(store.settings.hotKeyPreset.displayTitle))",
            action: #selector(menuToggleDrawer),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let settingsItem = NSMenuItem(
            title: "偏好设置…",
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let openFolderItem = NSMenuItem(
            title: "在 Finder 中打开 Markdown 文件",
            action: #selector(menuRevealMarkdown),
            keyEquivalent: ""
        )
        openFolderItem.target = self
        menu.addItem(openFolderItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 Today Dump",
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
        panelController.toggleFromMenuBar()
    }

    @objc private func menuOpenSettings() {
        openSettingsWindow()
    }

    @objc private func menuRevealMarkdown() {
        let fileURL = store.activeMarkdownFileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(store.activeStorageDirectoryURL)
        }
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private func openSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let settingsView = SettingsView(
            store: store,
            onHotKeyChanged: { [weak self] preset in
                self?.hotKeyManager.register(preset: preset)
            },
            onTriggerModeChanged: { [weak self] in
                self?.panelController.refreshVisibilityAndPosition(animated: false)
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 540),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Today Dump 偏好设置"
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
                self?.panelController.refreshVisibilityAndPosition(animated: false)
            }
        }
    }
}
