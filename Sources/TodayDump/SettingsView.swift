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
    let updates: UpdateController
    let onHotKeyChanged: (HotKeyPreset) -> Void
    let onTriggerModeChanged: () -> Void
    let onLanguageChanged: () -> Void
    let onQuit: () -> Void

    @State private var launchAtLogin: Bool = LaunchAtLogin.isEnabled
    @State private var newRoutineText: String = ""
    @State private var editingRoutineID: UUID? = nil
    @State private var editingRoutineText: String = ""
    @State private var editingReminderRoutineID: UUID? = nil
    @State private var routineReminderDraft: Date = Date()
    @State private var hoveredRoutineID: UUID? = nil
    @State private var routineApplyFeedback: String? = nil
    @State private var pendingRoutineReminder: ReminderTime? = nil
    @State private var routineMentionIndex: Int = 0
    @State private var routineMentionNavigated: Bool = false
    @State private var routineMentionDismissedText: String? = nil
    @State private var routineKeyMonitor: Any? = nil
    @FocusState private var isRoutineAddFocused: Bool

    private var t: L10n { store.l10n }
    private let alertRed = Color(red: 0.96, green: 0.32, blue: 0.32)

    private var appVersionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.4"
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

                updateStatusView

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

    // MARK: - Update check (footer)

    @ViewBuilder
    private var updateStatusView: some View {
        switch updates.state {
        case .checking:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text(t.updateChecking)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
        case let .available(release):
            Button {
                updates.presentAvailable(release)
            } label: {
                Text(t.updateAvailableShort(release.version))
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.link)
        case .upToDate:
            Button(t.updateUpToDateShort) { updates.checkNow() }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .help(t.checkForUpdatesButton)
        case .failed:
            Button(t.updateFailedShort) { updates.checkNow() }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
                .help(t.checkForUpdatesButton)
        case .idle:
            Button(t.checkForUpdatesButton) { updates.checkNow() }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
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
            Section {
                ForEach(Array(store.routines.enumerated()), id: \.element.id) { index, item in
                    routineRow(item, index: index, total: store.routines.count)
                }
                routineAddRow
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text(t.sectionRoutineList)
                    Spacer()
                    if let feedback = routineApplyFeedback {
                        Text(feedback)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .transition(.opacity)
                    }
                    Button(t.routineApplyTodayButton) {
                        let count = store.applyRoutinesToToday(markApplied: true)
                        withAnimation(.easeOut(duration: 0.15)) {
                            routineApplyFeedback = t.msgRoutinesApplied(count)
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11.5))
                    .disabled(store.routines.isEmpty)
                }
            } footer: {
                Text(t.routineDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }

            Section {
                HStack(spacing: 8) {
                    Text(routineDisplayPath)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    Spacer(minLength: 12)

                    Button(t.routineOpenFileHelp) {
                        revealRoutineInFinder()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11.5))
                }
                .padding(.vertical, 2)
            } header: {
                Text(t.sectionRoutineFile)
            }
        }
        .formStyle(.grouped)
        .onAppear { installRoutineKeyMonitor() }
        .onDisappear { removeRoutineKeyMonitor() }
        .onChange(of: newRoutineText) { _, newValue in
            if routineMentionDismissedText != nil && routineMentionDismissedText != newValue {
                routineMentionDismissedText = nil
            }
            routineMentionIndex = 0
            routineMentionNavigated = false
        }
    }

    // MARK: - @ time menu for the add field

    private var routineMentionMatch: ReminderMentionMatch? {
        guard isRoutineAddFocused, routineMentionDismissedText != newRoutineText else { return nil }
        return ReminderTime.activeMention(in: newRoutineText)
    }

    private var routineMentionSuggestions: [ReminderSuggestion] {
        guard let match = routineMentionMatch else { return [] }
        return ReminderTime.suggestions(
            forQuery: match.query,
            now: store.currentNow(),
            timeZone: store.activeTimeZone,
            limit: 4
        )
    }

    private func applyRoutineSuggestion(_ suggestion: ReminderSuggestion) {
        if let match = ReminderTime.activeMention(in: newRoutineText) {
            var updated = newRoutineText
            updated.removeSubrange(match.tokenRange)
            newRoutineText = updated.trimmingCharacters(in: .whitespaces)
        }
        withAnimation(.easeOut(duration: 0.14)) {
            pendingRoutineReminder = suggestion.time
        }
        routineMentionIndex = 0
        routineMentionNavigated = false
        isRoutineAddFocused = true
    }

    /// Arrow / Return / Tab / Esc drive the menu while it is open (the text field would otherwise eat them).
    private func installRoutineKeyMonitor() {
        guard routineKeyMonitor == nil else { return }
        routineKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let suggestions = routineMentionSuggestions
            guard !suggestions.isEmpty else { return event }
            if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() {
                return event
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty else { return event }

            let count = suggestions.count
            let cols = min(2, count)
            let current = min(max(0, routineMentionIndex), count - 1)
            switch event.keyCode {
            case 123, 124, 125, 126:
                let step = switch event.keyCode {
                case 123: -1
                case 124: 1
                case 125: cols
                default: -cols
                }
                routineMentionIndex = (current + step + count) % count
                routineMentionNavigated = true
                return nil
            case 36, 76:
                // A fully typed time like "@14:30" submits directly unless the user moved the selection.
                if routineMentionMatch?.isCompleteClockTime == true && !routineMentionNavigated {
                    return event
                }
                applyRoutineSuggestion(suggestions[current])
                return nil
            case 48:
                applyRoutineSuggestion(suggestions[current])
                return nil
            case 53:
                routineMentionDismissedText = newRoutineText
                return nil
            default:
                return event
            }
        }
    }

    private func removeRoutineKeyMonitor() {
        if let monitor = routineKeyMonitor {
            NSEvent.removeMonitor(monitor)
        }
        routineKeyMonitor = nil
    }

    private var routineMentionMenu: some View {
        let suggestions = routineMentionSuggestions
        let selected = min(max(0, routineMentionIndex), max(0, suggestions.count - 1))
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "alarm.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(alertRed)
                Text(t.reminderMentionHeader)
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 12)
                Text(t.reminderMentionNavHint)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(Array(suggestions.enumerated()), id: \.element.id) { idx, suggestion in
                    let isSelected = idx == selected
                    let tag: String? = switch suggestion.kind {
                    case .relative: suggestion.subtitle
                    case .nextHour: t.reminderNextHourTag
                    case .exact: nil
                    }
                    Button {
                        applyRoutineSuggestion(suggestion)
                    } label: {
                        HStack(spacing: 8) {
                            Text(suggestion.time.formatted)
                                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? alertRed : .primary)
                            Spacer(minLength: 0)
                            if let tag {
                                Text(tag)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(isSelected ? alertRed.opacity(0.8) : .secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? alertRed.opacity(0.14) : Color.primary.opacity(0.05))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(isSelected ? alertRed.opacity(0.45) : Color.primary.opacity(0.06), lineWidth: isSelected ? 0.8 : 0.5)
                                )
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.leading, 26) // align with the field text (16pt icon column + 10pt gap)
        .padding(.bottom, 4)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Bottom "add" row: a plain field with an inline prompt; Return saves. No separate label or button.
    private var routineAddRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(width: 16)

                TextField("", text: $newRoutineText, prompt: Text(t.routineAddPlaceholder))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .font(.system(size: 13))
                    .focused($isRoutineAddFocused)
                    .onSubmit {
                        addNewRoutine()
                    }

                if let preview = CaptureParser.detectReminderPreview(newRoutineText, isTodo: true) {
                    routineTimeChip(preview)
                } else if let pending = pendingRoutineReminder {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            pendingRoutineReminder = nil
                        }
                    } label: {
                        HStack(spacing: 4) {
                            routineTimeChip(pending)
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(t.clearReminderButton)
                }
            }

            if !routineMentionSuggestions.isEmpty {
                routineMentionMenu
            }
        }
        .padding(.vertical, 6)
        .animation(.easeOut(duration: 0.14), value: routineMentionSuggestions.isEmpty)
    }

    private func routineTimeChip(_ time: ReminderTime) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "alarm.fill")
                .font(.system(size: 9))
            Text(time.formatted)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(alertRed)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(alertRed.opacity(0.13)))
    }

    private func routineRow(_ item: RoutineItem, index: Int, total: Int) -> some View {
        let isHovered = hoveredRoutineID == item.id
        let isEditingTime = editingReminderRoutineID == item.id

        return HStack(spacing: 10) {
            Circle()
                .strokeBorder(Color.secondary.opacity(0.55), lineWidth: 1.2)
                .frame(width: 13, height: 13)
                .frame(width: 16)

            if editingRoutineID == item.id {
                TextField("", text: $editingRoutineText)
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .font(.system(size: 13))
                    .onSubmit {
                        store.updateRoutine(id: item.id, text: editingRoutineText)
                        editingRoutineID = nil
                    }
            } else {
                Text(item.text)
                    .font(.system(size: 13))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        editingRoutineText = item.text
                        editingRoutineID = item.id
                    }
            }

            // Secondary controls only appear on hover to keep the list quiet.
            if isHovered || isEditingTime {
                HStack(spacing: 10) {
                    if total > 1 {
                        Button {
                            store.moveRoutine(id: item.id, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .disabled(index == 0)

                        Button {
                            store.moveRoutine(id: item.id, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .disabled(index == total - 1)
                    }

                    Button {
                        if isEditingTime { editingReminderRoutineID = nil }
                        store.removeRoutine(id: item.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .help(t.deleteHelp)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .transition(.opacity)
            }

            Button {
                openRoutineReminderEditor(for: item)
            } label: {
                if let time = item.reminderTime {
                    routineTimeChip(time)
                } else {
                    Image(systemName: "alarm")
                        .font(.system(size: 12))
                        .foregroundStyle(isHovered ? .secondary : .tertiary)
                        .frame(width: 24, height: 20)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .help(item.reminderTime != nil ? t.editReminderHelp : t.setReminderHelp)
            .popover(
                isPresented: Binding(
                    get: { editingReminderRoutineID == item.id },
                    set: { if !$0 { editingReminderRoutineID = nil } }
                ),
                arrowEdge: .bottom
            ) {
                routineReminderPopover(for: item)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hoveredRoutineID = hovering ? item.id : (hoveredRoutineID == item.id ? nil : hoveredRoutineID)
            }
        }
    }

    private func routineReminderPopover(for item: RoutineItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            DatePicker("", selection: $routineReminderDraft, displayedComponents: .hourAndMinute)
                .datePickerStyle(.stepperField)
                .labelsHidden()
                .font(.system(size: 15).monospacedDigit())
                .environment(\.timeZone, store.activeTimeZone)

            HStack(spacing: 8) {
                if item.reminderTime != nil {
                    Button(t.clearReminderButton, role: .destructive) {
                        store.setRoutineReminder(id: item.id, time: nil)
                        editingReminderRoutineID = nil
                    }
                }
                Spacer(minLength: 16)
                Button(t.saveReminderButton) {
                    saveRoutineReminder(for: item.id)
                }
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: 200)
    }

    private func addNewRoutine() {
        if store.addRoutine(text: newRoutineText, reminderTime: pendingRoutineReminder) != nil {
            newRoutineText = ""
            pendingRoutineReminder = nil
            routineApplyFeedback = nil
        }
    }

    private func openRoutineReminderEditor(for item: RoutineItem) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = store.activeTimeZone
        let time = item.reminderTime ?? ReminderTime(hour: 9, minute: 0)!
        routineReminderDraft = cal.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: store.currentNow()) ?? Date()
        editingReminderRoutineID = item.id
    }

    private func saveRoutineReminder(for id: UUID) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = store.activeTimeZone
        let comps = cal.dateComponents([.hour, .minute], from: routineReminderDraft)
        if let time = ReminderTime(hour: comps.hour ?? 9, minute: comps.minute ?? 0) {
            store.setRoutineReminder(id: id, time: time)
        }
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
