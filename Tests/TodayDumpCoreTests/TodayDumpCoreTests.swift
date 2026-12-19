import Foundation
import Testing
@testable import TodayDumpCore

@Suite("Localization (L10n)")
struct LocalizationTests {
    @Test("Detects Simplified Chinese, Traditional Chinese, and English cleanly")
    func detectsSystemLanguages() {
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["zh-Hans-CN"]) == .zhHans)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["zh-Hant-TW"]) == .zhHant)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["zh-HK"]) == .zhHant)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["en-US"]) == .en)
        #expect(AppLanguage.detectSystemLanguage(preferredLanguages: ["ja-JP"]) == .en)
    }

    @Test("Provides distinct localized copy while preserving Today brand mark")
    func preservesTodayBrand() {
        let hans = L10n(.zhHans)
        let hant = L10n(.zhHant)
        let en = L10n(.en)

        #expect(hans.backToToday.contains("Today"))
        #expect(hant.backToToday.contains("Today"))
        #expect(en.backToToday.contains("Today"))

        #expect(hans.sectionGeneral == "通用")
        #expect(hant.sectionGeneral == "一般")
        #expect(en.sectionGeneral == "General")
    }
}

@Suite("CaptureParser")
struct CaptureParserTests {
    @Test("Plain text becomes a Quick Note when forceTodo is false")
    func plainTextIsNote() {
        let parsed = CaptureParser.parse("好的设计是做减法", forceTodo: false)
        #expect(parsed == ParsedCapture(kind: .note, text: "好的设计是做减法", isDone: false))
    }

    @Test("Todo prefixes automatically produce Todo items")
    func todoPrefixes() {
        #expect(CaptureParser.parse("[] 写完单测") == ParsedCapture(kind: .todo, text: "写完单测", isDone: false))
        #expect(CaptureParser.parse("[ ] 买咖啡豆") == ParsedCapture(kind: .todo, text: "买咖啡豆", isDone: false))
        #expect(CaptureParser.parse("[x] 已完成项") == ParsedCapture(kind: .todo, text: "已完成项", isDone: true))
        #expect(CaptureParser.parse("- [ ] 发版检查") == ParsedCapture(kind: .todo, text: "发版检查", isDone: false))
        #expect(CaptureParser.parse("- 回邮件") == ParsedCapture(kind: .todo, text: "回邮件", isDone: false))
        #expect(CaptureParser.parse("todo: 约牙医") == ParsedCapture(kind: .todo, text: "约牙医", isDone: false))
        #expect(CaptureParser.parse("/todo 整理桌面") == ParsedCapture(kind: .todo, text: "整理桌面", isDone: false))
    }

    @Test("Force todo flag converts plain text into Todo")
    func forceTodoMode() {
        let parsed = CaptureParser.parse("提交代码", forceTodo: true)
        #expect(parsed == ParsedCapture(kind: .todo, text: "提交代码", isDone: false))
    }

    @Test("Empty or prefix-only input returns nil")
    func rejectsEmpty() {
        #expect(CaptureParser.parse("   \n  ") == nil)
        #expect(CaptureParser.parse("[]   ") == nil)
        #expect(CaptureParser.parse("-   ") == nil)
    }
}

@Suite("ObsidianVaultDetector")
struct ObsidianVaultDetectorTests {
    @Test("Detects enclosing .obsidian Vault for nested folders and single .md files")
    func detectsParentVault() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vault-detect-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let vaultRoot = root.appendingPathComponent("MySecondBrain", isDirectory: true)
        let obsidianDir = vaultRoot.appendingPathComponent(".obsidian", isDirectory: true)
        let nestedDir = vaultRoot.appendingPathComponent("Daily/2026/Dump", isDirectory: true)
        try FileManager.default.createDirectory(at: obsidianDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)

        let detectedFromFolder = ObsidianVaultDetector.detectVault(containing: nestedDir.path)
        #expect(detectedFromFolder?.vaultName == "MySecondBrain")

        let mdFile = nestedDir.appendingPathComponent("Inbox.md")
        try "# Inbox".write(to: mdFile, atomically: true, encoding: .utf8)
        let detectedFromFile = ObsidianVaultDetector.detectVault(containing: mdFile.path)
        #expect(detectedFromFile?.vaultName == "MySecondBrain")

        let plainFolder = root.appendingPathComponent("PlainNotes", isDirectory: true)
        try FileManager.default.createDirectory(at: plainFolder, withIntermediateDirectories: true)
        #expect(ObsidianVaultDetector.detectVault(containing: plainFolder.path) == nil)
    }
}

@Suite("MarkdownDocumentCodec")
struct MarkdownDocumentCodecTests {
    @Test("Round-trips Big 3, Tasks, multi-line Notes while preserving custom frontmatter and extra sections")
    func preservesCustomSections() {
        let existingNote = """
        ---
        date: 2026-12-14
        tags: [daily, inbox]
        ---

        # 我的每日收集箱

        ## Big 3
        - [x] 打磨展开动画
        - [ ] 完成 Markdown 双向同步

        ## Tasks
        - [ ] 检查快捷键冲突 `11:20`

        ## Notes
        - `09:30` 只保留一份纯 Markdown
          支持外部编辑器直接编辑

        ## Journal
        今天想明白了一件事：[[少即是多]]。
        """

        let parsed = MarkdownDocumentCodec.parse(existingNote, fallbackDateKey: "2026-12-14")
        #expect(parsed.dateKey == "2026-12-14")
        #expect(parsed.big3Items.count == 2)
        #expect(parsed.big3Items[0].text == "打磨展开动画")
        #expect(parsed.big3Items[0].isDone == true)
        #expect(parsed.big3Items[1].text == "完成 Markdown 双向同步")

        let tasks = parsed.inbox.filter { $0.kind == .todo }
        let notes = parsed.inbox.filter { $0.kind == .note }
        #expect(tasks.count == 1)
        #expect(tasks[0].text == "检查快捷键冲突")
        #expect(notes.count == 1)
        #expect(notes[0].text == "只保留一份纯 Markdown\n支持外部编辑器直接编辑")
        #expect(parsed.extraTrailingContent?.contains("## Journal") == true)
        #expect(parsed.extraTrailingContent?.contains("[[少即是多]]") == true)

        let rendered = MarkdownDocumentCodec.render(parsed)
        #expect(rendered.contains("tags: [daily, inbox]"))
        #expect(rendered.contains("# 我的每日收集箱"))
        #expect(rendered.contains("## Journal"))
        #expect(rendered.contains("[[少即是多]]"))
    }
}

@Suite("DumpStore (Pure Markdown Single Source)")
@MainActor
struct DumpStoreTests {
    private func makeTempPair() throws -> (settingsDir: URL, notesDir: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("today-dump-tests-\(UUID().uuidString)", isDirectory: true)
        let settingsDir = root.appendingPathComponent("settings", isDirectory: true)
        let notesDir = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: settingsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        return (settingsDir, notesDir)
    }

    @Test("Big 3 is dynamic (1...3), supports drag reorder and pinning both Todo & Note")
    func big3DynamicReorderAndPinning() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        let settings = AppSettings(storagePath: notesDir.path)
        let store = DumpStore(settingsDirectoryURL: settingsDir, initialSettings: settings)

        #expect(store.addBig3(text: "第一件大事"))
        #expect(store.activeBig3Count == 1)

        // Default capture is Todo; forceTodo: false creates Note
        let todoItem = try #require(store.capture("第二件待办"))
        #expect(todoItem.kind == .todo)
        let noteItem = try #require(store.capture("一条重要闪念", forceTodo: false))
        #expect(noteItem.kind == .note)
        let fourthItem = try #require(store.capture("第四项不能挤进去"))

        #expect(store.pinInboxItemToBig3(todoItem.id) == .pinned(index: 1))
        #expect(store.pinInboxItemToBig3(noteItem.id) == .pinned(index: 2))
        #expect(store.activeBig3Count == 3)
        #expect(store.pinInboxItemToBig3(fourthItem.id) == .full)

        // Drag-reorder item 2 to position 0
        let lastID = store.document.big3Items[2].id
        let firstID = store.document.big3Items[0].id
        store.moveBig3(fromID: lastID, toID: firstID)
        #expect(store.document.big3Items[0].text == "一条重要闪念")

        // Unpinning returns the pinned Note back to Inbox as a Note
        store.unpinBig3ToInbox(id: lastID)
        #expect(store.activeBig3Count == 2)
        #expect(store.document.inbox.first?.text == "一条重要闪念")
        #expect(store.document.inbox.first?.kind == .note)
    }

    @Test("Writes ONLY a single Markdown file and supports two-way reload from external edits")
    func singleMarkdownSourceAndTwoWaySync() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let fixedDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12, minute: 0))!

        let settings = AppSettings(storagePath: notesDir.path)
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: settings,
            calendar: cal,
            nowProvider: { fixedDate }
        )

        store.addBig3(text: "发布 Today Dump")
        store.capture("极简不是简陋", forceTodo: false)
        store.capture("推送到 GitHub")

        #expect(!FileManager.default.fileExists(atPath: settingsDir.appendingPathComponent("store.json").path))
        let mdURL = notesDir.appendingPathComponent("2026-12-14.md")
        #expect(FileManager.default.fileExists(atPath: mdURL.path))

        let editedExternally = """
        ---
        date: 2026-12-14
        type: today-dump
        ---

        # Today Dump · 2026-12-14

        ## Big 3
        - [x] 发布 Today Dump

        ## Tasks
        - [ ] 推送到 GitHub `12:00`
        - [ ] 外部编辑器新增任务 `12:30`

        ## Notes
        - `12:00` 极简不是简陋
        """
        try editedExternally.write(to: mdURL, atomically: true, encoding: .utf8)

        store.reloadFromDisk(force: false)
        #expect(store.document.big3Items[0].isDone == true)
        #expect(store.document.inbox.contains(where: { $0.text == "外部编辑器新增任务" && $0.kind == .todo }))
    }

    @Test("Completed todos can be hidden from the Inbox without being deleted")
    func hidingCompletedInboxTodos() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        let store = DumpStore(settingsDirectoryURL: settingsDir, initialSettings: AppSettings(storagePath: notesDir.path))
        let done = try #require(store.capture("已完成的待办"))
        store.capture("还没做的待办")
        store.capture("一条闪念", forceTodo: false)
        store.toggleInboxTodo(done.id)

        #expect(store.completedInboxTodoCount == 1)
        #expect(store.filteredInbox(.all, hidingCompleted: false).count == 3)
        #expect(store.filteredInbox(.all, hidingCompleted: true).map(\.text) == ["还没做的待办", "一条闪念"])
        #expect(store.filteredInbox(.todo, hidingCompleted: true).map(\.text) == ["还没做的待办"])
        #expect(store.filteredInbox(.todo, hidingCompleted: true, keeping: [done.id]).count == 2)
        // Hiding never removes anything from the document
        #expect(store.document.inbox.count == 3)
    }

    @Test("Midnight rollover supports filling empty Big 3 directly from yesterday")
    func midnightRolloverAndFillFromYesterday() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 15, minute: 0))!
        let day2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 8, minute: 30))!

        var currentNow = day1
        let settings = AppSettings(storagePath: notesDir.path)
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: settings,
            calendar: cal,
            nowProvider: { currentNow }
        )

        store.addBig3(text: "已完成的大事")
        _ = store.toggleBig3(at: 0)
        store.addBig3(text: "未完成的大事")
        store.capture("昨天的闪念", forceTodo: false)
        store.capture("昨天未完成的待办")

        // Advance to next day
        currentNow = day2
        #expect(store.checkMidnightRollover() == true)
        #expect(store.document.activeDateKey == "2026-12-15")
        #expect(store.activeBig3Count == 0)
        #expect(store.previousDayBig3Candidates.map(\.text) == ["未完成的大事"])

        // Fill empty Big 3 directly from yesterday
        let filled = store.fillBig3FromPreviousDay()
        #expect(filled == 1)
        #expect(store.document.big3Items.map(\.text) == ["未完成的大事"])
        #expect(FileManager.default.fileExists(atPath: notesDir.appendingPathComponent("2026-12-15.md").path))
    }

    @Test("A day whose Big 3 were all completed offers nothing to reuse the next morning")
    func noReuseWhenYesterdayBig3AllDone() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var currentNow = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 15, minute: 0))!
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: AppSettings(storagePath: notesDir.path),
            calendar: cal,
            nowProvider: { currentNow }
        )

        store.addBig3(text: "做完了一")
        store.addBig3(text: "做完了二")
        _ = store.toggleBig3(at: 0)
        _ = store.toggleBig3(at: 1)

        currentNow = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 8, minute: 30))!
        #expect(store.checkMidnightRollover() == true)
        #expect(store.previousDayBig3Candidates.isEmpty)
        #expect(store.fillBig3FromPreviousDay() == 0)
        #expect(store.document.pendingCarryover == nil)
    }

    @Test("Switching folder migrates existing daily Markdown notes without overwriting collisions")
    func folderMigrationSafety() throws {
        let (settingsDir, oldDir) = try makeTempPair()
        let newDir = oldDir.deletingLastPathComponent().appendingPathComponent("new-notes", isDirectory: true)
        try FileManager.default.createDirectory(at: newDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12, minute: 0))!

        // Pre-existing note in target folder to verify collision preservation
        let collidingFile = newDir.appendingPathComponent("2026-12-13.md")
        try "# Keep Me".write(to: collidingFile, atomically: true, encoding: .utf8)

        // Old folder has both 2026-12-13.md (collision) and 2026-12-14.md (active)
        try "# Old Dec 13".write(to: oldDir.appendingPathComponent("2026-12-13.md"), atomically: true, encoding: .utf8)

        let settings = AppSettings(storagePath: oldDir.path)
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: settings,
            calendar: cal,
            nowProvider: { day }
        )
        store.addBig3(text: "带我去新目录")

        #expect(store.markdownFilesInCurrentFolder().count == 2)
        let report = store.switchDailyFolder(to: newDir.path, migrateFiles: true)
        #expect(report == FolderMigrationReport(movedCount: 1, skippedCount: 1))

        // Active Dec 14 note moved and reloaded in new directory
        #expect(FileManager.default.fileExists(atPath: newDir.appendingPathComponent("2026-12-14.md").path))
        #expect(!FileManager.default.fileExists(atPath: oldDir.appendingPathComponent("2026-12-14.md").path))
        #expect(store.document.big3Items.first?.text == "带我去新目录")

        // Colliding Dec 13 file in destination was preserved intact
        #expect(try String(contentsOf: collidingFile, encoding: .utf8) == "# Keep Me")
    }

    @Test("Switching timezone recalculates today's dateKey and timestamps accurately (US vs China)")
    func timeZoneSwitching() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        // 2026-12-14 20:00 UTC == 2026-12-14 15:00 in America/New_York == 2026-12-15 04:00 in Asia/Shanghai
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let instant = utc.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 20, minute: 0))!

        let settings = AppSettings(
            timeZoneIdentifier: "America/New_York",
            storagePath: notesDir.path
        )
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: settings,
            nowProvider: { instant }
        )
        #expect(store.document.activeDateKey == "2026-12-14")
        store.addBig3(text: "美东时间记录的任务")

        // Switch timezone to China Standard Time (Asia/Shanghai)
        store.settings.timeZoneIdentifier = "Asia/Shanghai"
        #expect(store.document.activeDateKey == "2026-12-15")
        #expect(store.document.archives.map(\.dateKey) == ["2026-12-14"])

        // Capturing in Asia/Shanghai writes 04:00 timestamp into 2026-12-15.md
        store.capture("北京时间新任务")
        let shanghaiFile = try String(contentsOf: notesDir.appendingPathComponent("2026-12-15.md"), encoding: .utf8)
        #expect(shanghaiFile.contains("`04:00`"))
    }

    @Test("Cherry-picks individual items from a past day archive into today without mutating past day")
    func cherryPickArchiveItemsToToday() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        let pastMD = """
        ---
        date: 2026-12-14
        type: today-dump
        ---

        # Today Dump · 2026-12-14

        ## Big 3
        - [x] 昨天的核心目标

        ## Tasks
        - [ ] 昨天没做完的小任务 `14:20`

        ## Notes
        - `16:10` 昨天的一条好想法
        """
        let pastURL = notesDir.appendingPathComponent("2026-12-14.md")
        try pastMD.write(to: pastURL, atomically: true, encoding: .utf8)

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9, minute: 0))!

        let settings = AppSettings(timeZoneIdentifier: "UTC", storagePath: notesDir.path)
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: settings,
            nowProvider: { today }
        )

        let archive = try #require(store.document.archives.first(where: { $0.dateKey == "2026-12-14" }))
        let pastBig3 = try #require(archive.big3.first)
        let pastTask = try #require(archive.inbox.first(where: { $0.kind == .todo }))
        let pastNote = try #require(archive.inbox.first(where: { $0.kind == .note }))

        #expect(store.syncArchivedBig3ToToday(pastBig3, preferBig3: true))
        #expect(store.syncArchivedInboxItemToToday(pastTask, toBig3: false))
        #expect(store.syncArchivedInboxItemToToday(pastNote, toBig3: false))

        #expect(store.document.big3Items.map(\.text) == ["昨天的核心目标"])
        #expect(store.document.big3Items.first?.isDone == false)
        #expect(store.document.inbox.contains(where: { $0.text == "昨天没做完的小任务" && $0.kind == .todo }))
        #expect(store.document.inbox.contains(where: { $0.text == "昨天的一条好想法" && $0.kind == .note }))

        // Original past day file remains untouched
        #expect(try String(contentsOf: pastURL, encoding: .utf8) == pastMD)
    }

    @Test("Big 3 Warm Gold focus is exclusive, persists cleanly, and clears on completion")
    func big3FocusExclusiveState() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 0))!

        let settings = AppSettings(timeZoneIdentifier: "UTC", storagePath: notesDir.path)
        let store = DumpStore(settingsDirectoryURL: settingsDir, initialSettings: settings, nowProvider: { today })
        store.addBig3(text: "打磨拟物图标")
        store.addBig3(text: "写发布文档")

        let firstID = store.document.big3Items[0].id
        let secondID = store.document.big3Items[1].id

        // Focusing first lights it up
        #expect(store.toggleBig3Focus(id: firstID) == true)
        #expect(store.document.big3Items[0].isFocused == true)
        #expect(store.document.big3Items[1].isFocused == false)

        // Focusing second automatically moves focus exclusively to second
        #expect(store.toggleBig3Focus(id: secondID) == true)
        #expect(store.document.big3Items[0].isFocused == false)
        #expect(store.document.big3Items[1].isFocused == true)

        // Reloading from disk preserves focus cleanly without polluting Markdown
        store.reloadFromDisk(force: true)
        #expect(store.document.big3Items[1].isFocused == true)

        // Completing focused item turns off amber focus and turns on green completion
        let currentSecondID = store.document.big3Items[1].id
        #expect(store.toggleBig3(id: currentSecondID) == true)
        #expect(store.document.big3Items[1].isDone == true)
        #expect(store.document.big3Items[1].isFocused == false)
    }

    @Test("Formats collapsed focus preview with configurable max chars and ellipsis")
    func focusPreviewFormatting() {
        #expect(DumpStore.formatFocusPreview("成就系统设计", maxChars: 6, appendEllipsis: true) == "成就系统设计")
        #expect(DumpStore.formatFocusPreview("成就系统设计方案评审", maxChars: 6, appendEllipsis: true) == "成就系统设计…")
        #expect(DumpStore.formatFocusPreview("成就系统设计方案评审", maxChars: 4, appendEllipsis: false) == "成就系统")
        #expect(DumpStore.formatFocusPreview("Launch keynote", maxChars: 6, appendEllipsis: true) == "Launch…")
    }

    @Test("Inbox todos and notes support editing text and drag-reordering persisted to Markdown")
    func inboxEditAndReorder() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 0))!

        let settings = AppSettings(timeZoneIdentifier: "UTC", storagePath: notesDir.path)
        let store = DumpStore(settingsDirectoryURL: settingsDir, initialSettings: settings, nowProvider: { today })

        let t1 = try #require(store.capture("任务一"))
        let t2 = try #require(store.capture("任务二"))
        let n1 = try #require(store.capture("闪念一", forceTodo: false))

        // Appended in chronological order (newest at the bottom)
        #expect(store.document.inbox.map(\.text) == ["任务一", "任务二", "闪念一"])

        // Locked kind strictly enforces Todo in Tasks tab and Note in Notes tab (even with todo prefixes)
        let lockedNote = try #require(store.capture("- 看起来像待办但必须在闪念里", forceTodo: true, lockedKind: .note))
        #expect(lockedNote.kind == .note)
        #expect(lockedNote.text == "- 看起来像待办但必须在闪念里")
        let lockedTodo = try #require(store.capture("纯文本但在待办分类下", forceTodo: false, lockedKind: .todo))
        #expect(lockedTodo.kind == .todo)
        #expect(store.document.inbox.last?.id == lockedTodo.id)

        // Edit text inline
        store.updateInboxText(t1.id, text: "任务一（已修改）")
        store.updateInboxText(n1.id, text: "闪念一（补充细节）")

        // Move t2 before t1 (chronologically [t1, t2, ...])
        store.moveInboxItem(fromID: t2.id, toID: t1.id)

        let todoTexts = store.document.inbox.filter { $0.kind == .todo }.map(\.text)
        #expect(todoTexts == ["任务二", "任务一（已修改）", "纯文本但在待办分类下"])

        // Verify persisted order in Markdown
        let md = try String(contentsOf: notesDir.appendingPathComponent("2026-12-15.md"), encoding: .utf8)
        let r2 = try #require(md.range(of: "任务二"))
        let r1 = try #require(md.range(of: "任务一（已修改）"))
        #expect(r2.lowerBound < r1.lowerBound)
        #expect(md.contains("闪念一（补充细节）"))
    }
}

@Suite("Reminders")
struct ReminderTests {
    @Test("Parses flexible manual reminder time inputs and rejects invalid values")
    func parsesManualInputs() {
        #expect(ReminderTime.parseInput("10:00") == ReminderTime(hour: 10, minute: 0))
        #expect(ReminderTime.parseInput("9:30") == ReminderTime(hour: 9, minute: 30))
        #expect(ReminderTime.parseInput("10：05") == ReminderTime(hour: 10, minute: 5))
        #expect(ReminderTime.parseInput("@14:20") == ReminderTime(hour: 14, minute: 20))
        #expect(ReminderTime.parseInput("1000") == ReminderTime(hour: 10, minute: 0))
        #expect(ReminderTime.parseInput("930") == ReminderTime(hour: 9, minute: 30))
        #expect(ReminderTime.parseInput("10") == ReminderTime(hour: 10, minute: 0))
        #expect(ReminderTime.parseInput("10点") == ReminderTime(hour: 10, minute: 0))
        #expect(ReminderTime.parseInput("10点半") == ReminderTime(hour: 10, minute: 30))
        #expect(ReminderTime.parseInput("10点30分") == ReminderTime(hour: 10, minute: 30))

        #expect(ReminderTime.parseInput("25:00") == nil)
        #expect(ReminderTime.parseInput("10:60") == nil)
        #expect(ReminderTime.parseInput("abc") == nil)
        #expect(ReminderTime.parseInput("") == nil)
    }

    @Test("Extracts inline @HH:mm tokens while ignoring emails and invalid tokens")
    func extractsInlineAtTokens() {
        let a = ReminderTime.extractAtToken(from: "开周会 @10:00")
        #expect(a.text == "开周会")
        #expect(a.reminder == ReminderTime(hour: 10, minute: 0))

        let b = ReminderTime.extractAtToken(from: "开周会@9:30")
        #expect(b.text == "开周会")
        #expect(b.reminder == ReminderTime(hour: 9, minute: 30))

        let c = ReminderTime.extractAtToken(from: "@14:05 产品评审")
        #expect(c.text == "产品评审")
        #expect(c.reminder == ReminderTime(hour: 14, minute: 5))

        let d = ReminderTime.extractAtToken(from: "提交日报 @18")
        #expect(d.text == "提交日报")
        #expect(d.reminder == ReminderTime(hour: 18, minute: 0))

        let email = ReminderTime.extractAtToken(from: "发邮件给 alice@12.com")
        #expect(email.text == "发邮件给 alice@12.com")
        #expect(email.reminder == nil)

        let invalidMin = ReminderTime.extractAtToken(from: "检查 @10:99")
        #expect(invalidMin.reminder == nil)

        let invalidNum = ReminderTime.extractAtToken(from: "编号 @100")
        #expect(invalidNum.reminder == nil)
    }

    @Test("CaptureParser extracts @time for Todos only, leaving Notes literal")
    func captureParserTodoOnly() {
        let todo = CaptureParser.parse("开周会 @10:00", forceTodo: true)
        #expect(todo == ParsedCapture(kind: .todo, text: "开周会", isDone: false, reminderTime: ReminderTime(hour: 10, minute: 0)))

        let prefixedTodo = CaptureParser.parse("[] 约牙医 @15:30", forceTodo: false)
        #expect(prefixedTodo == ParsedCapture(kind: .todo, text: "约牙医", isDone: false, reminderTime: ReminderTime(hour: 15, minute: 30)))

        let note = CaptureParser.parse("记录一下 @10:00 的灵感", forceTodo: false)
        #expect(note == ParsedCapture(kind: .note, text: "记录一下 @10:00 的灵感", isDone: false, reminderTime: nil))
    }

    @Test("MarkdownDocumentCodec round-trips @HH:mm reminders on Big 3 and Tasks")
    func markdownRoundTrip() throws {
        let md = """
        ---
        date: 2026-12-15
        type: today-dump
        ---

        # Today Dump · 2026-12-15

        ## Big 3
        - [ ] 完成发布评审 @10:00
        - [ ] 普通大事

        ## Tasks
        - [ ] 给客户回电话 @14:30 `09:15`
        - [ ] 外部顺序兼容 `09:20` @16:00

        ## Notes
        - `09:25` 闪念里的 @10:00 保持原样
        """

        let tz = TimeZone(secondsFromGMT: 0)!
        let parsed = MarkdownDocumentCodec.parse(md, fallbackDateKey: "2026-12-15", timeZone: tz)

        #expect(parsed.big3Items.count == 2)
        #expect(parsed.big3Items[0].text == "完成发布评审")
        #expect(parsed.big3Items[0].reminderTime == ReminderTime(hour: 10, minute: 0))
        #expect(parsed.big3Items[1].reminderTime == nil)

        let tasks = parsed.inbox.filter { $0.kind == .todo }
        #expect(tasks.count == 2)
        #expect(tasks[0].text == "给客户回电话")
        #expect(tasks[0].reminderTime == ReminderTime(hour: 14, minute: 30))
        #expect(DateKeyFormatter.timeString(for: tasks[0].createdAt, timeZone: tz) == "09:15")
        #expect(tasks[1].text == "外部顺序兼容")
        #expect(tasks[1].reminderTime == ReminderTime(hour: 16, minute: 0))
        #expect(DateKeyFormatter.timeString(for: tasks[1].createdAt, timeZone: tz) == "09:20")

        let notes = parsed.inbox.filter { $0.kind == .note }
        #expect(notes.count == 1)
        #expect(notes[0].text == "闪念里的 @10:00 保持原样")
        #expect(notes[0].reminderTime == nil)

        let rendered = MarkdownDocumentCodec.render(parsed, timeZone: tz)
        #expect(rendered.contains("- [ ] 完成发布评审 @10:00"))
        #expect(rendered.contains("- [ ] 给客户回电话 @14:30 `09:15`"))
        #expect(rendered.contains("- [ ] 外部顺序兼容 @16:00 `09:20`"))
    }

    @Test("DumpStore triggers reminders on time, persists dismissals, and handles priority & pin/unpin")
    @MainActor
    func reminderEngineLifecycle() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("today-dump-reminders-\(UUID().uuidString)", isDirectory: true)
        let settingsDir = root.appendingPathComponent("settings", isDirectory: true)
        let notesDir = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: settingsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var currentNow = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9, minute: 50))!

        let settings = AppSettings(timeZoneIdentifier: "UTC", storagePath: notesDir.path)
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: settings,
            nowProvider: { currentNow }
        )

        var triggeredEvents: [ActiveReminder] = []
        store.onReminderTriggered = { triggeredEvents.append($0) }

        // Add Big 3 and Inbox Todo with inline @HH:mm
        #expect(store.addBig3(text: "早会同步 @10:00"))
        let inboxTodo = try #require(store.capture("发版本邮件 @10:15", forceTodo: true))

        #expect(store.document.big3Items[0].text == "早会同步")
        #expect(store.document.big3Items[0].reminderTime == ReminderTime(hour: 10, minute: 0))
        #expect(inboxTodo.text == "发版本邮件")
        #expect(inboxTodo.reminderTime == ReminderTime(hour: 10, minute: 15))
        #expect(store.primaryActiveReminder == nil)
        #expect(triggeredEvents.isEmpty)

        // Advance clock to 10:00 -> Big 3 reminder fires once
        currentNow = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 0))!
        store.evaluateReminders(emitTrigger: true)
        #expect(store.primaryActiveReminder?.text == "早会同步")
        #expect(store.primaryActiveReminder?.reminderTime == ReminderTime(hour: 10, minute: 0))
        #expect(triggeredEvents.count == 1)

        // Subsequent tick does not re-trigger pop-out
        store.evaluateReminders(emitTrigger: true)
        #expect(triggeredEvents.count == 1)

        // Advance clock to 10:15 while 10:00 is still unhandled -> 10:15 takes spotlight
        currentNow = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 15))!
        store.evaluateReminders(emitTrigger: true)
        #expect(store.primaryActiveReminder?.text == "发版本邮件")
        #expect(store.activeDueReminders.count == 2)
        #expect(triggeredEvents.count == 2)

        // Dismiss 10:15 -> falls back to 10:00
        store.dismissReminder(inboxID: inboxTodo.id)
        #expect(store.primaryActiveReminder?.text == "早会同步")
        #expect(store.activeDueReminders.count == 1)

        // Reload from disk preserves dismissal of 10:15
        store.reloadFromDisk(force: true)
        #expect(store.primaryActiveReminder?.text == "早会同步")
        #expect(store.activeDueReminders.count == 1)

        // Completing Big 3 clears the red Dynamic Island
        let big3ID = store.document.big3Items[0].id
        #expect(store.toggleBig3(id: big3ID) == true)
        #expect(store.primaryActiveReminder == nil)

        // Rescheduling dismissed inbox item to 10:20 re-arms it
        let reloadedInboxID = try #require(store.document.inbox.first(where: { $0.text == "发版本邮件" })?.id)
        store.setInboxReminder(id: reloadedInboxID, time: ReminderTime(hour: 10, minute: 20))
        #expect(store.primaryActiveReminder == nil)

        currentNow = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 20))!
        store.evaluateReminders(emitTrigger: true)
        #expect(store.primaryActiveReminder?.text == "发版本邮件")
        #expect(store.primaryActiveReminder?.reminderTime == ReminderTime(hour: 10, minute: 20))

        // Pinning preserves reminderTime
        #expect(store.pinInboxItemToBig3(reloadedInboxID) == .pinned(index: 1))
        #expect(store.document.big3Items[1].reminderTime == ReminderTime(hour: 10, minute: 20))
        #expect(store.primaryActiveReminder?.isBig3 == true)
    }

    @Test("Detects @ mention queries and builds smart upcoming reminder suggestions")
    func mentionQueryAndSuggestions() throws {
        // Active trailing mentions
        let m1 = try #require(ReminderTime.activeMention(in: "开周会 @"))
        #expect(m1.query == "")
        #expect(m1.isCompleteClockTime == false)

        let m2 = try #require(ReminderTime.activeMention(in: "开周会 @14"))
        #expect(m2.query == "14")
        #expect(m2.isCompleteClockTime == false)

        let m3 = try #require(ReminderTime.activeMention(in: "开周会 @14:30"))
        #expect(m3.query == "14:30")
        #expect(m3.isCompleteClockTime == true)

        // Ignores emails and already-followed-by-space tokens
        #expect(ReminderTime.activeMention(in: "发给 alice@") == nil)
        #expect(ReminderTime.activeMention(in: "开周会 @14:30 ") == nil)
        #expect(ReminderTime.activeMention(in: "普通待办") == nil)

        // Smart suggestions at 11:38
        var utc = Calendar(identifier: .gregorian)
        let tz = TimeZone(secondsFromGMT: 0)!
        utc.timeZone = tz
        let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 11, minute: 38))!

        let emptySug = ReminderTime.suggestions(forQuery: "", now: now, timeZone: tz)
        #expect(emptySug.count == 4)
        #expect(emptySug[0].time == ReminderTime(hour: 11, minute: 53))
        #expect(emptySug[0].subtitle == "+15m")
        #expect(emptySug[1].time == ReminderTime(hour: 12, minute: 8))
        #expect(emptySug[1].subtitle == "+30m")
        #expect(emptySug[2].time == ReminderTime(hour: 12, minute: 38))
        #expect(emptySug[2].subtitle == "+60m")
        #expect(emptySug[3].time == ReminderTime(hour: 12, minute: 0))
        #expect(emptySug[3].kind == .nextHour)

        let singleDigitSug = ReminderTime.suggestions(forQuery: "6", now: now, timeZone: tz)
        #expect(singleDigitSug.map(\.time) == [
            ReminderTime(hour: 6, minute: 0)!,
            ReminderTime(hour: 6, minute: 15)!,
            ReminderTime(hour: 6, minute: 30)!,
            ReminderTime(hour: 6, minute: 45)!
        ])

        let hourSug = ReminderTime.suggestions(forQuery: "14", now: now, timeZone: tz)
        #expect(hourSug.map(\.time) == [
            ReminderTime(hour: 14, minute: 0)!,
            ReminderTime(hour: 14, minute: 15)!,
            ReminderTime(hour: 14, minute: 30)!,
            ReminderTime(hour: 14, minute: 45)!
        ])

        let minutePrefixSug = ReminderTime.suggestions(forQuery: "14:2", now: now, timeZone: tz)
        #expect(minutePrefixSug.map(\.time) == [
            ReminderTime(hour: 14, minute: 20)!,
            ReminderTime(hour: 14, minute: 25)!
        ])

        let exactSug = ReminderTime.suggestions(forQuery: "14:35", now: now, timeZone: tz)
        #expect(exactSug.map(\.time) == [ReminderTime(hour: 14, minute: 35)!])
    }

    @Test("RoutineDocumentCodec round-trips routine templates and DumpStore auto-inserts them on a new day")
    @MainActor
    func routineCodecAndDailyAutoInsert() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("today-dump-routines-\(UUID().uuidString)", isDirectory: true)
        let settingsDir = root.appendingPathComponent("settings", isDirectory: true)
        let notesDir = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: settingsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 0))!
        let day2 = utc.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 8, minute: 30))!
        var currentNow = day1

        let settings = AppSettings(timeZoneIdentifier: "UTC", storagePath: notesDir.path)
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: settings,
            nowProvider: { currentNow }
        )

        // Add routines — persisted into <storagePath>/Routines/routines.md
        _ = try #require(store.addRoutine(text: "晨间复盘 @09:00"))
        _ = try #require(store.addRoutine(text: "喝水拉伸"))

        let routineFile = notesDir.appendingPathComponent("Routines/routines.md")
        #expect(FileManager.default.fileExists(atPath: routineFile.path))
        let mdContent = try String(contentsOf: routineFile, encoding: .utf8)
        #expect(mdContent.contains("- [ ] 晨间复盘 @09:00"))
        #expect(mdContent.contains("- [ ] 喝水拉伸"))

        // Manual apply inserts both, and calling again deduplicates (0 inserted)
        #expect(store.applyRoutinesToToday() == 2)
        #expect(store.applyRoutinesToToday() == 0)
        #expect(store.document.inbox.filter { $0.kind == .todo }.map(\.text) == ["晨间复盘", "喝水拉伸"])
        #expect(store.document.inbox.first?.reminderTime == ReminderTime(hour: 9, minute: 0))

        // Roll over to next day -> automatically loads Routines/routines.md into Day 2's Tasks!
        currentNow = day2
        #expect(store.checkMidnightRollover() == true)
        #expect(store.document.activeDateKey == "2026-12-16")

        let day2Todos = store.document.inbox.filter { $0.kind == .todo }
        #expect(day2Todos.map(\.text) == ["晨间复盘", "喝水拉伸"])
        #expect(day2Todos[0].reminderTime == ReminderTime(hour: 9, minute: 0))
        #expect(day2Todos[1].reminderTime == nil)

        // Verify Day 2 markdown file contains the auto-inserted routine tasks
        let day2MD = try String(contentsOf: notesDir.appendingPathComponent("2026-12-16.md"), encoding: .utf8)
        #expect(day2MD.contains("- [ ] 晨间复盘 @09:00"))
        #expect(day2MD.contains("- [ ] 喝水拉伸"))
    }
}

@Suite("UpdateChecker")
struct UpdateCheckerTests {
    @Test("Compares dotted versions numerically, ignoring a v prefix")
    func versionComparison() {
        #expect(UpdateChecker.isNewer("v0.1.3", than: "0.1.2"))
        #expect(UpdateChecker.isNewer("0.1.10", than: "0.1.9"))
        #expect(UpdateChecker.isNewer("1.0", than: "0.9.9"))
        #expect(UpdateChecker.isNewer("0.2.0-beta", than: "0.1.9"))
        #expect(!UpdateChecker.isNewer("0.1.2", than: "0.1.2"))
        #expect(!UpdateChecker.isNewer("v0.1.2", than: "0.1.3"))
        #expect(!UpdateChecker.isNewer("0.1", than: "0.1.0"))
        #expect(!UpdateChecker.isNewer("garbage", than: "0.1.0"))
    }

    @Test("Update prompt notes drop the manual install paragraph and flatten markdown")
    func promptNotesAreCleaned() {
        let body = "新功能简介。\n\n- **图标**：更好认\n- 修复 `bug`\n\n打开 `.dmg`，把 `Today Dump.app` 拖进 `Applications`。\n\n---\n\nIntro.\n\n- **Icon**: clearer\n\nOpen the `.dmg` and drag it."
        let release = AppRelease(version: "0.1.5", pageURL: URL(string: "https://example.com")!, dmgURL: nil, notes: body)
        #expect(release.promptNotes(for: .zhHans) == "新功能简介。\n\n• 图标：更好认\n• 修复 bug")
        #expect(release.promptNotes(for: .en) == "Intro.\n\n• Icon: clearer")
    }

    @Test("Parses the GitHub latest-release payload and picks the DMG")
    func parsesRelease() throws {
        let json = """
        {"tag_name":"v0.1.3","html_url":"https://github.com/qizong007/today-dump/releases/tag/v0.1.3",
         "body":"中文说明\\n\\n---\\n\\nEnglish notes","draft":false,"prerelease":false,
         "assets":[{"name":"Today-Dump-0.1.3-macOS-arm64.zip","browser_download_url":"https://example.com/a.zip"},
                   {"name":"Today-Dump-0.1.3-macOS-arm64.dmg","browser_download_url":"https://example.com/a.dmg"}]}
        """
        let release = try UpdateChecker.parseRelease(Data(json.utf8))
        #expect(release.version == "0.1.3")
        #expect(release.dmgURL?.absoluteString == "https://example.com/a.dmg")
        #expect(release.zipURL?.absoluteString == "https://example.com/a.zip")
        #expect(release.localizedNotes(for: .zhHans) == "中文说明")
        #expect(release.localizedNotes(for: .en) == "English notes")
        #expect(throws: UpdateChecker.CheckError.malformed) { try UpdateChecker.parseRelease(Data("{}".utf8)) }
    }
}
