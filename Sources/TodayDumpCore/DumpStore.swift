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
            if settings.storageMode != oldValue.storageMode || settings.storagePath != oldValue.storagePath {
                reconfigureStorageAndReload()
            } else if settings.midnightResetEnabled != oldValue.midnightResetEnabled {
                refreshMorningCarryoverIfNeeded()
            }
        }
    }
    public private(set) var syncStatus: StorageSyncStatus
    public private(set) var detectedObsidianVault: DetectedObsidianVault?
    public private(set) var transientMessage: String?

    /// Invoked whenever Big 3 items or completion states change (used by menu bar status indicator).
    public var onBig3DidChange: (() -> Void)?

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
        document.big3Items.count
    }

    public var completedBig3Count: Int {
        document.big3Items.filter(\.isDone).count
    }

    public var canAddBig3: Bool {
        document.big3Items.count < 3
    }

    /// Previous day's Big 3 candidates available to fill today when today's Big 3 is empty.
    public var previousDayBig3Candidates: [Big3Item] {
        guard let latest = document.archives.first(where: { $0.dateKey < document.activeDateKey && !$0.big3.isEmpty }) else {
            return []
        }
        let unfinished = latest.big3.filter { !$0.isDone }
        return unfinished.isEmpty ? latest.big3 : unfinished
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
    public func capture(_ rawText: String, forceTodo: Bool = true) -> InboxItem? {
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

    // MARK: - Big 3 Crown Actions (Dynamic 1...3, Draggable, Pinnable)

    @discardableResult
    public func addBig3(text: String, sourceKind: InboxKind = .todo) -> Bool {
        checkMidnightRollover()
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, document.big3Items.count < 3 else {
            if document.big3Items.count >= 3 {
                showMessage("Big 3 最多 3 项，请先完成或降级一项")
            }
            return false
        }
        document.big3Items.append(
            Big3Item(text: cleaned, isDone: false, sourceKind: sourceKind, createdAt: nowProvider())
        )
        writeActiveMarkdown()
        onBig3DidChange?()
        return true
    }

    public func updateBig3(id: UUID, text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let index = document.big3Items.firstIndex(where: { $0.id == id }) else { return }
        document.big3Items[index].text = cleaned
        writeActiveMarkdown()
    }

    @discardableResult
    public func toggleBig3(id: UUID) -> Bool {
        guard let index = document.big3Items.firstIndex(where: { $0.id == id }) else { return false }
        document.big3Items[index].isDone.toggle()
        document.big3Items[index].completedAt = document.big3Items[index].isDone ? nowProvider() : nil
        writeActiveMarkdown()
        onBig3DidChange?()
        return document.big3Items[index].isDone
    }

    @discardableResult
    public func toggleBig3(at index: Int) -> Bool {
        guard document.big3Items.indices.contains(index) else { return false }
        return toggleBig3(id: document.big3Items[index].id)
    }

    public func moveBig3(fromID sourceID: UUID, toID destinationID: UUID) {
        guard sourceID != destinationID,
              let fromIndex = document.big3Items.firstIndex(where: { $0.id == sourceID }),
              let toIndex = document.big3Items.firstIndex(where: { $0.id == destinationID }) else {
            return
        }
        let moved = document.big3Items.remove(at: fromIndex)
        document.big3Items.insert(moved, at: toIndex)
        writeActiveMarkdown()
        onBig3DidChange?()
    }

    public func unpinBig3ToInbox(id: UUID) {
        guard let index = document.big3Items.firstIndex(where: { $0.id == id }) else { return }
        let item = document.big3Items.remove(at: index)
        let returned = InboxItem(
            kind: item.sourceKind,
            text: item.text,
            isDone: item.sourceKind == .todo ? item.isDone : false,
            createdAt: item.createdAt,
            completedAt: item.completedAt
        )
        document.inbox.insert(returned, at: 0)
        writeActiveMarkdown()
        onBig3DidChange?()
        showMessage("已取消置顶并退回 Inbox")
    }

    public func removeBig3(id: UUID) {
        document.big3Items.removeAll { $0.id == id }
        writeActiveMarkdown()
        onBig3DidChange?()
    }

    /// Pins any Todo or Note from Inbox directly into Big 3 (max 3).
    @discardableResult
    public func pinInboxItemToBig3(_ id: UUID) -> Big3PinResult {
        guard let inboxIndex = document.inbox.firstIndex(where: { $0.id == id }) else {
            return .notFound
        }
        guard document.big3Items.count < 3 else {
            showMessage("Big 3 已满 3 项，请先完成或退回一项")
            return .full
        }

        let item = document.inbox.remove(at: inboxIndex)
        document.big3Items.append(
            Big3Item(
                text: item.text,
                isDone: item.kind == .todo ? item.isDone : false,
                sourceKind: item.kind,
                createdAt: item.createdAt,
                completedAt: item.completedAt
            )
        )
        let newIndex = document.big3Items.count - 1
        writeActiveMarkdown()
        onBig3DidChange?()
        showMessage("已 Pin 到 Big 3 · 0\(newIndex + 1)")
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
            showMessage("已沿用昨天的 \(added) 项 Big 3")
        }
        return added
    }

    // MARK: - Midnight Rollover & Morning Whisper (Pure Markdown)

    @discardableResult
    public func checkMidnightRollover() -> Bool {
        let todayKey = DateKeyFormatter.dateKey(for: nowProvider(), calendar: calendar)
        guard todayKey != document.activeDateKey else { return false }

        document.activeDateKey = todayKey

        guard settings.storageMode == .dailyFolder else {
            reloadFromDisk(force: true)
            return false
        }

        if settings.midnightResetEnabled {
            document.big3Items = []
            document.inbox = []
            document.frontmatterBlock = nil
            document.titleLine = nil
            document.extraTrailingContent = nil
            lastSyncedMarkdown = nil

            loadActiveFileFromDiskIfPresent()
            refreshArchivesFromFolder()
            refreshMorningCarryoverIfNeeded()
            syncStatus = .ready(activeMarkdownFileURL.lastPathComponent)
            onBig3DidChange?()
            return true
        } else {
            reloadFromDisk(force: true)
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
        showMessage("已结转 \(carryover.totalCount) 项到今日")
    }

    public func dismissMorningCarryover() {
        guard document.pendingCarryover != nil else { return }
        document.pendingCarryover = nil
        settings.handledCarryoverDateKey = document.activeDateKey
        showMessage("已轻装开启今天")
    }

    // MARK: - Storage Linking, Folder Migration & Two-Way Reload

    /// Lists existing `.md` files managed in the current folder so the UI can ask whether to bring them along.
    public func markdownFilesInCurrentFolder() -> [URL] {
        guard settings.storageMode == .dailyFolder else { return [] }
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

        guard destURL.path != currentURL.path || settings.storageMode != .dailyFolder else {
            return FolderMigrationReport(movedCount: 0, skippedCount: 0)
        }

        var moved = 0
        var skipped = 0

        if migrateFiles && settings.storageMode == .dailyFolder {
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
                    // Fallback copy + remove across volumes
                    if (try? fm.copyItem(at: sourceURL, to: targetURL)) != nil {
                        try? fm.removeItem(at: sourceURL)
                        moved += 1
                    } else {
                        skipped += 1
                    }
                }
            }
        }

        settings.storageMode = .dailyFolder
        settings.storagePath = destURL.path

        if migrateFiles {
            if moved > 0 && skipped > 0 {
                showMessage("已迁移 \(moved) 份笔记（跳过 \(skipped) 份同名文件）")
            } else if moved > 0 {
                showMessage("已将 \(moved) 份笔记迁移到新目录")
            }
        }

        return FolderMigrationReport(movedCount: moved, skippedCount: skipped)
    }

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
                document.big3Items = []
                document.inbox = []
                document.frontmatterBlock = nil
                document.titleLine = nil
                document.extraTrailingContent = nil
                lastSyncedMarkdown = nil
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
                referenceDate: nowProvider()
            )
            document.big3Items = parsed.big3Items
            document.inbox = parsed.inbox
            document.frontmatterBlock = parsed.frontmatterBlock
            document.titleLine = parsed.titleLine
            document.extraTrailingContent = parsed.extraTrailingContent
            lastSyncedMarkdown = content

            syncStatus = force ? .ready(fileURL.lastPathComponent) : .reloadedFromDisk(nowProvider())
            onBig3DidChange?()
        } catch {
            syncStatus = .failed(error.localizedDescription)
        }
    }

    private func reconfigureStorageAndReload() {
        ensureStorageDirectoryExists()
        lastSyncedMarkdown = nil
        detectedObsidianVault = ObsidianVaultDetector.detectVault(containing: settings.storagePath)

        let todayKey = DateKeyFormatter.dateKey(for: nowProvider(), calendar: calendar)
        document.activeDateKey = todayKey
        document.big3Items = []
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
            referenceDate: nowProvider()
        )
        document.big3Items = parsed.big3Items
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
            big3Items: document.big3Items,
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
