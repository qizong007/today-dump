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
    public var isFocused: Bool
    public var sourceKind: InboxKind
    public var createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        text: String,
        isDone: Bool = false,
        isFocused: Bool = false,
        sourceKind: InboxKind = .todo,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.text = text
        self.isDone = isDone
        self.isFocused = isDone ? false : isFocused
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

public enum TimeZonePreset: String, CaseIterable, Identifiable, Sendable {
    case system = ""
    case shanghai = "Asia/Shanghai"
    case tokyo = "Asia/Tokyo"
    case singapore = "Asia/Singapore"
    case newYork = "America/New_York"
    case losAngeles = "America/Los_Angeles"
    case london = "Europe/London"
    case berlin = "Europe/Berlin"
    case sydney = "Australia/Sydney"
    case utc = "UTC"

    public var id: String { rawValue }

    public var identifier: String? {
        rawValue.isEmpty ? nil : rawValue
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var triggerMode: TriggerMode
    public var hotKeyPreset: HotKeyPreset
    public var language: AppLanguage
    /// Optional IANA time zone identifier (e.g. "Asia/Shanghai"); nil follows macOS system time zone.
    public var timeZoneIdentifier: String?
    public var hoverDwellMilliseconds: Int
    public var midnightResetEnabled: Bool
    public var showAmbientDots: Bool
    public var playSubtleSound: Bool
    /// Daily Markdown folder path (`YYYY-MM-DD.md` files live directly inside).
    public var storagePath: String
    /// Prevents repeating the morning whisper after the user handles it for a given date.
    public var handledCarryoverDateKey: String?
    /// Stores the currently focused Big 3 item's date & text quietly without adding noise to Markdown files.
    public var focusedBig3DateKey: String?
    public var focusedBig3Text: String?
    /// Collapsed top-bar display settings when a Big 3 item is currently in focus.
    public var focusPreviewMaxChars: Int
    public var focusPreviewEllipsis: Bool

    public var resolvedTimeZone: TimeZone {
        if let id = timeZoneIdentifier, !id.isEmpty, let tz = TimeZone(identifier: id) {
            return tz
        }
        return .current
    }

    public var resolvedCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = resolvedTimeZone
        return cal
    }

    public static func defaultDocumentsFolderPath() -> String {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
        return docs.appendingPathComponent("TodayDump", isDirectory: true).path
    }

    public init(
        triggerMode: TriggerMode = .hoverAndShortcut,
        hotKeyPreset: HotKeyPreset = .optionSpace,
        language: AppLanguage = .system,
        timeZoneIdentifier: String? = nil,
        hoverDwellMilliseconds: Int = 55,
        midnightResetEnabled: Bool = true,
        showAmbientDots: Bool = true,
        playSubtleSound: Bool = true,
        storagePath: String = AppSettings.defaultDocumentsFolderPath(),
        handledCarryoverDateKey: String? = nil,
        focusedBig3DateKey: String? = nil,
        focusedBig3Text: String? = nil,
        focusPreviewMaxChars: Int = 6,
        focusPreviewEllipsis: Bool = true
    ) {
        self.triggerMode = triggerMode
        self.hotKeyPreset = hotKeyPreset
        self.language = language
        self.timeZoneIdentifier = timeZoneIdentifier
        self.hoverDwellMilliseconds = hoverDwellMilliseconds
        self.midnightResetEnabled = midnightResetEnabled
        self.showAmbientDots = showAmbientDots
        self.playSubtleSound = playSubtleSound
        self.storagePath = storagePath
        self.handledCarryoverDateKey = handledCarryoverDateKey
        self.focusedBig3DateKey = focusedBig3DateKey
        self.focusedBig3Text = focusedBig3Text
        self.focusPreviewMaxChars = Self.clampedFocusPreviewMaxChars(focusPreviewMaxChars)
        self.focusPreviewEllipsis = focusPreviewEllipsis
    }

    public static func clampedFocusPreviewMaxChars(_ value: Int) -> Int {
        min(max(value, 2), 20)
    }

    private enum CodingKeys: String, CodingKey {
        case triggerMode, hotKeyPreset, language, timeZoneIdentifier, hoverDwellMilliseconds
        case midnightResetEnabled, showAmbientDots, playSubtleSound
        case storagePath, handledCarryoverDateKey, focusedBig3DateKey, focusedBig3Text
        case focusPreviewMaxChars, focusPreviewEllipsis
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        triggerMode = try c.decodeIfPresent(TriggerMode.self, forKey: .triggerMode) ?? .hoverAndShortcut
        hotKeyPreset = try c.decodeIfPresent(HotKeyPreset.self, forKey: .hotKeyPreset) ?? .optionSpace
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
        timeZoneIdentifier = try c.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
        hoverDwellMilliseconds = try c.decodeIfPresent(Int.self, forKey: .hoverDwellMilliseconds) ?? 55
        midnightResetEnabled = try c.decodeIfPresent(Bool.self, forKey: .midnightResetEnabled) ?? true
        showAmbientDots = try c.decodeIfPresent(Bool.self, forKey: .showAmbientDots) ?? true
        playSubtleSound = try c.decodeIfPresent(Bool.self, forKey: .playSubtleSound) ?? true
        let rawPath = try c.decodeIfPresent(String.self, forKey: .storagePath) ?? Self.defaultDocumentsFolderPath()
        if rawPath.lowercased().hasSuffix(".md") {
            storagePath = URL(fileURLWithPath: rawPath).deletingLastPathComponent().path
        } else {
            storagePath = rawPath
        }
        handledCarryoverDateKey = try c.decodeIfPresent(String.self, forKey: .handledCarryoverDateKey)
        focusedBig3DateKey = try c.decodeIfPresent(String.self, forKey: .focusedBig3DateKey)
        focusedBig3Text = try c.decodeIfPresent(String.self, forKey: .focusedBig3Text)
        let rawChars = try c.decodeIfPresent(Int.self, forKey: .focusPreviewMaxChars) ?? 6
        focusPreviewMaxChars = Self.clampedFocusPreviewMaxChars(rawChars)
        focusPreviewEllipsis = try c.decodeIfPresent(Bool.self, forKey: .focusPreviewEllipsis) ?? true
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

    public static func timeString(for date: Date, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }
}
