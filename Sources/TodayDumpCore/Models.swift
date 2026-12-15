import Foundation

public enum InboxKind: String, Codable, Sendable, CaseIterable {
    case note
    case todo
}

public enum InboxFilter: String, Sendable, CaseIterable {
    case all
    case todo
    case note

    public var label: String {
        switch self {
        case .all: return "All"
        case .todo: return "Tasks"
        case .note: return "Notes"
        }
    }
}

public struct Big3Item: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var text: String
    public var isDone: Bool
    public var sourceKind: InboxKind
    public var createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        text: String,
        isDone: Bool = false,
        sourceKind: InboxKind = .todo,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.text = text
        self.isDone = isDone
        self.sourceKind = sourceKind
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}

public struct InboxItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var kind: InboxKind
    public var text: String
    public var isDone: Bool
    public var createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        kind: InboxKind,
        text: String,
        isDone: Bool = false,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.isDone = isDone
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}

public struct DayArchive: Identifiable, Equatable, Sendable {
    public var id: String { dateKey }
    public let dateKey: String
    public let fileURL: URL
    public let big3: [Big3Item]
    public let inbox: [InboxItem]

    public init(
        dateKey: String,
        fileURL: URL,
        big3: [Big3Item],
        inbox: [InboxItem]
    ) {
        self.dateKey = dateKey
        self.fileURL = fileURL
        self.big3 = big3
        self.inbox = inbox
    }

    public var completedBig3Count: Int {
        big3.filter(\.isDone).count
    }

    public var isEmpty: Bool {
        big3.isEmpty && inbox.isEmpty
    }
}

public struct MorningCarryover: Equatable, Sendable {
    public let fromDateKey: String
    public let unfinishedBig3: [Big3Item]
    public let unfinishedTodos: [InboxItem]

    public init(
        fromDateKey: String,
        unfinishedBig3: [Big3Item],
        unfinishedTodos: [InboxItem]
    ) {
        self.fromDateKey = fromDateKey
        self.unfinishedBig3 = unfinishedBig3
        self.unfinishedTodos = unfinishedTodos
    }

    public var totalCount: Int {
        unfinishedBig3.count + unfinishedTodos.count
    }
}

public enum StorageMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case dailyFolder
    case singleFile

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dailyFolder: return "按日文件夹（YYYY-MM-DD.md）"
        case .singleFile: return "单个 Markdown 文件"
        }
    }

    public var subtitle: String {
        switch self {
        case .dailyFolder: return "每天自动读写一个独立的 YYYY-MM-DD.md 文件，支持双向同步"
        case .singleFile: return "直接读写指定的一个 .md 文件，只保留唯一一份"
        }
    }
}

public enum TriggerMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case hoverAndShortcut
    case clickAndShortcut
    case menuBarAndShortcut

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hoverAndShortcut: return "悬停刘海 + 快捷键"
        case .clickAndShortcut: return "点击刘海 + 快捷键"
        case .menuBarAndShortcut: return "仅菜单栏 + 快捷键"
        }
    }

    public var subtitle: String {
        switch self {
        case .hoverAndShortcut: return "鼠标轻触顶部中央或按全局快捷键丝滑展开"
        case .clickAndShortcut: return "不响应悬停，仅点击顶部或按全局快捷键唤出"
        case .menuBarAndShortcut: return "完全隐藏顶部常驻条，仅通过菜单栏和快捷键使用"
        }
    }
}

public enum HotKeyPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case optionSpace
    case commandShiftD
    case optionD
    case controlSpace

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .optionSpace: return "⌥ Space"
        case .commandShiftD: return "⇧⌘ D"
        case .optionD: return "⌥ D"
        case .controlSpace: return "⌃ Space"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var triggerMode: TriggerMode
    public var hotKeyPreset: HotKeyPreset
    public var language: AppLanguage
    public var hoverDwellMilliseconds: Int
    public var midnightResetEnabled: Bool
    public var showAmbientDots: Bool
    public var playSubtleSound: Bool
    public var storageMode: StorageMode
    /// Directory path when `storageMode == .dailyFolder`, or `.md` file path when `.singleFile`.
    public var storagePath: String
    /// Prevents repeating the morning whisper after the user handles it for a given date.
    public var handledCarryoverDateKey: String?

    public static func defaultDocumentsFolderPath() -> String {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
        return docs.appendingPathComponent("TodayDump", isDirectory: true).path
    }

    public init(
        triggerMode: TriggerMode = .hoverAndShortcut,
        hotKeyPreset: HotKeyPreset = .optionSpace,
        language: AppLanguage = .system,
        hoverDwellMilliseconds: Int = 55,
        midnightResetEnabled: Bool = true,
        showAmbientDots: Bool = true,
        playSubtleSound: Bool = true,
        storageMode: StorageMode = .dailyFolder,
        storagePath: String = AppSettings.defaultDocumentsFolderPath(),
        handledCarryoverDateKey: String? = nil
    ) {
        self.triggerMode = triggerMode
        self.hotKeyPreset = hotKeyPreset
        self.language = language
        self.hoverDwellMilliseconds = hoverDwellMilliseconds
        self.midnightResetEnabled = midnightResetEnabled
        self.showAmbientDots = showAmbientDots
        self.playSubtleSound = playSubtleSound
        self.storageMode = storageMode
        self.storagePath = storagePath
        self.handledCarryoverDateKey = handledCarryoverDateKey
    }

    private enum CodingKeys: String, CodingKey {
        case triggerMode, hotKeyPreset, language, hoverDwellMilliseconds
        case midnightResetEnabled, showAmbientDots, playSubtleSound
        case storageMode, storagePath, handledCarryoverDateKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        triggerMode = try c.decodeIfPresent(TriggerMode.self, forKey: .triggerMode) ?? .hoverAndShortcut
        hotKeyPreset = try c.decodeIfPresent(HotKeyPreset.self, forKey: .hotKeyPreset) ?? .optionSpace
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
        hoverDwellMilliseconds = try c.decodeIfPresent(Int.self, forKey: .hoverDwellMilliseconds) ?? 55
        midnightResetEnabled = try c.decodeIfPresent(Bool.self, forKey: .midnightResetEnabled) ?? true
        showAmbientDots = try c.decodeIfPresent(Bool.self, forKey: .showAmbientDots) ?? true
        playSubtleSound = try c.decodeIfPresent(Bool.self, forKey: .playSubtleSound) ?? true
        storageMode = try c.decodeIfPresent(StorageMode.self, forKey: .storageMode) ?? .dailyFolder
        storagePath = try c.decodeIfPresent(String.self, forKey: .storagePath) ?? Self.defaultDocumentsFolderPath()
        handledCarryoverDateKey = try c.decodeIfPresent(String.self, forKey: .handledCarryoverDateKey)
    }
}

public struct DumpDocument: Equatable, Sendable {
    public var activeDateKey: String
    /// Ordered list of 0...3 Big 3 items (no empty placeholder slots).
    public var big3Items: [Big3Item]
    public var inbox: [InboxItem]
    public var pendingCarryover: MorningCarryover?
    public var archives: [DayArchive]
    public var frontmatterBlock: String?
    public var titleLine: String?
    public var extraTrailingContent: String?

    public init(
        activeDateKey: String,
        big3Items: [Big3Item] = [],
        inbox: [InboxItem] = [],
        pendingCarryover: MorningCarryover? = nil,
        archives: [DayArchive] = [],
        frontmatterBlock: String? = nil,
        titleLine: String? = nil,
        extraTrailingContent: String? = nil
    ) {
        self.activeDateKey = activeDateKey
        self.big3Items = Array(big3Items.prefix(3))
        self.inbox = inbox
        self.pendingCarryover = pendingCarryover
        self.archives = archives
        self.frontmatterBlock = frontmatterBlock
        self.titleLine = titleLine
        self.extraTrailingContent = extraTrailingContent
    }
}

public enum StorageSyncStatus: Equatable, Sendable {
    case ready(String)
    case reloadedFromDisk(Date)
    case failed(String)
}

public enum DateKeyFormatter {
    public static func dateKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func shortHeaderDate(for date: Date, locale: Locale = Locale(identifier: "en_US_POSIX")) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = "EEE · MMM d"
        return formatter.string(from: date)
    }

    public static func timeString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
