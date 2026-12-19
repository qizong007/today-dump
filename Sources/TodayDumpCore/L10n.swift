import Foundation

public enum AppLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case zhHans
    case zhHant
    case en

    public var id: String { rawValue }

    public var resolved: ResolvedLanguage {
        switch self {
        case .zhHans:
            return .zhHans
        case .zhHant:
            return .zhHant
        case .en:
            return .en
        case .system:
            return Self.detectSystemLanguage()
        }
    }

    public static func detectSystemLanguage(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        guard let first = preferredLanguages.first?.lowercased() else {
            return .en
        }
        if first.hasPrefix("zh") {
            if first.contains("hant") || first.contains("tw") || first.contains("hk") || first.contains("mo") {
                return .zhHant
            }
            return .zhHans
        }
        return .en
    }
}

public enum ResolvedLanguage: String, Sendable, Equatable {
    case zhHans
    case zhHant
    case en
}

public struct L10n: Sendable {
    public let lang: ResolvedLanguage

    public init(_ setting: AppLanguage) {
        self.lang = setting.resolved
    }

    public init(resolved: ResolvedLanguage) {
        self.lang = resolved
    }

    private func pick(_ hans: String, _ hant: String, _ en: String) -> String {
        switch lang {
        case .zhHans: return hans
        case .zhHant: return hant
        case .en: return en
        }
    }

    // MARK: - Language Picker Labels
    public func languageOptionTitle(_ option: AppLanguage) -> String {
        switch option {
        case .system: return pick("跟随系统", "跟隨系統", "System")
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        }
    }

    // MARK: - Trigger Modes
    public func triggerModeTitle(_ mode: TriggerMode) -> String {
        switch mode {
        case .hoverAndShortcut: return pick("悬停 + 快捷键", "懸停 + 快捷鍵", "Hover + Shortcut")
        case .clickAndShortcut: return pick("点击 + 快捷键", "點擊 + 快捷鍵", "Click + Shortcut")
        case .menuBarAndShortcut: return pick("仅菜单栏 + 快捷键", "僅選單列 + 快捷鍵", "Menu Bar + Shortcut")
        }
    }

    // MARK: - Filters
    public func filterLabel(_ filter: InboxFilter) -> String {
        switch filter {
        case .all: return pick("全部", "全部", "All")
        case .todo: return pick("待办", "待辦", "Tasks")
        case .note: return pick("闪念", "閃念", "Notes")
        }
    }

    // MARK: - Date Header
    private static let headerFormatterLock = NSLock()
    nonisolated(unsafe) private static var headerFormatters: [String: DateFormatter] = [:]

    public func headerDate(for date: Date, timeZone: TimeZone = .current) -> String {
        let key = "\(lang.rawValue)|\(timeZone.identifier)"
        Self.headerFormatterLock.lock()
        defer { Self.headerFormatterLock.unlock() }

        let formatter: DateFormatter
        if let cached = Self.headerFormatters[key] {
            formatter = cached
        } else {
            let created = DateFormatter()
            created.timeZone = timeZone
            switch lang {
            case .zhHans:
                created.locale = Locale(identifier: "zh_Hans_CN")
                created.dateFormat = "M月d日 · EEE"
            case .zhHant:
                created.locale = Locale(identifier: "zh_Hant_TW")
                created.dateFormat = "M月d日 · EEE"
            case .en:
                created.locale = Locale(identifier: "en_US_POSIX")
                created.dateFormat = "EEE · MMM d"
            }
            Self.headerFormatters[key] = created
            formatter = created
        }
        return formatter.string(from: date)
    }

    // MARK: - Time Zone Labels
    public var timeZoneLabel: String { pick("时区", "時區", "Time Zone") }

    public func timeZonePresetTitle(_ preset: TimeZonePreset) -> String {
        switch preset {
        case .system: return pick("跟随系统", "跟隨系統", "System")
        case .shanghai: return pick("中国标准时间 (UTC+8)", "中國標準時間 (UTC+8)", "China Standard (UTC+8)")
        case .tokyo: return pick("东京 (UTC+9)", "東京 (UTC+9)", "Tokyo (UTC+9)")
        case .singapore: return pick("新加坡 (UTC+8)", "新加坡 (UTC+8)", "Singapore (UTC+8)")
        case .newYork: return pick("美东 · 纽约 (EST/EDT)", "美東 · 紐約 (EST/EDT)", "US Eastern · New York")
        case .losAngeles: return pick("美西 · 洛杉矶 (PST/PDT)", "美西 · 洛杉磯 (PST/PDT)", "US Pacific · Los Angeles")
        case .london: return pick("伦敦 (GMT/BST)", "倫敦 (GMT/BST)", "London (GMT/BST)")
        case .berlin: return pick("柏林 (CET/CEST)", "柏林 (CET/CEST)", "Berlin (CET/CEST)")
        case .sydney: return pick("悉尼 (AEST/AEDT)", "雪梨 (AEST/AEDT)", "Sydney (AEST/AEDT)")
        case .utc: return "UTC"
        }
    }

    // MARK: - Drawer Header & Tooltips
    public var backToToday: String { pick("返回 Today", "返回 Today", "Back to Today") }
    public var openArchiveHelp: String { pick("查看历史归档", "查看歷史歸檔", "View past days") }
    public var pinHelp: String { pick("固定展开", "固定展開", "Keep open") }
    public var unpinHelp: String { pick("取消固定", "取消固定", "Unpin drawer") }
    public var settingsHelp: String { pick("偏好设置 (⌘,)", "偏好設定 (⌘,)", "Settings (⌘,)") }

    // MARK: - Morning Whisper
    public func morningUnfinished(_ count: Int) -> String {
        pick("昨天留有 \(count) 项未完成", "昨天留有 \(count) 項未完成", "\(count) unfinished from yesterday")
    }
    public var carryOver: String { pick("结转今日", "結轉今日", "Carry over") }
    public var clearWhisper: String { pick("清空", "清空", "Clear") }

    // MARK: - Big 3
    public func useYesterdayBig3(_ count: Int) -> String {
        pick("沿用昨天 (\(count))", "沿用昨天 (\(count))", "Reuse yesterday (\(count))")
    }
    public var useYesterdayHelp: String { pick("用上一天的 Big 3 填充今天", "用上一天的 Big 3 填充今天", "Fill from yesterday's Big 3") }
    public var addBig3Help: String { pick("新增一项 Big 3（最多 3 项）", "新增一項 Big 3（最多 3 項）", "Add a Big 3 item (max 3)") }
    public var big3StarterPlaceholder: String {
        pick("定下今天最重要的事…（也可从下方 Pin 上来）", "定下今天最重要的事…（也可從下方 Pin 上來）", "Set your #1 focus… (or pin any item below)")
    }
    public var big3AddPlaceholder: String {
        pick("再加一项重点…（回车添加，Esc 取消）", "再加一項重點…（Enter 新增，Esc 取消）", "Add another focus… (Return to save, Esc to cancel)")
    }
    public var unpinToInboxHelp: String { pick("取消置顶，退回 Inbox", "取消置頂，退回 Inbox", "Unpin back to Inbox") }
    public var removeHelp: String { pick("移除", "移除", "Remove") }
    public var focusOnItemHelp: String { pick("设为当前专注", "設為目前專注", "Focus on this item") }
    public var cancelFocusHelp: String { pick("取消专注", "取消專注", "Clear focus") }
    public var inFocusBadge: String { pick("专注中", "專注中", "Focusing") }
    public var msgFocusStarted: String { pick("进入专注", "進入專注", "Focus on") }
    public var msgFocusCleared: String { pick("已退出专注", "已退出專注", "Focus cleared") }

    // MARK: - Reminders
    public var setReminderHelp: String { pick("设置提醒时间", "設定提醒時間", "Set reminder time") }
    public var editReminderHelp: String { pick("修改提醒时间", "修改提醒時間", "Edit reminder time") }
    public var clearReminderButton: String { pick("清除", "清除", "Clear") }
    public var dismissReminderButton: String { pick("知道了", "知道了", "Dismiss") }
    public var dismissReminderHelp: String { pick("关闭此提醒", "關閉此提醒", "Dismiss reminder") }
    public var saveReminderButton: String { pick("设定", "設定", "Set") }
    public var reminderInputPlaceholder: String { pick("如 10:00 / 1430", "如 10:00 / 1430", "e.g. 10:00") }
    public var reminderInvalidInput: String { pick("请输入有效时间（如 10:00）", "請輸入有效時間（如 10:00）", "Enter a valid time (e.g. 10:00)") }
    public func msgReminderSet(_ time: String) -> String {
        pick("已设提醒 \(time)", "已設提醒 \(time)", "Reminder set for \(time)")
    }
    public var msgReminderCleared: String { pick("已清除提醒", "已清除提醒", "Reminder cleared") }
    public var msgReminderDismissed: String { pick("已关闭提醒", "已關閉提醒", "Reminder dismissed") }
    public var playSubtleSoundLabel: String { pick("完成与提醒轻提示音", "完成與提醒輕提示音", "Subtle sound for completion & reminders") }
    public var reminderMentionHeader: String { pick("提醒时间", "提醒時間", "Remind at") }
    public var reminderMentionNavHint: String { pick("↑↓←→ 选择 · ↵ 确认", "↑↓←→ 選擇 · ↵ 確認", "↑↓←→ select · ↵ pick") }
    public var reminderNextHourTag: String { pick("整点", "整點", "Next hr") }

    // MARK: - Routine Settings
    public var settingsTabGeneral: String { pick("通用", "一般", "General") }
    public var settingsTabRoutine: String { pick("每日 Routine", "每日 Routine", "Daily Routine") }
    public var sectionRoutineFile: String { pick("模板文件", "範本檔案", "Template File") }
    public var sectionRoutineList: String { pick("每日待办", "每日待辦", "Daily Todos") }
    public var routineDescription: String {
        pick(
            "每天第一次进入新的一天时，自动加入今日待办。",
            "每天第一次進入新的一天時，自動加入今日待辦。",
            "Added to today's Tasks at the start of each new day."
        )
    }
    public var routineAddPlaceholder: String {
        pick("添加一项，回车保存（可写 @09:00）", "新增一項，Enter 儲存（可寫 @09:00）", "Add one, press Return (supports @09:00)")
    }
    public var routineApplyTodayButton: String { pick("加入今天", "加入今天", "Add to Today") }
    public var routineOpenFileHelp: String { pick("在 Finder 中显示", "在 Finder 中顯示", "Show in Finder") }
    public func msgRoutinesApplied(_ count: Int) -> String {
        if count == 0 {
            return pick("今日已包含全部 Routine 待办", "今日已包含全部 Routine 待辦", "All routines are already in today's tasks")
        }
        return pick("已将 \(count) 项 Routine 插入今日待办", "已將 \(count) 項 Routine 插入今日待辦", "Inserted \(count) routine tasks into today")
    }
    public var menuRoutineSettings: String { pick("每日 Routine…", "每日 Routine…", "Daily Routine…") }

    // MARK: - Capture & Inbox
    public var modeTodo: String { "Todo" }
    public var modeNote: String { "Note" }
    public var toggleModeHelp: String { pick("按 Tab 切换 Todo / Note", "按 Tab 切換 Todo / Note", "Press Tab to switch Todo / Note") }
    public var lockedTodoHelp: String { pick("当前在「待办」分类下，仅添加 Todo", "目前在「待辦」分類下，僅新增 Todo", "Locked to Tasks in this tab") }
    public var lockedNoteHelp: String { pick("当前在「闪念」分类下，仅添加 Note", "目前在「閃念」分類下，僅新增 Note", "Locked to Notes in this tab") }
    public var captureTodoPlaceholder: String {
        pick("记一条待办… @ 设提醒 · Tab 切闪念", "記一條待辦… @ 設提醒 · Tab 切閃念", "Add a task… @ for time · Tab for note")
    }
    public var captureNotePlaceholder: String {
        pick("记一条闪念… 按 Tab 切待办", "記一條閃念… 按 Tab 切待辦", "Jot a thought… Tab for task")
    }
    public var captureTodoLockedPlaceholder: String {
        pick("记一条待办… 输入 @ 设提醒", "記一條待辦… 輸入 @ 設提醒", "Add a task… type @ for reminder")
    }
    public var captureNoteLockedPlaceholder: String {
        pick("记一条闪念…", "記一條閃念…", "Jot a thought…")
    }
    public func showCompletedHelp(_ count: Int) -> String {
        pick("显示已完成（\(count) 项）", "顯示已完成（\(count) 項）", count == 1 ? "Show 1 completed" : "Show \(count) completed")
    }
    public var hideCompletedHelp: String { pick("隐藏已完成", "隱藏已完成", "Hide completed") }
    public func itemCount(_ count: Int) -> String {
        pick("\(count) 项", "\(count) 項", count == 1 ? "1 item" : "\(count) items")
    }
    public var emptyInboxHint: String {
        pick("大脑已清空。直接打字回车落袋，Tab 切换类型。", "大腦已清空。直接打字 Enter 落袋，Tab 切換類型。", "Mind clear. Type and press Return — Tab switches mode.")
    }
    public var emptyFilterHint: String {
        pick("当前筛选下为空", "目前篩選下為空", "Nothing here")
    }
    public var allDoneHiddenHint: String {
        pick("都完成了。点眼睛查看已完成。", "都完成了。點眼睛查看已完成。", "All done. Tap the eye to see completed.")
    }
    public var pinToBig3Help: String { pick("Pin 到 Big 3", "Pin 到 Big 3", "Pin to Big 3") }
    public var toTodoAction: String { pick("转 Todo", "轉 Todo", "To Task") }
    public var copyHelp: String { pick("复制", "複製", "Copy") }
    public var editHelp: String { pick("编辑（也可双击文字）", "編輯（也可雙擊文字）", "Edit (or double-click text)") }
    public var deleteHelp: String { pick("删除", "刪除", "Delete") }
    public var confirmDeleteButton: String { pick("确认删除", "確認刪除", "Delete") }

    // MARK: - Archive & History Detail
    public var archiveListTitle: String { pick("历史归档", "歷史歸檔", "Past Days") }
    public var noArchiveTitle: String { pick("尚无历史归档", "尚無歷史歸檔", "No past days yet") }
    public var noArchiveDetail: String {
        pick("按日保存的 YYYY-MM-DD.md 会自动汇总在这里。", "按日儲存的 YYYY-MM-DD.md 會自動彙總在這裡。", "Daily YYYY-MM-DD.md files will appear here automatically.")
    }
    public var sectionTasks: String { pick("待办", "待辦", "Tasks") }
    public var sectionNotes: String { pick("闪念", "閃念", "Notes") }
    public var syncToToday: String { pick("→ 今日", "→ 今日", "→ Today") }
    public var syncToBig3: String { pick("↑ Big 3", "↑ Big 3", "↑ Big 3") }
    public var syncedBadge: String { pick("已同步", "已同步", "Synced") }
    public var msgSyncedToTodayInbox: String { pick("已同步到今日 Inbox", "已同步到今日 Inbox", "Synced to today's Inbox") }
    public var msgSyncedToTodayBig3: String { pick("已同步到今日 Big 3", "已同步到今日 Big 3", "Synced to today's Big 3") }

    // MARK: - Footer & Sync Status
    public var externalSynced: String { pick("已同步外部改动", "已同步外部更動", "Synced external edit") }
    public var syncFailed: String { pick("读写失败", "讀寫失敗", "Sync error") }
    public func detectedVaultHelp(_ name: String) -> String {
        pick("已自动识别 Vault：\(name)", "已自動識別 Vault：\(name)", "Detected Vault: \(name)")
    }
    public func activeFileHelp(_ path: String) -> String {
        pick("当前 Markdown 文件：\(path)", "目前 Markdown 檔案：\(path)", "Active Markdown file: \(path)")
    }

    // MARK: - Toast Messages
    public var msgConvertedToTodo: String { pick("已转为待办", "已轉為待辦", "Converted to task") }
    public var msgConvertedToNote: String { pick("已转为闪念", "已轉為閃念", "Converted to note") }
    public var msgBig3Full: String {
        pick("Big 3 最多 3 项，请先完成或退回一项", "Big 3 最多 3 項，請先完成或退回一項", "Big 3 is full (max 3)")
    }
    public var msgUnpinned: String { pick("已退回 Inbox", "已退回 Inbox", "Moved back to Inbox") }
    public func msgPinnedToBig3(_ position: Int) -> String {
        pick("已 Pin 到 Big 3 · 0\(position)", "已 Pin 到 Big 3 · 0\(position)", "Pinned to Big 3 · 0\(position)")
    }
    public func msgReusedYesterday(_ count: Int) -> String {
        pick("已沿用昨天的 \(count) 项 Big 3", "已沿用昨天的 \(count) 項 Big 3", "Reused \(count) from yesterday")
    }
    public func msgCarriedOver(_ count: Int) -> String {
        pick("已结转 \(count) 项到今日", "已結轉 \(count) 項到今日", "Carried over \(count) items")
    }
    public var msgFreshStart: String { pick("已轻装开启今天", "已輕裝開啟今天", "Fresh start for today") }
    public var msgSaved: String { pick("已保存", "已儲存", "Saved") }
    public var msgDeleted: String { pick("已删除", "已刪除", "Deleted") }
    public var msgCopied: String { pick("已复制", "已複製", "Copied") }
    public func msgMigrated(_ moved: Int, skipped: Int) -> String {
        if skipped > 0 {
            return pick(
                "已迁移 \(moved) 份笔记（跳过 \(skipped) 份同名文件）",
                "已遷移 \(moved) 份筆記（略過 \(skipped) 份同名檔案）",
                "Moved \(moved) notes (\(skipped) kept as existing)"
            )
        }
        return pick("已将 \(moved) 份笔记迁移到新目录", "已將 \(moved) 份筆記遷移到新資料夾", "Moved \(moved) notes to new folder")
    }

    // MARK: - Settings & Menu Bar
    public var settingsWindowTitle: String { pick("Today Dump 偏好设置", "Today Dump 偏好設定", "Today Dump Settings") }
    public var sectionStorage: String { pick("Markdown 存储", "Markdown 儲存", "Markdown Storage") }
    public var sectionGeneral: String { pick("通用", "一般", "General") }
    public var chooseFolder: String { pick("选择文件夹…", "選擇資料夾…", "Choose Folder…") }
    public var resetDefault: String { pick("恢复默认", "恢復預設", "Reset") }
    public var revealInFinderHelp: String { pick("在 Finder 中显示", "在 Finder 中顯示", "Reveal in Finder") }
    public var triggerModeLabel: String { pick("唤出方式", "喚出方式", "Trigger") }
    public var hotKeyLabel: String { pick("全局快捷键", "全域快捷鍵", "Shortcut") }
    public var languageLabel: String { pick("语言", "語言", "Language") }
    public var launchAtLoginLabel: String { pick("登录时自动启动", "登入時自動啟動", "Launch at Login") }
    public var sectionFocusBar: String { pick("专注显示", "專注顯示", "Focus Bar") }
    public var focusMaxCharsLabel: String { pick("顶栏显示字数", "頂欄顯示字數", "Max Characters") }
    public func focusCharCountValue(_ count: Int) -> String {
        pick("\(count) 字", "\(count) 字", "\(count) chars")
    }
    public var focusEllipsisLabel: String { pick("超出时显示省略号（…）", "超出時顯示省略號（…）", "Append ellipsis (…) when truncated") }

    public var chooseFolderTitle: String { pick("选择 Markdown 文件夹", "選擇 Markdown 資料夾", "Choose Markdown Folder") }
    public var choosePrompt: String { pick("选择", "選擇", "Choose") }

    public func migrateAlertTitle(_ count: Int) -> String {
        pick("是否将现有 \(count) 份笔记一并带到新目录？", "是否將現有 \(count) 份筆記一併帶到新資料夾？", "Move \(count) existing notes to the new folder?")
    }
    public var migrateAlertBody: String {
        pick("目标目录已有同名文件时会自动保留，不会被覆盖。", "目標資料夾已有同名檔案時會自動保留，不會覆蓋。", "Existing files with the same name in the destination will be kept untouched.")
    }
    public var migrateConfirmButton: String { pick("一并迁移", "一併遷移", "Move & Switch") }
    public var switchOnlyButton: String { pick("仅切换目录", "僅切換資料夾", "Switch Only") }
    public var cancelButton: String { pick("取消", "取消", "Cancel") }

    public func menuToggleTitle(_ shortcut: String) -> String {
        pick("展开 / 收起 Today Dump  (\(shortcut))", "展開 / 收起 Today Dump  (\(shortcut))", "Toggle Today Dump  (\(shortcut))")
    }
    public var menuSettings: String { pick("偏好设置…", "偏好設定…", "Settings…") }
    public var menuRevealMarkdown: String { pick("在 Finder 中打开 Markdown 文件", "在 Finder 中打開 Markdown 檔案", "Reveal Markdown in Finder") }
    public var menuQuit: String { pick("退出 Today Dump", "結束 Today Dump", "Quit Today Dump") }

    // MARK: - Updates
    public var menuCheckForUpdates: String { pick("检查更新…", "檢查更新…", "Check for Updates…") }
    public func menuUpdateAvailable(_ version: String) -> String {
        pick("更新到 v\(version)…", "更新到 v\(version)…", "Update to v\(version)…")
    }
    public var checkForUpdatesButton: String { pick("检查更新", "檢查更新", "Check for Updates") }
    public var updateChecking: String { pick("正在检查…", "正在檢查…", "Checking…") }
    public var updateUpToDateShort: String { pick("已是最新版本", "已是最新版本", "Up to date") }
    public func updateAvailableShort(_ version: String) -> String {
        pick("有新版本 v\(version)", "有新版本 v\(version)", "v\(version) available")
    }
    public var updateFailedShort: String { pick("检查失败", "檢查失敗", "Check failed") }
    public func updateAvailableTitle(_ version: String) -> String {
        pick("Today Dump v\(version) 已发布", "Today Dump v\(version) 已發佈", "Today Dump v\(version) is available")
    }
    public func updateAvailableBody(current: String, notes: String) -> String {
        let head = pick("你正在使用 v\(current)。", "你正在使用 v\(current)。", "You have v\(current).")
        return notes.isEmpty ? head : head + "\n\n" + notes
    }
    public var updateDownloadButton: String { pick("下载更新", "下載更新", "Download") }
    public var updateInstallButton: String { pick("立即更新", "立即更新", "Update Now") }
    public func updateInstallingTitle(_ version: String) -> String {
        pick("正在更新到 v\(version)", "正在更新到 v\(version)", "Updating to v\(version)")
    }
    public var updatePhaseDownloading: String { pick("正在下载…", "正在下載…", "Downloading…") }
    public var updatePhaseVerifying: String { pick("正在校验签名…", "正在校驗簽名…", "Verifying signature…") }
    public var updatePhaseInstalling: String { pick("正在安装…", "正在安裝…", "Installing…") }
    public var updatePhaseRelaunching: String { pick("即将重新打开…", "即將重新打開…", "Relaunching…") }
    public var updateInstallFailedTitle: String { pick("更新没有完成", "更新沒有完成", "The update didn't finish") }
    public func updateInstallFailedBody(_ reason: String) -> String {
        pick("\(reason)\n\n当前版本没有被改动。可以改为手动下载安装。",
             "\(reason)\n\n目前版本沒有被改動。可以改為手動下載安裝。",
             "\(reason)\n\nYour current version was left as is. You can download and install it manually instead.")
    }
    public var updateErrorNetwork: String { pick("下载失败，请检查网络连接。", "下載失敗，請檢查網路連線。", "The download failed. Check your internet connection.") }
    public var updateErrorSignature: String {
        pick("下载的安装包签名校验没有通过，为安全起见已放弃安装。", "下載的安裝包簽名校驗沒有通過，為安全起見已放棄安裝。", "The downloaded app failed the signature check, so it was not installed.")
    }
    public var updateErrorNotWritable: String {
        pick("没有权限替换当前位置的 Today Dump。", "沒有權限替換目前位置的 Today Dump。", "Today Dump doesn't have permission to replace itself in its current location.")
    }
    public var updateErrorPackage: String { pick("安装包内容不完整。", "安裝包內容不完整。", "The downloaded package is incomplete.") }
    public var updateViewReleaseButton: String { pick("查看详情", "查看詳情", "Release Notes") }
    public var updateLaterButton: String { pick("稍后", "稍後", "Later") }
    public var updateUpToDateTitle: String { pick("已是最新版本", "已是最新版本", "You're up to date") }
    public func updateUpToDateBody(_ version: String) -> String {
        pick("Today Dump v\(version) 是目前最新的版本。", "Today Dump v\(version) 是目前最新的版本。", "Today Dump v\(version) is the latest version.")
    }
    public var updateFailedTitle: String { pick("无法检查更新", "無法檢查更新", "Couldn't check for updates") }
    public var updateFailedBody: String {
        pick("请检查网络连接后再试。", "請檢查網路連線後再試。", "Check your internet connection and try again.")
    }
    public var okButton: String { pick("好", "好", "OK") }
}
