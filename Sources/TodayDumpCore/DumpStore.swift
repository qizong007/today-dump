import Foundation
import Observation

public enum Big3PromoteResult: Equatable, Sendable {
    case promoted(slotIndex: Int)
    case full
    case notFound
}

@MainActor
@Observable
public final class DumpStore {
    public private(set) var document: DumpDocument
    public var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            persistSettings()
            if settings.storageMode != oldValue.storageMode || settings.storagePath != oldValue.storagePath {
                reconfigureStorageAndReload()
            } else if settings.midnightResetEnabled != oldValue.midnightResetEnabled {
                refreshMorningCarryoverIfNeeded()
            }
        }
    }
    public private(set) var syncStatus: StorageSyncStatus
    public private(set) var transientMessage: String?

    public let settingsDirectoryURL: URL
    private let settingsFileURL: URL
    private let calendar: Calendar
    private let nowProvider: () -> Date
    private let watcher = DirectoryChangeWatcher()

    private var lastSyncedMarkdown: String?
    private var messageTask: Task<Void, Never>?
    private var externalReloadTask: Task<Void, Never>?

    public static func defaultSettingsDirectoryURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("TodayDump", isDirectory: true)
    }

    public init(
        settingsDirectoryURL: URL = DumpStore.defaultSettingsDirectoryURL(),
        initialSettings: AppSettings? = nil,
        calendar: Calendar = .current,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.settingsDirectoryURL = settingsDirectoryURL
        self.settingsFileURL = settingsDirectoryURL.appendingPathComponent("settings.json")
        self.calendar = calendar
        self.nowProvider = nowProvider

        let resolvedSettings = initialSettings ?? Self.loadSettings(from: settingsFileURL) ?? AppSettings()
        self.settings = resolvedSettings

        let todayKey = DateKeyFormatter.dateKey(for: nowProvider(), calendar: calendar)
        self.document = DumpDocument(activeDateKey: todayKey)
        self.syncStatus = .ready(Self.activeFileURL(for: resolvedSettings, dateKey: todayKey).lastPathComponent)

        reconfigureStorageAndReload()
    }

    // MARK: - Active File Paths (Single Source of Truth)

    public var activeMarkdownFileURL: URL {
        Self.activeFileURL(for: settings, dateKey: document.activeDateKey)
    }

    public var activeStorageDirectoryURL: URL {
        switch settings.storageMode {
        case .dailyFolder:
            return URL(fileURLWithPath: settings.storagePath, isDirectory: true)
        case .singleFile:
            return URL(fileURLWithPath: settings.storagePath).deletingLastPathComponent()
        }
    }

    private static func activeFileURL(for settings: AppSettings, dateKey: String) -> URL {
        switch settings.storageMode {
        case .dailyFolder:
            return URL(fileURLWithPath: settings.storagePath, isDirectory: true)
                .appendingPathComponent("\(dateKey).md")
        case .singleFile:
            return URL(fileURLWithPath: settings.storagePath, isDirectory: false)
        }
    }

    // MARK: - Computed Helpers

    public var activeBig3Count: Int {
        document.big3Slots.compactMap { $0 }.count
    }

    public var completedBig3Count: Int {
        document.big3Slots.compactMap { $0 }.filter(\.isDone).count
    }

    public var hasEmptyBig3Slot: Bool {
        document.big3Slots.contains(where: { $0 == nil })
    }

    public var completedInboxTodoCount: Int {
        document.inbox.filter { $0.kind == .todo && $0.isDone }.count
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
    public func capture(_ rawText: String, forceTodo: Bool = false) -> InboxItem? {
        checkMidnightRollover()
        guard let parsed = CaptureParser.parse(rawText, forceTodo: forceTodo) else { return nil }
        let now = nowProvider()
        let item = InboxItem(
            kind: parsed.kind,
            text: parsed.text,
            isDone: parsed.isDone,
            createdAt: now,
            completedAt: parsed.isDone ? now : nil
        )
        document.inbox.insert(item, at: 0)
        writeActiveMarkdown()
        return item
    }

    public func toggleInboxTodo(_ id: UUID) {
        guard let index = document.inbox.firstIndex(where: { $0.id == id }) else { return }
        guard document.inbox[index].kind == .todo else { return }
        document.inbox[index].isDone.toggle()
        document.inbox[index].completedAt = document.inbox[index].isDone ? nowProvider() : nil
        writeActiveMarkdown()
    }

    public func convertNoteToTodo(_ id: UUID) {
        guard let index = document.inbox.firstIndex(where: { $0.id == id }) else { return }
        document.inbox[index].kind = .todo
        document.inbox[index].isDone = false
        document.inbox[index].completedAt = nil
        writeActiveMarkdown()
        showMessage("已转为待办")
    }

    public func convertTodoToNote(_ id: UUID) {
        guard let index = document.inbox.firstIndex(where: { $0.id == id }) else { return }
        document.inbox[index].kind = .note
        document.inbox[index].isDone = false
        document.inbox[index].completedAt = nil
        writeActiveMarkdown()
        showMessage("已转为闪念")
    }

    public func updateInboxText(_ id: UUID, text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let index = document.inbox.firstIndex(where: { $0.id == id }) else { return }
        document.inbox[index].text = cleaned
        writeActiveMarkdown()
    }

    public func deleteInboxItem(_ id: UUID) {
        document.inbox.removeAll { $0.id == id }
        writeActiveMarkdown()
    }

    @discardableResult
    public func clearCompletedInboxTodos() -> Int {
        let before = document.inbox.count
        document.inbox.removeAll { $0.kind == .todo && $0.isDone }
        let removed = before - document.inbox.count
        if removed > 0 {
            writeActiveMarkdown()
            showMessage("已清理 \(removed) 项已完成任务")
        }
        return removed
    }

    // MARK: - Big 3 Crown Actions

    @discardableResult
    public func setBig3Slot(_ index: Int, text: String) -> Bool {
        checkMidnightRollover()
        guard (0..<3).contains(index) else { return false }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }

        if var existing = document.big3Slots[index] {
            existing.text = cleaned
            document.big3Slots[index] = existing
        } else {
            document.big3Slots[index] = Big3Item(text: cleaned, isDone: false, createdAt: nowProvider())
        }
        writeActiveMarkdown()
        return true
    }

    public func toggleBig3Slot(_ index: Int) -> Bool {
        guard (0..<3).contains(index), var item = document.big3Slots[index] else { return false }
        item.isDone.toggle()
        item.completedAt = item.isDone ? nowProvider() : nil
        document.big3Slots[index] = item
        writeActiveMarkdown()
        return item.isDone
    }

    public func demoteBig3Slot(_ index: Int) {
        guard (0..<3).contains(index), let item = document.big3Slots[index] else { return }
        let demoted = InboxItem(
            kind: .todo,
            text: item.text,
            isDone: item.isDone,
            createdAt: item.createdAt,
            completedAt: item.completedAt
        )
        document.big3Slots[index] = nil
        document.inbox.insert(demoted, at: 0)
        writeActiveMarkdown()
        showMessage("已退回 Inbox")
    }

    public func clearBig3Slot(_ index: Int) {
        guard (0..<3).contains(index) else { return }
        document.big3Slots[index] = nil
        writeActiveMarkdown()
    }

    @discardableResult
    public func promoteInboxItemToBig3(_ id: UUID) -> Big3PromoteResult {
        guard let inboxIndex = document.inbox.firstIndex(where: { $0.id == id }) else {
            return .notFound
        }
        guard let emptySlotIndex = document.big3Slots.firstIndex(where: { $0 == nil }) else {
            showMessage("Big 3 已满 3 项，请先完成或降级一项")
            return .full
        }

        let item = document.inbox.remove(at: inboxIndex)
        document.big3Slots[emptySlotIndex] = Big3Item(
            text: item.text,
            isDone: item.kind == .todo ? item.isDone : false,
            createdAt: item.createdAt,
            completedAt: item.completedAt
        )
        writeActiveMarkdown()
        showMessage("已晋升为 Big 3 · 0\(emptySlotIndex + 1)")
        return .promoted(slotIndex: emptySlotIndex)
    }

    // MARK: - Midnight Rollover & Morning Whisper (Pure Markdown)

    @discardableResult
    public func checkMidnightRollover() -> Bool {
        let todayKey = DateKeyFormatter.dateKey(for: nowProvider(), calendar: calendar)
        guard todayKey != document.activeDateKey else { return false }

        document.activeDateKey = todayKey

        // Single-file mode keeps the single Markdown file intact without wiping it.
        guard settings.storageMode == .dailyFolder else {
            reloadFromDisk(force: true)
            return false
        }

        if settings.midnightResetEnabled {
            document.big3Slots = [nil, nil, nil]
            document.inbox = []
            document.frontmatterBlock = nil
            document.titleLine = nil
            document.extraTrailingContent = nil
            lastSyncedMarkdown = nil

            loadActiveFileFromDiskIfPresent()
            refreshArchivesFromFolder()
            refreshMorningCarryoverIfNeeded()
            syncStatus = .ready(activeMarkdownFileURL.lastPathComponent)
            return true
        } else {
            reloadFromDisk(force: true)
            return false
        }
    }

    public func acceptMorningCarryover() {
        guard let carryover = document.pendingCarryover else { return }

        for item in carryover.unfinishedBig3 {
            if let emptyIdx = document.big3Slots.firstIndex(where: { $0 == nil }) {
                document.big3Slots[emptyIdx] = Big3Item(
                    text: item.text,
                    isDone: false,
                    createdAt: nowProvider()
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
        showMessage("已结转 \(carryover.totalCount) 项到今日")
    }

    public func dismissMorningCarryover() {
        guard document.pendingCarryover != nil else { return }
        document.pendingCarryover = nil
        settings.handledCarryoverDateKey = document.activeDateKey
        showMessage("已轻装开启今天")
    }

    // MARK: - Storage Linking & Two-Way Reload

    public func setDailyFolder(path: String) {
        settings.storageMode = .dailyFolder
        settings.storagePath = path
    }

    public func setSingleMarkdownFile(path: String) {
        settings.storageMode = .singleFile
        settings.storagePath = path
    }

    public func reloadFromDisk(force: Bool = false) {
        let fileURL = activeMarkdownFileURL

        if settings.storageMode == .dailyFolder {
            refreshArchivesFromFolder()
        } else {
            document.archives = []
        }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            if force {
                document.big3Slots = [nil, nil, nil]
                document.inbox = []
                document.frontmatterBlock = nil
                document.titleLine = nil
                document.extraTrailingContent = nil
                lastSyncedMarkdown = nil
                syncStatus = .ready(fileURL.lastPathComponent)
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
                referenceDate: nowProvider()
            )
            document.big3Slots = parsed.big3Slots
            document.inbox = parsed.inbox
            document.frontmatterBlock = parsed.frontmatterBlock
            document.titleLine = parsed.titleLine
            document.extraTrailingContent = parsed.extraTrailingContent
            lastSyncedMarkdown = content

            syncStatus = force ? .ready(fileURL.lastPathComponent) : .reloadedFromDisk(nowProvider())
        } catch {
            syncStatus = .failed(error.localizedDescription)
        }
    }

    private func reconfigureStorageAndReload() {
        ensureStorageDirectoryExists()
        lastSyncedMarkdown = nil

        let todayKey = DateKeyFormatter.dateKey(for: nowProvider(), calendar: calendar)
        document.activeDateKey = todayKey
        document.big3Slots = [nil, nil, nil]
        document.inbox = []
        document.frontmatterBlock = nil
        document.titleLine = nil
        document.extraTrailingContent = nil

        loadActiveFileFromDiskIfPresent()
        if settings.storageMode == .dailyFolder {
            refreshArchivesFromFolder()
            refreshMorningCarryoverIfNeeded()
        } else {
            document.archives = []
            document.pendingCarryover = nil
        }

        syncStatus = .ready(activeMarkdownFileURL.lastPathComponent)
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
            referenceDate: nowProvider()
        )
        document.big3Slots = parsed.big3Slots
        document.inbox = parsed.inbox
        document.frontmatterBlock = parsed.frontmatterBlock
        document.titleLine = parsed.titleLine
        document.extraTrailingContent = parsed.extraTrailingContent
        lastSyncedMarkdown = content
    }

    private func refreshArchivesFromFolder() {
        guard settings.storageMode == .dailyFolder else {
            document.archives = []
            return
        }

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

            let parsed = MarkdownDocumentCodec.parse(content, fallbackDateKey: stem, referenceDate: nowProvider())
            let archive = DayArchive(
                dateKey: stem,
                fileURL: url,
                big3: parsed.big3Slots.compactMap { $0 },
                inbox: parsed.inbox
            )
            if !archive.isEmpty {
                loaded.append(archive)
            }
        }

        document.archives = loaded.sorted { $0.dateKey > $1.dateKey }
    }

    private func refreshMorningCarryoverIfNeeded() {
        guard settings.storageMode == .dailyFolder,
              settings.midnightResetEnabled,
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
            big3Slots: document.big3Slots,
            inbox: document.inbox,
            frontmatterBlock: document.frontmatterBlock,
            titleLine: document.titleLine,
            extraTrailingContent: document.extraTrailingContent
        )
        let markdown = MarkdownDocumentCodec.render(day)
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
