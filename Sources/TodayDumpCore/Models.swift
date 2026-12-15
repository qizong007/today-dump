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

public struct ReminderTime: Codable, Equatable, Hashable, Comparable, Sendable {
    public let hour: Int
    public let minute: Int

    public init?(hour: Int, minute: Int) {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        self.hour = hour
        self.minute = minute
    }

    public var formatted: String {
        String(format: "%02d:%02d", hour, minute)
    }

    public var minutesSinceMidnight: Int {
        hour * 60 + minute
    }

    public static func < (lhs: ReminderTime, rhs: ReminderTime) -> Bool {
        lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
    }

    public func date(on dateKey: String, timeZone: TimeZone) -> Date? {
        let parts = dateKey.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal.date(from: DateComponents(
            timeZone: timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: 0
        ))
    }

    /// Parses direct time input from a reminder editor:
    /// `10:00`, `9:30`, `10：00`, `1000`, `930`, `10`, `10点`, `10点半`, `10点30`, `10点30分`, optional leading `@`.
    public static func parseInput(_ raw: String) -> ReminderTime? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("@") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        guard !s.isEmpty else { return nil }

        // Normalize full-width colon to ASCII colon
        s = s.replacingOccurrences(of: "：", with: ":")

        // Chinese phrasing: "10点", "10点半", "10点30", "10点30分", "9点05分"
        if let regex = try? NSRegularExpression(pattern: "^(\\d{1,2})\\s*[点點]\\s*(半|(\\d{1,2})\\s*分?)?$"),
           let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let hourRange = Range(match.range(at: 1), in: s),
           let h = Int(s[hourRange]) {
            if let suffixRange = Range(match.range(at: 2), in: s) {
                let suffix = String(s[suffixRange])
                if suffix == "半" {
                    return ReminderTime(hour: h, minute: 30)
                }
                if let minRange = Range(match.range(at: 3), in: s), let m = Int(s[minRange]) {
                    return ReminderTime(hour: h, minute: m)
                }
            }
            return ReminderTime(hour: h, minute: 0)
        }

        // Colon format: "9:30", "10:00"
        if let regex = try? NSRegularExpression(pattern: "^(\\d{1,2}):(\\d{2})$"),
           let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let hRange = Range(match.range(at: 1), in: s),
           let mRange = Range(match.range(at: 2), in: s),
           let h = Int(s[hRange]),
           let m = Int(s[mRange]) {
            return ReminderTime(hour: h, minute: m)
        }

        // Pure digits: "10" -> 10:00, "930" -> 09:30, "1030" -> 10:30
        if s.allSatisfy(\.isNumber) {
            switch s.count {
            case 1, 2:
                if let h = Int(s) {
                    return ReminderTime(hour: h, minute: 0)
                }
            case 3:
                if let h = Int(s.prefix(1)), let m = Int(s.suffix(2)) {
                    return ReminderTime(hour: h, minute: m)
                }
            case 4:
                if let h = Int(s.prefix(2)), let m = Int(s.suffix(2)) {
                    return ReminderTime(hour: h, minute: m)
                }
            default:
                break
            }
        }

        return nil
    }

    /// Extracts an inline `@HH:mm` / `@H:mm` / `@HH：mm` / `@HH` reminder token from text.
    /// Avoids false positives on emails (`alice@12.com`), invalid times (`@25:00`, `@10:99`), or numbers (`@100`).
    public static func extractAtToken(from raw: String) -> (text: String, reminder: ReminderTime?) {
        let pattern = "(?<![A-Za-z0-9._%+-])@([01]?\\d|2[0-3])(?:[:：]([0-5]\\d))?(?![A-Za-z0-9._:/：-])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return (raw.trimmingCharacters(in: .whitespacesAndNewlines), nil)
        }
        let matches = regex.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
        guard let match = matches.last,
              let fullRange = Range(match.range, in: raw),
              let hourRange = Range(match.range(at: 1), in: raw),
              let hour = Int(raw[hourRange]) else {
            return (raw.trimmingCharacters(in: .whitespacesAndNewlines), nil)
        }

        let minute: Int
        if let minRange = Range(match.range(at: 2), in: raw), let parsedMin = Int(raw[minRange]) {
            minute = parsedMin
        } else {
            minute = 0
        }

        guard let reminder = ReminderTime(hour: hour, minute: minute) else {
            return (raw.trimmingCharacters(in: .whitespacesAndNewlines), nil)
        }

        var updated = raw
        updated.removeSubrange(fullRange)
        // Collapse consecutive spaces on the same line caused by removing the token
        let collapsed = updated
            .replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (collapsed, reminder)
    }

    /// Computes a ReminderTime offset from `date` in `timeZone` (clamped to 23:59 of the same day).
    public static func adding(minutes: Int, to date: Date, timeZone: TimeZone) -> ReminderTime {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute], from: date)
        let baseMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let targetMinutes = min(23 * 60 + 59, max(0, baseMinutes + minutes))
        return ReminderTime(hour: targetMinutes / 60, minute: targetMinutes % 60) ?? ReminderTime(hour: 23, minute: 59)!
    }

    /// Detects an active trailing `@...` reminder mention while the user is typing
    /// (e.g. `"开会 @"`, `"开会 @14"`, `"开会 @14:"`, `"开会 @14:30"`). Ignores emails (`alice@`).
    public static func activeMention(in raw: String) -> ReminderMentionMatch? {
        let pattern = "(?<![A-Za-z0-9._%+-])@([0-9:：点點半分]{0,6})$"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let fullRange = Range(match.range, in: raw),
              let queryRange = Range(match.range(at: 1), in: raw) else {
            return nil
        }

        let query = String(raw[queryRange])
        let normalized = query.replacingOccurrences(of: "：", with: ":")
        let isComplete = normalized.range(of: "^([01]?\\d|2[0-3]):[0-5]\\d$", options: .regularExpression) != nil
        return ReminderMentionMatch(tokenRange: fullRange, query: query, isCompleteClockTime: isComplete)
    }

    /// Generates 4 smart reminder time suggestions for an active `@` mention query:
    /// - Empty query (`@`): `+15m`, `+30m`, `+60m`, and next whole hour.
    /// - Digit/hour query (`@6`, `@06`, `@14`, `@6:`): `HH:00`, `HH:15`, `HH:30`, `HH:45`.
    public static func suggestions(
        forQuery rawQuery: String,
        now: Date,
        timeZone: TimeZone,
        limit: Int = 4
    ) -> [ReminderSuggestion] {
        let q = rawQuery
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "：", with: ":")

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute], from: now)
        let nowHour = comps.hour ?? 0

        var results: [ReminderSuggestion] = []
        var seen = Set<ReminderTime>()

        func appendUnique(_ time: ReminderTime?, kind: ReminderSuggestion.Kind = .exact, subtitle: String? = nil) {
            guard let time, !seen.contains(time) else { return }
            seen.insert(time)
            results.append(ReminderSuggestion(time: time, kind: kind, subtitle: subtitle))
        }

        if q.isEmpty {
            appendUnique(ReminderTime.adding(minutes: 15, to: now, timeZone: timeZone), kind: .relative(minutes: 15), subtitle: "+15m")
            appendUnique(ReminderTime.adding(minutes: 30, to: now, timeZone: timeZone), kind: .relative(minutes: 30), subtitle: "+30m")
            appendUnique(ReminderTime.adding(minutes: 60, to: now, timeZone: timeZone), kind: .relative(minutes: 60), subtitle: "+60m")

            var nextHour = nowHour + 1
            while nextHour <= 23 {
                if let candidate = ReminderTime(hour: nextHour, minute: 0), !seen.contains(candidate) {
                    appendUnique(candidate, kind: .nextHour, subtitle: nil)
                    break
                }
                nextHour += 1
            }
            if results.count < 4, let endOfDay = ReminderTime(hour: 23, minute: 59), !seen.contains(endOfDay) {
                appendUnique(endOfDay, kind: .nextHour, subtitle: nil)
            }
            return Array(results.prefix(limit))
        }

        // Colon format: "6:", "06:", "14:", "14:2", "14:30"
        if q.contains(":") {
            let parts = q.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 2, let h = Int(parts[0]), (0...23).contains(h) {
                let minPart = String(parts[1])
                if minPart.isEmpty {
                    for m in [0, 15, 30, 45] {
                        appendUnique(ReminderTime(hour: h, minute: m))
                    }
                } else if minPart.count == 1, let d = Int(minPart), (0...5).contains(d) {
                    appendUnique(ReminderTime(hour: h, minute: d * 10))
                    appendUnique(ReminderTime(hour: h, minute: d * 10 + 5))
                } else if minPart.count == 2, let m = Int(minPart), (0...59).contains(m) {
                    appendUnique(ReminderTime(hour: h, minute: m))
                }
            }
            return Array(results.prefix(limit))
        }

        // Chinese phrasing: "6点", "10点半", "10点30"
        if q.contains("点") || q.contains("點") {
            if let exact = ReminderTime.parseInput(q) {
                appendUnique(exact)
                if q.hasSuffix("点") || q.hasSuffix("點") {
                    for m in [15, 30, 45] {
                        appendUnique(ReminderTime(hour: exact.hour, minute: m))
                    }
                }
            }
            return Array(results.prefix(limit))
        }

        // Pure digit queries
        if q.allSatisfy(\.isNumber) {
            switch q.count {
            case 1, 2:
                if let h = Int(q), (0...23).contains(h) {
                    for m in [0, 15, 30, 45] {
                        appendUnique(ReminderTime(hour: h, minute: m))
                    }
                }

            case 3:
                if let h2 = Int(q.prefix(2)), (0...23).contains(h2),
                   let mTens = Int(q.suffix(1)), (0...5).contains(mTens) {
                    appendUnique(ReminderTime(hour: h2, minute: mTens * 10))
                    appendUnique(ReminderTime(hour: h2, minute: mTens * 10 + 5))
                }
                if let h1 = Int(q.prefix(1)), let m2 = Int(q.suffix(2)), (0...59).contains(m2) {
                    appendUnique(ReminderTime(hour: h1, minute: m2))
                }

            case 4:
                if let exact = ReminderTime.parseInput(q) {
                    appendUnique(exact)
                }

            default:
                break
            }
        }

        return Array(results.prefix(limit))
    }
}

public struct ReminderMentionMatch: Equatable, Sendable {
    public let tokenRange: Range<String.Index>
    public let query: String
    public let isCompleteClockTime: Bool

    public init(tokenRange: Range<String.Index>, query: String, isCompleteClockTime: Bool) {
        self.tokenRange = tokenRange
        self.query = query
        self.isCompleteClockTime = isCompleteClockTime
    }
}

public struct ReminderSuggestion: Equatable, Hashable, Identifiable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        case relative(minutes: Int)
        case nextHour
        case exact
    }

    public let time: ReminderTime
    public let kind: Kind
    public let subtitle: String?

    public var id: String { "\(time.formatted)|\(subtitle ?? "")|\(kind)" }

    public init(time: ReminderTime, kind: Kind = .exact, subtitle: String? = nil) {
        self.time = time
        self.kind = kind
        self.subtitle = subtitle
    }
}

public struct RoutineItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var text: String
    public var reminderTime: ReminderTime?

    public init(
        id: UUID = UUID(),
        text: String,
        reminderTime: ReminderTime? = nil
    ) {
        self.id = id
        self.text = text
        self.reminderTime = reminderTime
    }
}

public struct ActiveReminder: Equatable, Identifiable, Sendable {
    public enum Target: Equatable, Hashable, Sendable {
        case big3(UUID)
        case inbox(UUID)
    }

    public let target: Target
    public let itemID: UUID
    public let isBig3: Bool
    public let text: String
    public let reminderTime: ReminderTime
    public let triggerDate: Date

    public var id: String {
        "\(isBig3 ? "big3" : "inbox"):\(itemID.uuidString):\(reminderTime.formatted)"
    }

    public init(
        target: Target,
        itemID: UUID,
        isBig3: Bool,
        text: String,
        reminderTime: ReminderTime,
        triggerDate: Date
    ) {
        self.target = target
        self.itemID = itemID
        self.isBig3 = isBig3
        self.text = text
        self.reminderTime = reminderTime
        self.triggerDate = triggerDate
    }
}

public struct Big3Item: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var text: String
    public var isDone: Bool
    public var isFocused: Bool
    public var sourceKind: InboxKind
    public var reminderTime: ReminderTime?
    public var createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        text: String,
        isDone: Bool = false,
        isFocused: Bool = false,
        sourceKind: InboxKind = .todo,
        reminderTime: ReminderTime? = nil,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.text = text
        self.isDone = isDone
        self.isFocused = isDone ? false : isFocused
        self.sourceKind = sourceKind
        self.reminderTime = reminderTime
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}

public struct InboxItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var kind: InboxKind
    public var text: String
    public var isDone: Bool
    public var reminderTime: ReminderTime?
    public var createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        kind: InboxKind,
        text: String,
        isDone: Bool = false,
        reminderTime: ReminderTime? = nil,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.isDone = isDone
        self.reminderTime = kind == .todo ? reminderTime : nil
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
    /// Dismissed reminder signatures for the active day so reloads / restarts don't re-alert.
    public var dismissedReminderDateKey: String?
    public var dismissedReminderKeys: [String]
    /// Last date key on which daily routine templates were auto-injected into today's tasks.
    public var appliedRoutineDateKey: String?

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
        focusPreviewEllipsis: Bool = true,
        dismissedReminderDateKey: String? = nil,
        dismissedReminderKeys: [String] = [],
        appliedRoutineDateKey: String? = nil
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
        self.dismissedReminderDateKey = dismissedReminderDateKey
        self.dismissedReminderKeys = dismissedReminderKeys
        self.appliedRoutineDateKey = appliedRoutineDateKey
    }

    public static func clampedFocusPreviewMaxChars(_ value: Int) -> Int {
        min(max(value, 2), 20)
    }

    private enum CodingKeys: String, CodingKey {
        case triggerMode, hotKeyPreset, language, timeZoneIdentifier, hoverDwellMilliseconds
        case midnightResetEnabled, showAmbientDots, playSubtleSound
        case storagePath, handledCarryoverDateKey, focusedBig3DateKey, focusedBig3Text
        case focusPreviewMaxChars, focusPreviewEllipsis
        case dismissedReminderDateKey, dismissedReminderKeys
        case appliedRoutineDateKey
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
        dismissedReminderDateKey = try c.decodeIfPresent(String.self, forKey: .dismissedReminderDateKey)
        dismissedReminderKeys = try c.decodeIfPresent([String].self, forKey: .dismissedReminderKeys) ?? []
        appliedRoutineDateKey = try c.decodeIfPresent(String.self, forKey: .appliedRoutineDateKey)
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
