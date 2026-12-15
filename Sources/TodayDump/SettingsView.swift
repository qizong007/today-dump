import AppKit
import Observation
import SwiftUI
import TodayDumpCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case routine

    var id: String { rawValue }
}

@MainActor
@Observable
final class SettingsWindowState {
    var selectedTab: SettingsTab = .general
}

struct SettingsView: View {
    @Bindable var store: DumpStore
    @Bindable var windowState: SettingsWindowState
    let onHotKeyChanged: (HotKeyPreset) -> Void
    let onTriggerModeChanged: () -> Void
    let onLanguageChanged: () -> Void
    let onQuit: () -> Void

    @State private var launchAtLogin: Bool = LaunchAtLogin.isEnabled
    @State private var newRoutineText: String = ""
    @State private var editingRoutineID: UUID? = nil
    @State private var editingRoutineText: String = ""
    @State private var editingReminderRoutineID: UUID? = nil
    @State private var routineReminderInput: String = ""
    @State private var routineApplyFeedback: String? = nil

    private var t: L10n { store.l10n }
    private let alertRed = Color(red: 0.96, green: 0.32, blue: 0.32)

    private var appVersionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.1"
        return "Today Dump v\(version)"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Clean segmented tab header: General | Daily Routine
            Picker("", selection: $windowState.selectedTab) {
                Text(t.settingsTabGeneral).tag(SettingsTab.general)
                Text(t.settingsTabRoutine).tag(SettingsTab.routine)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
            .padding(.vertical, 10)

            Divider()

            if windowState.selectedTab == .general {
                generalTabView
            } else {
                routineTabView
            }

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
        .frame(width: 460, height: 540)
        .onChange(of: windowState.selectedTab) { _, tab in
            if tab == .routine {
                store.reloadRoutinesFromDisk()
                routineApplyFeedback = nil
            }
        }
        .onAppear {
            if windowState.selectedTab == .routine {
                store.reloadRoutinesFromDisk()
            }
        }
    }

    // MARK: - Tab 1: General

    private var generalTabView: some View {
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
    }

    // MARK: - Tab 2: Daily Routine Templates

    private var routineTabView: some View {
        Form {
            Section(t.sectionRoutineFile) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if let vault = store.detectedObsidianVault {
                            ObsidianGemIcon(size: 14)
                                .help(t.detectedVaultHelp(vault.vaultName))
                        } else {
                            Image(systemName: "doc.text")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }

                        Text(routineDisplayPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)

                        Spacer()

                        Button {
                            revealRoutineInFinder()
                        } label: {
                            Image(systemName: "arrow.up.forward.square")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.borderless)
                        .help(t.routineOpenFileHelp)
                    }

                    Text(t.routineDescription)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(t.sectionRoutineList) {
                HStack(spacing: 8) {
                    TextField(t.routineAddPlaceholder, text: $newRoutineText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            addNewRoutine()
                        }

                    if let preview = CaptureParser.detectReminderPreview(newRoutineText, isTodo: true) {
                        HStack(spacing: 3) {
                            Image(systemName: "alarm.fill")
                                .font(.system(size: 9))
                            Text(preview.formatted)
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(alertRed)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(alertRed.opacity(0.14)))
                    }

                    Button(t.routineAddButton) {
                        addNewRoutine()
                    }
                    .disabled(newRoutineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if store.routines.isEmpty {
                    Text(t.routineEmptyHint)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ForEach(Array(store.routines.enumerated()), id: \.element.id) { index, item in
                        routineRow(item, index: index, total: store.routines.count)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        let count = store.applyRoutinesToToday(markApplied: true)
                        routineApplyFeedback = t.msgRoutinesApplied(count)
                    } label: {
                        Label(t.routineApplyTodayButton, systemImage: "arrow.down.doc")
                    }
                    .disabled(store.routines.isEmpty)

                    if let feedback = routineApplyFeedback {
                        Text(feedback)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
    }

    private func routineRow(_ item: RoutineItem, index: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                if editingRoutineID == item.id {
                    TextField("", text: $editingRoutineText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            store.updateRoutine(id: item.id, text: editingRoutineText)
                            editingRoutineID = nil
                        }
                } else {
                    Text(item.text)
                        .font(.system(size: 12.5))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            editingRoutineText = item.text
                            editingRoutineID = item.id
                        }
                }

                if let time = item.reminderTime {
                    Button {
                        toggleRoutineReminderEditor(for: item)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "alarm.fill")
                                .font(.system(size: 9))
                            Text(time.formatted)
                                .font(.system(size: 10.5, weight: .medium))
                                .monospacedDigit()
                        }
                        .foregroundStyle(alertRed)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(alertRed.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .help(t.editReminderHelp)
                } else {
                    Button {
                        toggleRoutineReminderEditor(for: item)
                    } label: {
                        Image(systemName: "clock")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(t.setReminderHelp)
                }

                if total > 1 {
                    HStack(spacing: 2) {
                        Button {
                            store.moveRoutine(id: item.id, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)

                        Button {
                            store.moveRoutine(id: item.id, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == total - 1)
                    }
                }

                Button {
                    if editingReminderRoutineID == item.id {
                        editingReminderRoutineID = nil
                    }
                    store.removeRoutine(id: item.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(t.deleteHelp)
            }

            if editingReminderRoutineID == item.id {
                HStack(spacing: 6) {
                    TextField(t.reminderInputPlaceholder, text: $routineReminderInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .frame(width: 110)
                        .onSubmit {
                            saveRoutineReminder(for: item.id)
                        }

                    Button(t.saveReminderButton) {
                        saveRoutineReminder(for: item.id)
                    }
                    .controlSize(.small)
                    .disabled(ReminderTime.parseInput(routineReminderInput) == nil)

                    if item.reminderTime != nil {
                        Button(t.clearReminderButton) {
                            store.setRoutineReminder(id: item.id, time: nil)
                            editingReminderRoutineID = nil
                        }
                        .controlSize(.small)
                    }

                    Button(t.cancelButton) {
                        editingReminderRoutineID = nil
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderless)

                    Spacer()
                }
                .padding(.leading, 19)
            }
        }
        .padding(.vertical, 2)
    }

    private func addNewRoutine() {
        if store.addRoutine(text: newRoutineText) != nil {
            newRoutineText = ""
            routineApplyFeedback = nil
        }
    }

    private func toggleRoutineReminderEditor(for item: RoutineItem) {
        if editingReminderRoutineID == item.id {
            editingReminderRoutineID = nil
            return
        }
        editingReminderRoutineID = item.id
        routineReminderInput = item.reminderTime?.formatted ?? "09:00"
    }

    private func saveRoutineReminder(for id: UUID) {
        guard let parsed = ReminderTime.parseInput(routineReminderInput) else { return }
        store.setRoutineReminder(id: id, time: parsed)
        editingReminderRoutineID = nil
    }

    // MARK: - Helpers

    private var displayPath: String {
        abbreviateHome(store.settings.storagePath)
    }

    private var routineDisplayPath: String {
        abbreviateHome(store.routineFileURL.path)
    }

    private func abbreviateHome(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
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

    private func revealRoutineInFinder() {
        let fileURL = store.routineFileURL
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? FileManager.default.createDirectory(at: store.routineFolderURL, withIntermediateDirectories: true)
            let initial = RoutineDocumentCodec.render(store.routines)
            try? initial.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }
}
