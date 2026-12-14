import Foundation
import Testing
@testable import TodayDumpCore

@Suite("CaptureParser")
struct CaptureParserTests {
    @Test("Plain text becomes a Quick Note")
    func plainTextIsNote() {
        let parsed = CaptureParser.parse("好的设计是做减法")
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

@Suite("MarkdownDocumentCodec")
struct MarkdownDocumentCodecTests {
    @Test("Round-trips Big 3, Tasks, multi-line Notes while preserving Obsidian frontmatter and extra sections")
    func preservesObsidianUserSections() {
        let existingObsidianNote = """
        ---
        date: 2026-12-14
        tags: [daily, inbox]
        ---

        # 我的每日收集箱

        ## Big 3
        - [x] 打磨刘海交互
        - [ ] 完成 Markdown 双向同步

        ## Tasks
        - [ ] 检查快捷键冲突 `11:20`

        ## Notes
        - `09:30` 只保留一份纯 Markdown
          支持在 Obsidian 里直接编辑

        ## Journal
        今天想明白了一件事：[[少即是多]]。
        """

        let parsed = MarkdownDocumentCodec.parse(existingObsidianNote, fallbackDateKey: "2026-12-14")
        #expect(parsed.dateKey == "2026-12-14")
        #expect(parsed.big3Slots[0]?.text == "打磨刘海交互")
        #expect(parsed.big3Slots[0]?.isDone == true)
        #expect(parsed.big3Slots[1]?.text == "完成 Markdown 双向同步")
        #expect(parsed.big3Slots[2] == nil)

        let tasks = parsed.inbox.filter { $0.kind == .todo }
        let notes = parsed.inbox.filter { $0.kind == .note }
        #expect(tasks.count == 1)
        #expect(tasks[0].text == "检查快捷键冲突")
        #expect(notes.count == 1)
        #expect(notes[0].text == "只保留一份纯 Markdown\n支持在 Obsidian 里直接编辑")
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

    @Test("Big 3 enforces hard cap of 3 items and supports promote/demote")
    func big3HardCapAndPromotion() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        let settings = AppSettings(storageMode: .dailyFolder, storagePath: notesDir.path)
        let store = DumpStore(settingsDirectoryURL: settingsDir, initialSettings: settings)

        #expect(store.setBig3Slot(0, text: "第一件大事"))
        #expect(store.setBig3Slot(1, text: "第二件大事"))

        let todo1 = try #require(store.capture("[] 第三件大事"))
        let todo2 = try #require(store.capture("[] 第四件不能挤进去"))

        #expect(store.promoteInboxItemToBig3(todo1.id) == .promoted(slotIndex: 2))
        #expect(store.activeBig3Count == 3)

        #expect(store.promoteInboxItemToBig3(todo2.id) == .full)
        #expect(store.document.inbox.contains(where: { $0.id == todo2.id }))

        store.demoteBig3Slot(1)
        #expect(store.activeBig3Count == 2)
        #expect(store.document.inbox.first?.text == "第二件大事")
        #expect(store.document.inbox.first?.kind == .todo)
    }

    @Test("Writes ONLY a single Markdown file and supports two-way reload from Obsidian edits")
    func singleMarkdownSourceAndTwoWaySync() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let fixedDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12, minute: 0))!

        let settings = AppSettings(storageMode: .dailyFolder, storagePath: notesDir.path)
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: settings,
            calendar: cal,
            nowProvider: { fixedDate }
        )

        store.setBig3Slot(0, text: "发布 Today Dump")
        store.capture("极简不是简陋")
        store.capture("[] 推送到 GitHub")

        // Verify no store.json exists, only 2026-12-14.md
        #expect(!FileManager.default.fileExists(atPath: settingsDir.appendingPathComponent("store.json").path))
        let mdURL = notesDir.appendingPathComponent("2026-12-14.md")
        #expect(FileManager.default.fileExists(atPath: mdURL.path))

        // Simulate external edit in Obsidian (check off Big 3 + add a new task)
        let editedInObsidian = """
        ---
        date: 2026-12-14
        type: today-dump
        ---

        # Today Dump · 2026-12-14

        ## Big 3
        - [x] 发布 Today Dump

        ## Tasks
        - [ ] 推送到 GitHub `12:00`
        - [ ] 在 Obsidian 新增的任务 `12:30`

        ## Notes
        - `12:00` 极简不是简陋
        """
        try editedInObsidian.write(to: mdURL, atomically: true, encoding: .utf8)

        store.reloadFromDisk(force: false)
        #expect(store.document.big3Slots[0]?.isDone == true)
        #expect(store.document.inbox.contains(where: { $0.text == "在 Obsidian 新增的任务" && $0.kind == .todo }))
    }

    @Test("Single-file mode links and edits one specific Markdown file directly")
    func singleFileMode() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        let inboxFile = notesDir.appendingPathComponent("Inbox.md")
        try "# Inbox\n\n## Big 3\n- [ ] 来自 Obsidian 的任务\n".write(to: inboxFile, atomically: true, encoding: .utf8)

        let settings = AppSettings(storageMode: .singleFile, storagePath: inboxFile.path)
        let store = DumpStore(settingsDirectoryURL: settingsDir, initialSettings: settings)

        #expect(store.document.big3Slots[0]?.text == "来自 Obsidian 的任务")
        store.capture("从刘海记的新想法")

        let updated = try String(contentsOf: inboxFile, encoding: .utf8)
        #expect(updated.contains("来自 Obsidian 的任务"))
        #expect(updated.contains("从刘海记的新想法"))
    }

    @Test("Midnight rollover reads yesterday's Markdown archive and surfaces Morning Whisper")
    func midnightRolloverFromMarkdown() throws {
        let (settingsDir, notesDir) = try makeTempPair()
        defer { try? FileManager.default.removeItem(at: settingsDir.deletingLastPathComponent()) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 15, minute: 0))!
        let day2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 8, minute: 30))!

        var currentNow = day1
        let settings = AppSettings(storageMode: .dailyFolder, storagePath: notesDir.path)
        let store = DumpStore(
            settingsDirectoryURL: settingsDir,
            initialSettings: settings,
            calendar: cal,
            nowProvider: { currentNow }
        )

        store.setBig3Slot(0, text: "已完成的大事")
        _ = store.toggleBig3Slot(0)
        store.setBig3Slot(1, text: "未完成的大事")
        store.capture("昨天的闪念")
        store.capture("[] 昨天未完成的待办")
        let doneTodo = try #require(store.capture("[] 昨天已完成的待办"))
        store.toggleInboxTodo(doneTodo.id)

        // Advance to next day
        currentNow = day2
        let didRollover = store.checkMidnightRollover()
        #expect(didRollover == true)
        #expect(store.document.activeDateKey == "2026-12-15")
        #expect(store.activeBig3Count == 0)
        #expect(store.document.inbox.isEmpty)

        // Yesterday's .md file is discovered as an archive automatically
        #expect(store.document.archives.count == 1)
        #expect(store.document.archives[0].dateKey == "2026-12-14")

        // Morning Whisper only surfaces unfinished Big 3 + unfinished Todos
        let carryover = try #require(store.document.pendingCarryover)
        #expect(carryover.fromDateKey == "2026-12-14")
        #expect(carryover.unfinishedBig3.map(\.text) == ["未完成的大事"])
        #expect(carryover.unfinishedTodos.map(\.text) == ["昨天未完成的待办"])

        store.acceptMorningCarryover()
        #expect(store.document.pendingCarryover == nil)
        #expect(store.document.big3Slots[0]?.text == "未完成的大事")
        #expect(store.document.inbox.map(\.text) == ["昨天未完成的待办"])
        #expect(FileManager.default.fileExists(atPath: notesDir.appendingPathComponent("2026-12-15.md").path))
    }
}
