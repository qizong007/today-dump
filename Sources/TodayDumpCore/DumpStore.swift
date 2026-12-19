import Foundation
import Observation

public enum Big3PinResult: Equatable, Sendable {
    case pinned(index: Int)
    case full
    case notFound
}

public struct FolderMigrationReport: Equatable, Sendable {
    public let movedCount: Int
    public let skippedCount: Int

    public init(movedCount: Int, skippedCount: Int) {
        self.movedCount = movedCount
        self.skippedCount = skippedCount
    }
}

@MainActor
@Observable
public final class DumpStore {
    public private(set) var document: DumpDocument
    public var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            persistSettings()
            if settings.storagePath != oldValue.storagePath || settings.timeZoneIdentifier != oldValue.timeZoneIdentifier {
                reconfigureStorageAndReload()
            } else if settings.midnightResetEnabled != oldValue.midnightResetEnabled {
                refreshMorningCarryoverIfNeeded()
            } else if settings.focusPreviewMaxChars != oldValue.focusPreviewMaxChars
                || settings.focusPreviewEllipsis != oldValue.focusPreviewEllipsis {
                onBig3DidChange?()
            }
        }
    }
    public private(set) var syncStatus: StorageSyncStatus
    public private(set) var detectedObsidianVault: DetectedObsidianVault?
    public private(set) var transientMessage: String?
    public private(set) var activeDueReminders: [ActiveReminder] = []
    public private(set) var routines: [RoutineItem] = []

    /// Invoked whenever Big 3 items, completion states, or top-bar reminder state change.
    public var onBig3DidChange: (() -> Void)?
    /// Invoked once when a scheduled reminder newly becomes due (used for Dynamic Island pop-out & sound).
    public var onReminderTriggered: ((ActiveReminder) -> Void)?

    public let settingsDirectoryURL: URL
    private let settingsFileURL: URL
    private let overrideCalendar: Calendar?
    private let nowProvider: () -> Date
    private let watcher = DirectoryChangeWatcher()

    public var activeCalendar: Calendar {
        if let id = settings.timeZoneIdentifier, !id.isEmpty, let tz = TimeZone(identifier: id) {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            return cal
        }
        return overrideCalendar ?? settings.resolvedCalendar
    }

    public var activeTimeZone: TimeZone {
        activeCalendar.timeZone
    }

    private var lastSyncedMarkdown: String?
    private var messageTask: Task<Void, Never>?
    private var externalReloadTask: Task<Void, Never>?
    private var dismissedRemindersByID: [UUID: ReminderTime] = [:]
    private var triggeredReminderKeys: Set<String> = []

    public static func defaultSettingsDirectoryURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("TodayDump", isDirectory: true)
    }

    public init(
        settingsDirectoryURL: URL = DumpStore.defaultSettingsDirectoryURL(),
        initialSettings: AppSettings? = nil,
        calendar: Calendar? = nil,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.settingsDirectoryURL = settingsDirectoryURL
        self.settingsFileURL = settingsDirectoryURL.appendingPathComponent("settings.json")
        self.overrideCalendar = calendar
        self.nowProvider = nowProvider

        let resolvedSettings = initialSettings ?? Self.loadSettings(from: settingsFileURL) ?? AppSettings()
        self.settings = resolvedSettings

        let initialCal: Calendar = {
            if let id = resolvedSettings.timeZoneIdentifier, !id.isEmpty, let tz = TimeZone(identifier: id) {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = tz
                return cal
            }
            return calendar ?? resolvedSettings.resolvedCalendar
        }()

        let todayKey = DateKeyFormatter.dateKey(for: nowProvider(), calendar: initialCal)
        self.document = DumpDocument(activeDateKey: todayKey)
        self.syncStatus = .ready(Self.activeFileURL(for: resolvedSettings, dateKey: todayKey).lastPathComponent)

        reconfigureStorageAndReload()
    }

    // MARK: - Active File Paths (Daily Markdown Single Source of Truth)

    public var activeMarkdownFileURL: URL {
        Self.activeFileURL(for: settings, dateKey: document.activeDateKey)
    }

    public var activeStorageDirectoryURL: URL {
        URL(fileURLWithPath: settings.storagePath, isDirectory: true)
    }

    /// Dedicated subfolder for routine todo templates (`<storagePath>/Routines/routines.md`).
    public var routineFolderURL: URL {
        activeStorageDirectoryURL.appendingPathComponent("Routines", isDirectory: true)
    }

    public var routineFileURL: URL {
        routineFolderURL.appendingPathComponent("routines.md")
    }

    private static func activeFileURL(for settings: AppSettings, dateKey: String) -> URL {
        URL(fileURLWithPath: settings.storagePath, isDirectory: true)
            .appendingPathComponent("\(dateKey).md")
    }

    // MARK: - Computed Helpers

    public var l10n: L10n {
        L10n(settings.language)
    }

    public var activeBig3Count: Int {
        document.big3Items.count
    }

    public var completedBig3Count: Int {
        document.big3Items.filter(\.isDone).count
    }

    public var canAddBig3: Bool {
        document.big3Items.count < 3
    }

    public var focusedBig3Item: Big3Item? {
        document.big3Items.first(where: { $0.isFocused && !$0.isDone })
    }

    /// Formatted short label for the collapsed top bar when a Big 3 item is currently in focus.
    public var collapsedFocusLabel: String? {
        guard let focused = focusedBig3Item else { return nil }
        return Self.formatFocusPreview(
            focused.text,
            maxChars: settings.focusPreviewMaxChars,
            appendEllipsis: settings.focusPreviewEllipsis
        )
    }

    /// Highest-priority currently due reminder (most recently triggered, Big 3 prioritized on ties).
    public var primaryActiveReminder: ActiveReminder? {
        activeDueReminders.first
    }

    /// Formatted short label for the collapsed top bar when a reminder is actively due.
    public var collapsedReminderLabel: String? {
        guard let active = primaryActiveReminder else { return nil }
        return Self.formatFocusPreview(
            active.text,
            maxChars: settings.focusPreviewMaxChars,
            appendEllipsis: settings.focusPreviewEllipsis
        )
    }

    public func isReminderDue(big3ID: UUID) -> Bool {
        activeDueReminders.contains { $0.isBig3 && $0.itemID == big3ID }
    }

    public func isReminderDue(inboxID: UUID) -> Bool {
        activeDueReminders.contains { !$0.isBig3 && $0.itemID == inboxID }
    }

    public func isReminderDismissed(big3 item: Big3Item) -> Bool {
        guard let time = item.reminderTime else { return false }
        return isDismissed(itemID: item.id, text: item.text, time: time)
    }

    public func isReminderDismissed(inbox item: InboxItem) -> Bool {
        guard item.kind == .todo, let time = item.reminderTime else { return false }
        return isDismissed(itemID: item.id, text: item.text, time: time)
    }

    public func currentNow() -> Date {
        nowProvider()
    }

    public static func formatFocusPreview(_ text: String, maxChars: Int, appendEllipsis: Bool) -> String {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = AppSettings.clampedFocusPreviewMaxChars(maxChars)
        guard cleaned.count > limit else { return cleaned }
        let prefix = String(cleaned.prefix(limit))
        return appendEllipsis ? "\(prefix)…" : prefix
    }

    /// Previous day's Big 3 candidates available to fill today when today's Big 3 is empty.
    /// Unfinished Big 3 items from the most recent earlier day. Empty when that day's Big 3 were all done,
    /// so finished work is never offered again.
    public var previousDayBig3Candidates: [Big3Item] {
        guard let latest = document.archives.first(where: { $0.dateKey < document.activeDateKey && !$0.big3.isEmpty }) else {
            return []
        }
        return latest.big3.filter { !$0.isDone }
    }

    public var completedInboxTodoCount: Int {
        document.inbox.filter { $0.kind == .todo && $0.isDone }.count
    }

    /// Inbox items for a filter. With `hidingCompleted`, finished todos are left out
    /// (except IDs in `keeping`, e.g. a todo that was just checked and is still animating out).
    public func filteredInbox(
        _ filter: InboxFilter,
        hidingCompleted: Bool,
        keeping keptIDs: Set<UUID> = []
    ) -> [InboxItem] {
        let items = filteredInbox(filter)
        guard hidingCompleted else { return items }
        return items.filter { !($0.kind == .todo && $0.isDone) || keptIDs.contains($0.id) }
    }

    public func filteredInbox(_ filter: InboxFilter) -> [InboxItem] {
        switch filter {
        case .all:
            return document.inbox
        case .todo:
            return document.inbox.filter { $0.kind == .todo }
        case .note:
            return document.inbox.filter { $0.kind == .note }
        }
    }

    // MARK: - Capture & Inbox Actions

    @discardableResult
    public func capture(
        _ rawText: String,
        forceTodo: Bool = true,
        lockedKind: InboxKind? = nil,
        reminderTime: ReminderTime? = nil
    ) -> InboxItem? {
        checkMidnightRollover()
        guard let parsed = CaptureParser.parse(rawText, forceTodo: forceTodo, lockedKind: lockedKind) else { return nil }
        let now = nowProvider()
        let resolvedReminder = parsed.kind == .todo ? (parsed.reminderTime ?? reminderTime) : nil
        let item = InboxItem(
            kind: parsed.kind,
            text: parsed.text,
            isDone: parsed.isDone,
            reminderTime: resolvedReminder,
            createdAt: now,
            completedAt: parsed.isDone ? now : nil
        )
        document.inbox.append(item)
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: true)
        return item
    }

    public func toggleInboxTodo(_ id: UUID) {
        guard let index = document.inbox.firstIndex(where: { $0.id == id }) else { return }
        guard document.inbox[index].kind == .todo else { return }
        document.inbox[index].isDone.toggle()
        document.inbox[index].completedAt = document.inbox[index].isDone ? nowProvider() : nil
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: false)
    }

    public func convertNoteToTodo(_ id: UUID) {
        guard let index = document.inbox.firstIndex(where: { $0.id == id }) else { return }
        document.inbox[index].kind = .todo
        document.inbox[index].isDone = false
        document.inbox[index].completedAt = nil
        writeActiveMarkdown()
        showMessage(l10n.msgConvertedToTodo)
    }

    public func convertTodoToNote(_ id: UUID) {
        guard let index = document.inbox.firstIndex(where: { $0.id == id }) else { return }
        document.inbox[index].kind = .note
        document.inbox[index].isDone = false
        document.inbox[index].reminderTime = nil
        document.inbox[index].completedAt = nil
        dismissedRemindersByID.removeValue(forKey: id)
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: false)
        showMessage(l10n.msgConvertedToNote)
    }

    public func updateInboxText(_ id: UUID, text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let index = document.inbox.firstIndex(where: { $0.id == id }) else { return }
        if document.inbox[index].kind == .todo {
            let extracted = ReminderTime.extractAtToken(from: cleaned)
            guard !extracted.text.isEmpty else { return }
            document.inbox[index].text = extracted.text
            if let newReminder = extracted.reminder {
                clearDismissedAndTriggered(itemID: id, text: extracted.text, time: newReminder)
                document.inbox[index].reminderTime = newReminder
            }
        } else {
            document.inbox[index].text = cleaned
        }
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: true)
        showMessage(l10n.msgSaved)
    }

    public func setInboxReminder(id: UUID, time: ReminderTime?) {
        guard let index = document.inbox.firstIndex(where: { $0.id == id }),
              document.inbox[index].kind == .todo else { return }
        let oldTime = document.inbox[index].reminderTime
        let text = document.inbox[index].text
        if let oldTime {
            clearDismissedAndTriggered(itemID: id, text: text, time: oldTime)
        }
        if let time {
            clearDismissedAndTriggered(itemID: id, text: text, time: time)
        }
        document.inbox[index].reminderTime = time
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: true)
        if let time {
            showMessage(l10n.msgReminderSet(time.formatted))
        } else {
            showMessage(l10n.msgReminderCleared)
        }
    }

    public func moveInboxItem(fromID sourceID: UUID, toID destinationID: UUID, persist: Bool = true) {
        guard sourceID != destinationID,
              let fromIndex = document.inbox.firstIndex(where: { $0.id == sourceID }),
              let toIndex = document.inbox.firstIndex(where: { $0.id == destinationID }) else {
            return
        }
        let moved = document.inbox.remove(at: fromIndex)
        document.inbox.insert(moved, at: toIndex)
        if persist {
            writeActiveMarkdown()
        }
    }

    public func commitInboxReorder() {
        writeActiveMarkdown()
    }

    public func deleteInboxItem(_ id: UUID) {
        let before = document.inbox.count
        document.inbox.removeAll { $0.id == id }
        guard document.inbox.count != before else { return }
        dismissedRemindersByID.removeValue(forKey: id)
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: false)
        showMessage(l10n.msgDeleted)
    }

    // MARK: - Big 3 Crown Actions (Dynamic 1...3, Draggable, Pinnable)

    @discardableResult
    public func addBig3(text: String, sourceKind: InboxKind = .todo, reminderTime: ReminderTime? = nil) -> Bool {
        checkMidnightRollover()
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, document.big3Items.count < 3 else {
            if document.big3Items.count >= 3 {
                showMessage(l10n.msgBig3Full)
            }
            return false
        }
        let extracted = ReminderTime.extractAtToken(from: cleaned)
        guard !extracted.text.isEmpty else { return false }
        document.big3Items.append(
            Big3Item(
                text: extracted.text,
                isDone: false,
                sourceKind: sourceKind,
                reminderTime: extracted.reminder ?? reminderTime,
                createdAt: nowProvider()
            )
        )
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: true)
        onBig3DidChange?()
        return true
    }

    public func updateBig3(id: UUID, text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let index = document.big3Items.firstIndex(where: { $0.id == id }) else { return }
        let extracted = ReminderTime.extractAtToken(from: cleaned)
        guard !extracted.text.isEmpty else { return }
        document.big3Items[index].text = extracted.text
        if let newReminder = extracted.reminder {
            clearDismissedAndTriggered(itemID: id, text: extracted.text, time: newReminder)
            document.big3Items[index].reminderTime = newReminder
        }
        if document.big3Items[index].isFocused {
            settings.focusedBig3DateKey = document.activeDateKey
            settings.focusedBig3Text = extracted.text
        }
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: true)
        showMessage(l10n.msgSaved)
    }

    public func setBig3Reminder(id: UUID, time: ReminderTime?) {
        guard let index = document.big3Items.firstIndex(where: { $0.id == id }) else { return }
        let oldTime = document.big3Items[index].reminderTime
        let text = document.big3Items[index].text
        if let oldTime {
            clearDismissedAndTriggered(itemID: id, text: text, time: oldTime)
        }
        if let time {
            clearDismissedAndTriggered(itemID: id, text: text, time: time)
        }
        document.big3Items[index].reminderTime = time
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: true)
        if let time {
            showMessage(l10n.msgReminderSet(time.formatted))
        } else {
            showMessage(l10n.msgReminderCleared)
        }
    }

    @discardableResult
    public func toggleBig3Focus(id: UUID) -> Bool {
        guard let targetIndex = document.big3Items.firstIndex(where: { $0.id == id }) else { return false }
        guard !document.big3Items[targetIndex].isDone else { return false }

        let willFocus = !document.big3Items[targetIndex].isFocused
        for i in document.big3Items.indices {
            document.big3Items[i].isFocused = (i == targetIndex) ? willFocus : false
        }

        if willFocus {
            settings.focusedBig3DateKey = document.activeDateKey
            settings.focusedBig3Text = document.big3Items[targetIndex].text
            showMessage(l10n.msgFocusStarted)
        } else {
            settings.focusedBig3DateKey = nil
            settings.focusedBig3Text = nil
            showMessage(l10n.msgFocusCleared)
        }

        onBig3DidChange?()
        return willFocus
    }

    @discardableResult
    public func toggleBig3(id: UUID) -> Bool {
        guard let index = document.big3Items.firstIndex(where: { $0.id == id }) else { return false }
        document.big3Items[index].isDone.toggle()
        document.big3Items[index].completedAt = document.big3Items[index].isDone ? nowProvider() : nil
        if document.big3Items[index].isDone && document.big3Items[index].isFocused {
            document.big3Items[index].isFocused = false
            settings.focusedBig3DateKey = nil
            settings.focusedBig3Text = nil
        }
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: false)
        onBig3DidChange?()
        return document.big3Items[index].isDone
    }

    @discardableResult
    public func toggleBig3(at index: Int) -> Bool {
        guard document.big3Items.indices.contains(index) else { return false }
        return toggleBig3(id: document.big3Items[index].id)
    }

    public func moveBig3(fromID sourceID: UUID, toID destinationID: UUID, persist: Bool = true) {
        guard sourceID != destinationID,
              let fromIndex = document.big3Items.firstIndex(where: { $0.id == sourceID }),
              let toIndex = document.big3Items.firstIndex(where: { $0.id == destinationID }) else {
            return
        }
        let moved = document.big3Items.remove(at: fromIndex)
        document.big3Items.insert(moved, at: toIndex)
        if persist {
            writeActiveMarkdown()
            onBig3DidChange?()
        }
    }

    public func commitBig3Reorder() {
        writeActiveMarkdown()
        onBig3DidChange?()
    }

    public func unpinBig3ToInbox(id: UUID) {
        guard let index = document.big3Items.firstIndex(where: { $0.id == id }) else { return }
        let item = document.big3Items.remove(at: index)
        if item.isFocused {
            settings.focusedBig3DateKey = nil
            settings.focusedBig3Text = nil
        }
        let returned = InboxItem(
            kind: item.sourceKind,
            text: item.text,
            isDone: item.sourceKind == .todo ? item.isDone : false,
            reminderTime: item.sourceKind == .todo ? item.reminderTime : nil,
            createdAt: item.createdAt,
            completedAt: item.completedAt
        )
        if let dismissed = dismissedRemindersByID.removeValue(forKey: item.id) {
            dismissedRemindersByID[returned.id] = dismissed
        }
        document.inbox.insert(returned, at: 0)
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: false)
        onBig3DidChange?()
        showMessage(l10n.msgUnpinned)
    }

    public func removeBig3(id: UUID) {
        let before = document.big3Items.count
        let wasFocused = document.big3Items.first(where: { $0.id == id })?.isFocused == true
        document.big3Items.removeAll { $0.id == id }
        guard document.big3Items.count != before else { return }
        dismissedRemindersByID.removeValue(forKey: id)
        if wasFocused {
            settings.focusedBig3DateKey = nil
            settings.focusedBig3Text = nil
        }
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: false)
        onBig3DidChange?()
        showMessage(l10n.msgDeleted)
    }

    /// Pins any Todo or Note from Inbox directly into Big 3 (max 3).
    @discardableResult
    public func pinInboxItemToBig3(_ id: UUID) -> Big3PinResult {
        guard let inboxIndex = document.inbox.firstIndex(where: { $0.id == id }) else {
            return .notFound
        }
        guard document.big3Items.count < 3 else {
            showMessage(l10n.msgBig3Full)
            return .full
        }

        let item = document.inbox.remove(at: inboxIndex)
        let pinned = Big3Item(
            text: item.text,
            isDone: item.kind == .todo ? item.isDone : false,
            sourceKind: item.kind,
            reminderTime: item.kind == .todo ? item.reminderTime : nil,
            createdAt: item.createdAt,
            completedAt: item.completedAt
        )
        if let dismissed = dismissedRemindersByID.removeValue(forKey: item.id) {
            dismissedRemindersByID[pinned.id] = dismissed
        }
        document.big3Items.append(pinned)
        let newIndex = document.big3Items.count - 1
        writeActiveMarkdown()
        evaluateReminders(emitTrigger: false)
        onBig3DidChange?()
        showMessage(l10n.msgPinnedToBig3(newIndex + 1))
        return .pinned(index: newIndex)
    }

    /// Fills today's empty Big 3 from the most recent previous day's Big 3 items.
    @discardableResult
    public func fillBig3FromPreviousDay() -> Int {
        let candidates = previousDayBig3Candidates
        guard !candidates.isEmpty else { return 0 }

        var added = 0
        for item in candidates where document.big3Items.count < 3 {
            document.big3Items.append(
                Big3Item(
                    text: item.text,
                    isDone: false,
                    sourceKind: item.sourceKind,
                    createdAt: nowProvider()
                )
            )
            added += 1
        }

        if added > 0 {
            if document.pendingCarryover != nil {
                settings.handledCarryoverDateKey = document.activeDateKey
                document.pendingCarryover = nil
            }
            writeActiveMarkdown()
            onBig3DidChange?()
            showMessage(l10n.msgReusedYesterday(added))
        }
        return added
    }

    // MARK: - Cherry-Pick Sync from Past Days to Today

    /// Syncs a single item from a past day's Big 3 into today (to Big 3 if preferred & space permits, else today's Inbox).
    @discardableResult
    public func syncArchivedBig3ToToday(_ item: Big3Item, preferBig3: Bool = true) -> Bool {
        checkMidnightRollover()
        if preferBig3 && document.big3Items.count < 3 {
            document.big3Items.append(
                Big3Item(
                    text: item.text,
                    isDone: false,
                    sourceKind: item.sourceKind,
                    createdAt: nowProvider()
                )
            )
            writeActiveMarkdown()
            onBig3DidChange?()
            showMessage(l10n.msgSyncedToTodayBig3)
            return true
        } else {
            document.inbox.append(
                InboxItem(
                    kind: .todo,
                    text: item.text,
                    isDone: false,
                    createdAt: nowProvider()
                )
            )
            writeActiveMarkdown()
            showMessage(l10n.msgSyncedToTodayInbox)
            return true
        }
    }

    /// Syncs a single Task or Note from a past day into today's Inbox (or directly to today's Big 3 if requested).
    @discardableResult
    public func syncArchivedInboxItemToToday(_ item: InboxItem, toBig3: Bool = false) -> Bool {
        checkMidnightRollover()
        if toBig3 {
            guard document.big3Items.count < 3 else {
                showMessage(l10n.msgBig3Full)
                return false
            }
            document.big3Items.append(
                Big3Item(
                    text: item.text,
                    isDone: false,
                    sourceKind: item.kind,
                    createdAt: nowProvider()
                )
            )
            writeActiveMarkdown()
            onBig3DidChange?()
            showMessage(l10n.msgSyncedToTodayBig3)
            return true
        } else {
            document.inbox.append(
                InboxItem(
                    kind: item.kind,
                    text: item.text,
                    isDone: false,
                    createdAt: nowProvider()
                )
            )
            writeActiveMarkdown()
            showMessage(l10n.msgSyncedToTodayInbox)
            return true
        }
    }

    // MARK: - Midnight Rollover & Morning Whisper (Pure Markdown)

    @discardableResult
    public func checkMidnightRollover() -> Bool {
        let todayKey = DateKeyFormatter.dateKey(for: nowProvider(), calendar: activeCalendar)
        guard todayKey != document.activeDateKey else { return false }

        document.activeDateKey = todayKey

        if settings.midnightResetEnabled {
            document.big3Items = []
            document.inbox = []
            document.frontmatterBlock = nil
            document.titleLine = nil
            document.extraTrailingContent = nil
            lastSyncedMarkdown = nil
            resetReminderSessionStateForNewDay()

            loadActiveFileFromDiskIfPresent()
            applyRoutinesForActiveDayIfNeeded()
            refreshArchivesFromFolder()
            refreshMorningCarryoverIfNeeded()
            evaluateReminders(emitTrigger: false)
            syncStatus = .ready(activeMarkdownFileURL.lastPathComponent)
            onBig3DidChange?()
            return true
        } else {
            reloadFromDisk(force: true)
            applyRoutinesForActiveDayIfNeeded()
            return false
        }
    }

    public func acceptMorningCarryover() {
        guard let carryover = document.pendingCarryover else { return }

        for item in carryover.unfinishedBig3 {
            if document.big3Items.count < 3 {
                document.big3Items.append(
                    Big3Item(
                        text: item.text,
                        isDone: false,
                        sourceKind: item.sourceKind,
                        createdAt: nowProvider()
                    )
                )
            } else {
                document.inbox.append(InboxItem(kind: .todo, text: item.text, isDone: false, createdAt: nowProvider()))
            }
        }

        for todo in carryover.unfinishedTodos {
            document.inbox.append(InboxItem(kind: .todo, text: todo.text, isDone: false, createdAt: todo.createdAt))
        }

        document.pendingCarryover = nil
        settings.handledCarryoverDateKey = document.activeDateKey
        writeActiveMarkdown()
        onBig3DidChange?()
        showMessage(l10n.msgCarriedOver(carryover.totalCount))
    }

    public func dismissMorningCarryover() {
        guard document.pendingCarryover != nil else { return }
        document.pendingCarryover = nil
        settings.handledCarryoverDateKey = document.activeDateKey
        showMessage(l10n.msgFreshStart)
    }

    // MARK: - Storage Linking, Folder Migration & Two-Way Reload

    /// Lists existing daily `YYYY-MM-DD.md` files in the current folder so the UI can ask whether to bring them along.
    public func markdownFilesInCurrentFolder() -> [URL] {
        let folderURL = activeStorageDirectoryURL
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let dateRegex = "^\\d{4}-\\d{2}-\\d{2}$"
        return files.filter { url in
            guard url.pathExtension.lowercased() == "md" else { return false }
            let stem = url.deletingPathExtension().lastPathComponent
            return stem.range(of: dateRegex, options: .regularExpression) != nil
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @discardableResult
    public func switchDailyFolder(to destinationPath: String, migrateFiles: Bool) -> FolderMigrationReport {
        let fm = FileManager.default
        let destURL = URL(fileURLWithPath: destinationPath, isDirectory: true).standardizedFileURL
        let currentURL = activeStorageDirectoryURL.standardizedFileURL

        guard destURL.path != currentURL.path else {
            return FolderMigrationReport(movedCount: 0, skippedCount: 0)
        }

        var moved = 0
        var skipped = 0

        if migrateFiles {
            try? fm.createDirectory(at: destURL, withIntermediateDirectories: true)
            let filesToMigrate = markdownFilesInCurrentFolder()

            for sourceURL in filesToMigrate {
                let targetURL = destURL.appendingPathComponent(sourceURL.lastPathComponent)
                if fm.fileExists(atPath: targetURL.path) {
                    skipped += 1
                    continue
                }
                do {
                    try fm.moveItem(at: sourceURL, to: targetURL)
                    moved += 1
                } catch {
                    if (try? fm.copyItem(at: sourceURL, to: targetURL)) != nil {
                        try? fm.removeItem(at: sourceURL)
                        moved += 1
                    } else {
                        skipped += 1
                    }
                }
            }

            // Also migrate Routines/routines.md if present in the old folder
            let oldRoutineFile = currentURL.appendingPathComponent("Routines/routines.md")
            let newRoutineFolder = destURL.appendingPathComponent("Routines", isDirectory: true)
            let newRoutineFile = newRoutineFolder.appendingPathComponent("routines.md")
            if fm.fileExists(atPath: oldRoutineFile.path), !fm.fileExists(atPath: newRoutineFile.path) {
                try? fm.createDirectory(at: newRoutineFolder, withIntermediateDirectories: true)
                if (try? fm.moveItem(at: oldRoutineFile, to: newRoutineFile)) == nil,
                   (try? fm.copyItem(at: oldRoutineFile, to: newRoutineFile)) != nil {
                    try? fm.removeItem(at: oldRoutineFile)
                }
            }
        }

        settings.storagePath = destURL.path

        if migrateFiles && moved > 0 {
            showMessage(l10n.msgMigrated(moved, skipped: skipped))
        }

        return FolderMigrationReport(movedCount: moved, skippedCount: skipped)
    }

    public func setDailyFolder(path: String) {
        settings.storagePath = path
    }

    public func reloadFromDisk(force: Bool = false) {
        let fileURL = activeMarkdownFileURL
        refreshArchivesFromFolder()

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            if force {
                document.big3Items = []
                document.inbox = []
                document.frontmatterBlock = nil
                document.titleLine = nil
                document.extraTrailingContent = nil
                lastSyncedMarkdown = nil
                evaluateReminders(emitTrigger: false)
                syncStatus = .ready(fileURL.lastPathComponent)
                onBig3DidChange?()
            }
            return
        }

        do {
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            if !force && content == lastSyncedMarkdown {
                return
            }

            let parsed = MarkdownDocumentCodec.parse(
                content,
                fallbackDateKey: document.activeDateKey,
                referenceDate: nowProvider(),
                timeZone: activeTimeZone
            )
            document.big3Items = parsed.big3Items
            reapplyPersistedBig3Focus()
            document.inbox = parsed.inbox
            document.frontmatterBlock = parsed.frontmatterBlock
            document.titleLine = parsed.titleLine
            document.extraTrailingContent = parsed.extraTrailingContent
            lastSyncedMarkdown = content

            syncStatus = force ? .ready(fileURL.lastPathComponent) : .reloadedFromDisk(nowProvider())
            evaluateReminders(emitTrigger: !force)
            onBig3DidChange?()
        } catch {
            syncStatus = .failed(error.localizedDescription)
        }
    }

    // MARK: - Daily Routine Templates (`Routines/routines.md`)

    public func reloadRoutinesFromDisk() {
        let url = routineFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            routines = []
            return
        }
        routines = RoutineDocumentCodec.parse(content)
    }

    @discardableResult
    public func addRoutine(text: String, reminderTime: ReminderTime? = nil) -> RoutineItem? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let extracted = ReminderTime.extractAtToken(from: cleaned)
        guard !extracted.text.isEmpty else { return nil }

        let item = RoutineItem(
            text: extracted.text,
            reminderTime: extracted.reminder ?? reminderTime
        )
        routines.append(item)
        if settings.appliedRoutineDateKey == nil {
            settings.appliedRoutineDateKey = document.activeDateKey
        }
        writeRoutinesMarkdown()
        return item
    }

    public func updateRoutine(id: UUID, text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let idx = routines.firstIndex(where: { $0.id == id }) else { return }
        let extracted = ReminderTime.extractAtToken(from: cleaned)
        guard !extracted.text.isEmpty else { return }
        routines[idx].text = extracted.text
        if let newReminder = extracted.reminder {
            routines[idx].reminderTime = newReminder
        }
        writeRoutinesMarkdown()
    }

    public func setRoutineReminder(id: UUID, time: ReminderTime?) {
        guard let idx = routines.firstIndex(where: { $0.id == id }) else { return }
        routines[idx].reminderTime = time
        writeRoutinesMarkdown()
    }

    public func removeRoutine(id: UUID) {
        let before = routines.count
        routines.removeAll { $0.id == id }
        guard routines.count != before else { return }
        writeRoutinesMarkdown()
    }

    public func moveRoutine(id: UUID, by offset: Int) {
        guard let index = routines.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard routines.indices.contains(target), target != index else { return }
        let item = routines.remove(at: index)
        routines.insert(item, at: target)
        writeRoutinesMarkdown()
    }

    /// Inserts all routine templates not already present in today's Tasks / Big 3 into today's Inbox as Todos.
    @discardableResult
    public func applyRoutinesToToday(markApplied: Bool = true) -> Int {
        reloadRoutinesFromDisk()
        guard !routines.isEmpty else {
            if markApplied {
                settings.appliedRoutineDateKey = document.activeDateKey
            }
            return 0
        }

        var existingTexts = Set<String>()
        for item in document.big3Items {
            existingTexts.insert(item.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        for item in document.inbox where item.kind == .todo {
            existingTexts.insert(item.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let now = nowProvider()
        var inserted = 0
        for routine in routines {
            let key = routine.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !existingTexts.contains(key) else { continue }
            existingTexts.insert(key)
            document.inbox.append(
                InboxItem(
                    kind: .todo,
                    text: routine.text,
                    isDone: false,
                    reminderTime: routine.reminderTime,
                    createdAt: now
                )
            )
            inserted += 1
        }

        if markApplied {
            settings.appliedRoutineDateKey = document.activeDateKey
        }

        if inserted > 0 {
            writeActiveMarkdown()
            evaluateReminders(emitTrigger: true)
            showMessage(l10n.msgRoutinesApplied(inserted))
        }
        return inserted
    }

    private func applyRoutinesForActiveDayIfNeeded() {
        reloadRoutinesFromDisk()
        guard settings.appliedRoutineDateKey != document.activeDateKey else { return }
        guard !routines.isEmpty else { return }
        _ = applyRoutinesToToday(markApplied: true)
    }

    private func writeRoutinesMarkdown() {
        do {
            try FileManager.default.createDirectory(at: routineFolderURL, withIntermediateDirectories: true)
            let content = RoutineDocumentCodec.render(routines)
            guard let data = content.data(using: .utf8) else { return }
            try data.write(to: routineFileURL, options: .atomic)
        } catch {
            syncStatus = .failed(error.localizedDescription)
        }
    }

    // MARK: - Reminder Scheduling & Evaluation Engine

    public func dismissReminder(big3ID: UUID) {
        guard let item = document.big3Items.first(where: { $0.id == big3ID }),
              let time = item.reminderTime else { return }
        recordDismissed(itemID: item.id, text: item.text, time: time)
        evaluateReminders(emitTrigger: false)
        showMessage(l10n.msgReminderDismissed)
    }

    public func dismissReminder(inboxID: UUID) {
        guard let item = document.inbox.first(where: { $0.id == inboxID }),
              item.kind == .todo,
              let time = item.reminderTime else { return }
        recordDismissed(itemID: item.id, text: item.text, time: time)
        evaluateReminders(emitTrigger: false)
        showMessage(l10n.msgReminderDismissed)
    }

    public func dismissReminder(_ reminder: ActiveReminder) {
        switch reminder.target {
        case .big3(let id):
            dismissReminder(big3ID: id)
        case .inbox(let id):
            dismissReminder(inboxID: id)
        }
    }

    /// Re-evaluates all scheduled reminders against current time.
    /// Safe to call periodically (e.g., every second) — only notifies UI/callbacks on actual transitions.
    public func evaluateReminders(emitTrigger: Bool = true) {
        let now = nowProvider()
        let dateKey = document.activeDateKey
        let tz = activeTimeZone

        var due: [(reminder: ActiveReminder, order: Int)] = []
        var order = 0

        for item in document.big3Items where !item.isDone {
            guard let time = item.reminderTime,
                  let triggerDate = time.date(on: dateKey, timeZone: tz),
                  now >= triggerDate,
                  !isDismissed(itemID: item.id, text: item.text, time: time) else {
                continue
            }
            due.append((
                ActiveReminder(
                    target: .big3(item.id),
                    itemID: item.id,
                    isBig3: true,
                    text: item.text,
                    reminderTime: time,
                    triggerDate: triggerDate
                ),
                order
            ))
            order += 1
        }

        for item in document.inbox where item.kind == .todo && !item.isDone {
            guard let time = item.reminderTime,
                  let triggerDate = time.date(on: dateKey, timeZone: tz),
                  now >= triggerDate,
                  !isDismissed(itemID: item.id, text: item.text, time: time) else {
                continue
            }
            due.append((
                ActiveReminder(
                    target: .inbox(item.id),
                    itemID: item.id,
                    isBig3: false,
                    text: item.text,
                    reminderTime: time,
                    triggerDate: triggerDate
                ),
                order
            ))
            order += 1
        }

        // Most recently triggered reminder takes spotlight; ties favor Big 3 then document order.
        let sortedDue = due.sorted { lhs, rhs in
            if lhs.reminder.reminderTime != rhs.reminder.reminderTime {
                return lhs.reminder.reminderTime > rhs.reminder.reminderTime
            }
            if lhs.reminder.isBig3 != rhs.reminder.isBig3 {
                return lhs.reminder.isBig3
            }
            return lhs.order < rhs.order
        }.map(\.reminder)

        let previousPrimary = activeDueReminders.first
        let didListChange = sortedDue != activeDueReminders
        if didListChange {
            activeDueReminders = sortedDue
        }

        var newlyTriggered: ActiveReminder? = nil
        for reminder in sortedDue {
            let sig = reminderSignature(text: reminder.text, time: reminder.reminderTime)
            if !triggeredReminderKeys.contains(sig) {
                triggeredReminderKeys.insert(sig)
                if newlyTriggered == nil {
                    newlyTriggered = reminder
                }
            }
        }

        if previousPrimary != activeDueReminders.first {
            onBig3DidChange?()
        }

        if emitTrigger, let newlyTriggered {
            onReminderTriggered?(newlyTriggered)
        }
    }

    private func reminderSignature(text: String, time: ReminderTime) -> String {
        "\(document.activeDateKey)|\(text)|\(time.formatted)"
    }

    private func isDismissed(itemID: UUID, text: String, time: ReminderTime) -> Bool {
        if dismissedRemindersByID[itemID] == time {
            return true
        }
        guard settings.dismissedReminderDateKey == document.activeDateKey else {
            return false
        }
        let sig = reminderSignature(text: text, time: time)
        return settings.dismissedReminderKeys.contains(sig)
    }

    private func recordDismissed(itemID: UUID, text: String, time: ReminderTime) {
        dismissedRemindersByID[itemID] = time
        let sig = reminderSignature(text: text, time: time)
        if settings.dismissedReminderDateKey != document.activeDateKey {
            settings.dismissedReminderDateKey = document.activeDateKey
            settings.dismissedReminderKeys = [sig]
        } else if !settings.dismissedReminderKeys.contains(sig) {
            settings.dismissedReminderKeys.append(sig)
        }
    }

    private func clearDismissedAndTriggered(itemID: UUID, text: String, time: ReminderTime) {
        if dismissedRemindersByID[itemID] == time {
            dismissedRemindersByID.removeValue(forKey: itemID)
        }
        let sig = reminderSignature(text: text, time: time)
        triggeredReminderKeys.remove(sig)
        if settings.dismissedReminderDateKey == document.activeDateKey,
           settings.dismissedReminderKeys.contains(sig) {
            settings.dismissedReminderKeys.removeAll { $0 == sig }
        }
    }

    private func resetReminderSessionStateForNewDay() {
        dismissedRemindersByID.removeAll()
        triggeredReminderKeys.removeAll()
        activeDueReminders = []
        if settings.dismissedReminderDateKey != document.activeDateKey {
            settings.dismissedReminderDateKey = document.activeDateKey
            settings.dismissedReminderKeys = []
        }
    }

    private func reconfigureStorageAndReload() {
        ensureStorageDirectoryExists()
        lastSyncedMarkdown = nil
        detectedObsidianVault = ObsidianVaultDetector.detectVault(containing: settings.storagePath)

        let todayKey = DateKeyFormatter.dateKey(for: nowProvider(), calendar: activeCalendar)
        document.activeDateKey = todayKey
        document.big3Items = []
        document.inbox = []
        document.frontmatterBlock = nil
        document.titleLine = nil
        document.extraTrailingContent = nil

        loadActiveFileFromDiskIfPresent()
        applyRoutinesForActiveDayIfNeeded()
        refreshArchivesFromFolder()
        refreshMorningCarryoverIfNeeded()
        evaluateReminders(emitTrigger: false)

        syncStatus = .ready(activeMarkdownFileURL.lastPathComponent)
        onBig3DidChange?()
        startDirectoryWatcher()
    }

    private func loadActiveFileFromDiskIfPresent() {
        let fileURL = activeMarkdownFileURL
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return
        }

        let parsed = MarkdownDocumentCodec.parse(
            content,
            fallbackDateKey: document.activeDateKey,
            referenceDate: nowProvider(),
            timeZone: activeTimeZone
        )
        document.big3Items = parsed.big3Items
        reapplyPersistedBig3Focus()
        document.inbox = parsed.inbox
        document.frontmatterBlock = parsed.frontmatterBlock
        document.titleLine = parsed.titleLine
        document.extraTrailingContent = parsed.extraTrailingContent
        lastSyncedMarkdown = content
    }

    private func reapplyPersistedBig3Focus() {
        guard settings.focusedBig3DateKey == document.activeDateKey,
              let targetText = settings.focusedBig3Text, !targetText.isEmpty else {
            return
        }
        var matched = false
        for i in document.big3Items.indices {
            if !matched && !document.big3Items[i].isDone && document.big3Items[i].text == targetText {
                document.big3Items[i].isFocused = true
                matched = true
            } else {
                document.big3Items[i].isFocused = false
            }
        }
    }

    private func refreshArchivesFromFolder() {
        let folderURL = activeStorageDirectoryURL
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            document.archives = []
            return
        }

        let dateRegex = "^\\d{4}-\\d{2}-\\d{2}$"
        var loaded: [DayArchive] = []

        for url in files where url.pathExtension.lowercased() == "md" {
            let stem = url.deletingPathExtension().lastPathComponent
            guard stem != document.activeDateKey,
                  stem.range(of: dateRegex, options: .regularExpression) != nil,
                  let content = try? String(contentsOf: url, encoding: .utf8) else {
                continue
            }

            let parsed = MarkdownDocumentCodec.parse(
                content,
                fallbackDateKey: stem,
                referenceDate: nowProvider(),
                timeZone: activeTimeZone
            )
            let archive = DayArchive(
                dateKey: stem,
                fileURL: url,
                big3: parsed.big3Items,
                inbox: parsed.inbox
            )
            if !archive.isEmpty {
                loaded.append(archive)
            }
        }

        document.archives = loaded.sorted { $0.dateKey > $1.dateKey }
    }

    private func refreshMorningCarryoverIfNeeded() {
        guard settings.midnightResetEnabled,
              settings.handledCarryoverDateKey != document.activeDateKey else {
            document.pendingCarryover = nil
            return
        }

        guard let latestArchive = document.archives.first(where: { $0.dateKey < document.activeDateKey }) else {
            document.pendingCarryover = nil
            return
        }

        let unfinishedBig3 = latestArchive.big3.filter { !$0.isDone }
        let unfinishedTodos = latestArchive.inbox.filter { $0.kind == .todo && !$0.isDone }

        if !unfinishedBig3.isEmpty || !unfinishedTodos.isEmpty {
            document.pendingCarryover = MorningCarryover(
                fromDateKey: latestArchive.dateKey,
                unfinishedBig3: unfinishedBig3,
                unfinishedTodos: unfinishedTodos
            )
        } else {
            document.pendingCarryover = nil
        }
    }

    private func startDirectoryWatcher() {
        let dir = activeStorageDirectoryURL
        watcher.watch(directoryURL: dir) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.externalReloadTask?.cancel()
                self.externalReloadTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(160))
                    guard !Task.isCancelled else { return }
                    self?.reloadFromDisk(force: false)
                }
            }
        }
    }

    // MARK: - Persistence & Toast

    public func showMessage(_ text: String) {
        transientMessage = text
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.1))
            guard !Task.isCancelled else { return }
            self?.transientMessage = nil
        }
    }

    private func ensureStorageDirectoryExists() {
        try? FileManager.default.createDirectory(at: activeStorageDirectoryURL, withIntermediateDirectories: true)
    }

    private func writeActiveMarkdown() {
        ensureStorageDirectoryExists()
        let day = ParsedMarkdownDay(
            dateKey: document.activeDateKey,
            big3Items: document.big3Items,
            inbox: document.inbox,
            frontmatterBlock: document.frontmatterBlock,
            titleLine: document.titleLine,
            extraTrailingContent: document.extraTrailingContent
        )
        let markdown = MarkdownDocumentCodec.render(day, timeZone: activeTimeZone)
        let fileURL = activeMarkdownFileURL

        do {
            guard let data = markdown.data(using: .utf8) else { return }
            lastSyncedMarkdown = markdown
            try data.write(to: fileURL, options: .atomic)
            syncStatus = .ready(fileURL.lastPathComponent)
        } catch {
            syncStatus = .failed(error.localizedDescription)
        }
    }

    private func persistSettings() {
        do {
            try FileManager.default.createDirectory(at: settingsDirectoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try data.write(to: settingsFileURL, options: .atomic)
        } catch {
            // Non-fatal
        }
    }

    private static func loadSettings(from url: URL) -> AppSettings? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AppSettings.self, from: data)
    }
}
