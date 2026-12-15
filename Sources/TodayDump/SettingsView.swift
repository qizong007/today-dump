import AppKit
import SwiftUI
import TodayDumpCore

struct SettingsView: View {
    @Bindable var store: DumpStore
    let onHotKeyChanged: (HotKeyPreset) -> Void
    let onTriggerModeChanged: () -> Void
    let onLanguageChanged: () -> Void
    let onQuit: () -> Void

    @State private var launchAtLogin: Bool = LaunchAtLogin.isEnabled

    private var t: L10n { store.l10n }

    private var appVersionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.1"
        return "Today Dump v\(version)"
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
            Section(t.sectionStorage) {
                HStack(spacing: 8) {
                    if let vault = store.detectedObsidianVault {
                        ObsidianGemIcon(size: 14)
                            .help(t.detectedVaultHelp(vault.vaultName))
                    } else {
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Text(displayPath)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    Spacer()

                    Button {
                        revealInFinder()
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.borderless)
                    .help(t.revealInFinderHelp)
                }

                HStack(spacing: 8) {
                    Button(t.chooseFolder) {
                        chooseFolder()
                    }
                    Spacer()
                    if isCustomLocation {
                        Button(t.resetDefault) {
                            confirmAndSwitchFolder(to: AppSettings.defaultDocumentsFolderPath())
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Section(t.sectionGeneral) {
                Picker(t.triggerModeLabel, selection: $store.settings.triggerMode) {
                    ForEach(TriggerMode.allCases) { mode in
                        Text(t.triggerModeTitle(mode)).tag(mode)
                    }
                }
                .onChange(of: store.settings.triggerMode) { _, _ in
                    onTriggerModeChanged()
                }

                Picker(t.hotKeyLabel, selection: $store.settings.hotKeyPreset) {
                    ForEach(HotKeyPreset.allCases) { preset in
                        Text(preset.displayTitle).tag(preset)
                    }
                }
                .onChange(of: store.settings.hotKeyPreset) { _, newValue in
                    onHotKeyChanged(newValue)
                }

                Picker(t.languageLabel, selection: $store.settings.language) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(t.languageOptionTitle(option)).tag(option)
                    }
                }
                .onChange(of: store.settings.language) { _, _ in
                    onLanguageChanged()
                }

                Picker(
                    t.timeZoneLabel,
                    selection: Binding(
                        get: { store.settings.timeZoneIdentifier ?? "" },
                        set: { store.settings.timeZoneIdentifier = $0.isEmpty ? nil : $0 }
                    )
                ) {
                    ForEach(TimeZonePreset.allCases) { preset in
                        Text(t.timeZonePresetTitle(preset)).tag(preset.rawValue)
                    }
                }

                Toggle(t.launchAtLoginLabel, isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        if !LaunchAtLogin.setEnabled(enabled) {
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    }

                Toggle(t.playSubtleSoundLabel, isOn: $store.settings.playSubtleSound)
            }

            Section(t.sectionFocusBar) {
                Stepper(
                    value: $store.settings.focusPreviewMaxChars,
                    in: 2...16
                ) {
                    HStack {
                        Text(t.focusMaxCharsLabel)
                        Spacer()
                        Text(t.focusCharCountValue(store.settings.focusPreviewMaxChars))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                Toggle(t.focusEllipsisLabel, isOn: $store.settings.focusPreviewEllipsis)
            }
        }
        .formStyle(.grouped)

        Divider()

        HStack {
            Text(appVersionText)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            Spacer()

            Button(role: .destructive) {
                onQuit()
            } label: {
                Text(t.menuQuit)
            }
            .controlSize(.regular)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        }
        .frame(width: 430, height: 500)
    }

    private var displayPath: String {
        let home = NSHomeDirectory()
        if store.settings.storagePath.hasPrefix(home) {
            return "~" + store.settings.storagePath.dropFirst(home.count)
        }
        return store.settings.storagePath
    }

    private var isCustomLocation: Bool {
        store.settings.storagePath != AppSettings.defaultDocumentsFolderPath()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = t.chooseFolderTitle
        panel.prompt = t.choosePrompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            confirmAndSwitchFolder(to: url.path)
        }
    }

    private func confirmAndSwitchFolder(to newPath: String) {
        let normalizedNew = URL(fileURLWithPath: newPath, isDirectory: true).standardizedFileURL.path
        let normalizedOld = store.activeStorageDirectoryURL.standardizedFileURL.path
        guard normalizedNew != normalizedOld else { return }

        let existingNotes = store.markdownFilesInCurrentFolder()
        guard !existingNotes.isEmpty else {
            store.switchDailyFolder(to: newPath, migrateFiles: false)
            return
        }

        let alert = NSAlert()
        alert.messageText = t.migrateAlertTitle(existingNotes.count)
        alert.informativeText = t.migrateAlertBody
        alert.alertStyle = .informational
        alert.addButton(withTitle: t.migrateConfirmButton)
        alert.addButton(withTitle: t.switchOnlyButton)
        alert.addButton(withTitle: t.cancelButton)

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            store.switchDailyFolder(to: newPath, migrateFiles: true)
        case .alertSecondButtonReturn:
            store.switchDailyFolder(to: newPath, migrateFiles: false)
        default:
            break
        }
    }

    private func revealInFinder() {
        let fileURL = store.activeMarkdownFileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(store.activeStorageDirectoryURL)
        }
    }
}
