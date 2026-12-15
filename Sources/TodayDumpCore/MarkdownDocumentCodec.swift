import Foundation

public struct ParsedMarkdownDay: Equatable, Sendable {
    public var dateKey: String
    public var big3Items: [Big3Item]
    public var inbox: [InboxItem]
    /// Preserves original YAML frontmatter (if any) when editing an existing note.
    public var frontmatterBlock: String?
    /// Preserves custom H1 header if customized externally.
    public var titleLine: String?
    /// Preserves any user-authored sections outside Big 3 / Tasks / Notes verbatim.
    public var extraTrailingContent: String?

    public init(
        dateKey: String,
        big3Items: [Big3Item] = [],
        inbox: [InboxItem] = [],
        frontmatterBlock: String? = nil,
        titleLine: String? = nil,
        extraTrailingContent: String? = nil
    ) {
        self.dateKey = dateKey
        self.big3Items = Array(big3Items.prefix(3))
        self.inbox = inbox
        self.frontmatterBlock = frontmatterBlock
        self.titleLine = titleLine
        self.extraTrailingContent = extraTrailingContent
    }
}

public enum MarkdownDocumentCodec {
    private enum SectionKind {
        case preamble
        case big3
        case tasks
        case notes
        case unmanaged
    }

    public static func parse(
        _ markdown: String,
        fallbackDateKey: String,
        referenceDate: Date = Date(),
        timeZone: TimeZone = .current
    ) -> ParsedMarkdownDay {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        var allLines = normalized.components(separatedBy: "\n")

        // 1. Extract optional YAML frontmatter
        var frontmatterBlock: String? = nil
        var detectedDateKey = fallbackDateKey
        if allLines.first == "---",
           let endIdx = allLines.dropFirst().firstIndex(of: "---") {
            let fmLines = Array(allLines[0...endIdx])
            frontmatterBlock = fmLines.joined(separator: "\n")
            for line in fmLines {
                if let dateVal = extractFrontmatterDate(line) {
                    detectedDateKey = dateVal
                }
            }
            allLines = Array(allLines[(endIdx + 1)...])
        }

        var titleLine: String? = nil
        var big3Items: [Big3Item] = []
        var taskItems: [InboxItem] = []
        var noteItems: [InboxItem] = []
        var unmanagedLines: [String] = []

        var section: SectionKind = .preamble

        for line in allLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if section == .preamble && titleLine == nil && trimmed.hasPrefix("# ") {
                titleLine = line
                continue
            }

            if let nextSection = detectSectionHeading(trimmed) {
                section = nextSection
                if nextSection == .unmanaged {
                    unmanagedLines.append(line)
                }
                continue
            }

            switch section {
            case .preamble:
                // Keep any non-empty user content before the first H2 inside unmanaged trailing notes
                if !trimmed.isEmpty {
                    unmanagedLines.append(line)
                }

            case .big3:
                if let parsed = parseTaskBullet(trimmed, fallbackDate: referenceDate, dateKey: detectedDateKey, timeZone: timeZone) {
                    if big3Items.count < 3 {
                        big3Items.append(
                            Big3Item(
                                text: parsed.text,
                                isDone: parsed.isDone,
                                reminderTime: parsed.reminderTime,
                                createdAt: parsed.timestamp,
                                completedAt: parsed.isDone ? parsed.timestamp : nil
                            )
                        )
                    }
                } else if let plain = parsePlainBullet(trimmed), !isPlaceholderLine(plain) {
                    if big3Items.count < 3 {
                        let extracted = ReminderTime.extractAtToken(from: plain)
                        if !extracted.text.isEmpty {
                            big3Items.append(Big3Item(text: extracted.text, isDone: false, reminderTime: extracted.reminder, createdAt: referenceDate))
                        }
                    }
                }

            case .tasks:
                if let parsed = parseTaskBullet(trimmed, fallbackDate: referenceDate, dateKey: detectedDateKey, timeZone: timeZone) {
                    taskItems.append(
                        InboxItem(
                            kind: .todo,
                            text: parsed.text,
                            isDone: parsed.isDone,
                            reminderTime: parsed.reminderTime,
                            createdAt: parsed.timestamp,
                            completedAt: parsed.isDone ? parsed.timestamp : nil
                        )
                    )
                } else if let plain = parsePlainBullet(trimmed), !isPlaceholderLine(plain) {
                    let extracted = ReminderTime.extractAtToken(from: plain)
                    if !extracted.text.isEmpty {
                        taskItems.append(InboxItem(kind: .todo, text: extracted.text, isDone: false, reminderTime: extracted.reminder, createdAt: referenceDate))
                    }
                }

            case .notes:
                if line.hasPrefix("  ") || line.hasPrefix("\t") {
                    // Multi-line continuation of the previous quick note
                    let continuation = line.replacingOccurrences(of: "^(  |\t)", with: "", options: .regularExpression)
                    if !noteItems.isEmpty {
                        noteItems[noteItems.count - 1].text += "\n" + continuation
                    }
                } else if let parsed = parseNoteBullet(trimmed, fallbackDate: referenceDate, dateKey: detectedDateKey, timeZone: timeZone) {
                    if !isPlaceholderLine(parsed.text) {
                        noteItems.append(
                            InboxItem(
                                kind: .note,
                                text: parsed.text,
                                isDone: false,
                                createdAt: parsed.timestamp
                            )
                        )
                    }
                } else if !trimmed.isEmpty && !isPlaceholderLine(trimmed) {
                    noteItems.append(InboxItem(kind: .note, text: trimmed, isDone: false, createdAt: referenceDate))
                }

            case .unmanaged:
                unmanagedLines.append(line)
            }
        }

        // Preserve relative order within Tasks and Notes
        let combinedInbox = taskItems + noteItems

        let extraContent = unmanagedLines
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return ParsedMarkdownDay(
            dateKey: detectedDateKey,
            big3Items: big3Items,
            inbox: combinedInbox,
            frontmatterBlock: frontmatterBlock,
            titleLine: titleLine,
            extraTrailingContent: extraContent.isEmpty ? nil : extraContent
        )
    }

    public static func render(_ day: ParsedMarkdownDay, timeZone: TimeZone = .current) -> String {
        let activeBig3 = day.big3Items
        let tasks = day.inbox.filter { $0.kind == .todo }
        let notes = day.inbox.filter { $0.kind == .note }

        var output: [String] = []

        if let existingFM = day.frontmatterBlock, !existingFM.isEmpty {
            output.append(existingFM)
        } else {
            output.append(contentsOf: [
                "---",
                "date: \(day.dateKey)",
                "type: today-dump",
                "---"
            ])
        }

        output.append("")
        output.append(day.titleLine ?? "# Today Dump · \(day.dateKey)")
        output.append("")

        output.append("## Big 3")
        for item in activeBig3 {
            let mark = item.isDone ? "x" : " "
            let reminderSuffix = item.reminderTime.map { " @\($0.formatted)" } ?? ""
            output.append("- [\(mark)] \(singleLine(item.text))\(reminderSuffix)")
        }
        output.append("")

        output.append("## Tasks")
        for item in tasks {
            let mark = item.isDone ? "x" : " "
            let reminderSuffix = item.reminderTime.map { " @\($0.formatted)" } ?? ""
            let stamp = DateKeyFormatter.timeString(for: item.createdAt, timeZone: timeZone)
            output.append("- [\(mark)] \(singleLine(item.text))\(reminderSuffix) `\(stamp)`")
        }
        output.append("")

        output.append("## Notes")
        for item in notes {
            let stamp = DateKeyFormatter.timeString(for: item.createdAt, timeZone: timeZone)
            let noteLines = item.text.components(separatedBy: .newlines)
            if let first = noteLines.first {
                output.append("- `\(stamp)` \(first)")
                for extra in noteLines.dropFirst() {
                    output.append("  \(extra)")
                }
            }
        }
        output.append("")

        if let extra = day.extraTrailingContent, !extra.isEmpty {
            output.append(extra)
            output.append("")
        }

        return output.joined(separator: "\n")
    }

    // MARK: - Private Parsing Helpers

    private static func detectSectionHeading(_ trimmed: String) -> SectionKind? {
        guard trimmed.hasPrefix("## ") else { return nil }
        let heading = String(trimmed.dropFirst(3))
            .trimmingCharacters(in: .whitespaces)
            .lowercased()

        if heading == "big 3" || heading == "big3" || heading.hasPrefix("big 3") {
            return .big3
        }
        if heading == "tasks" || heading == "todo" || heading == "todos" || heading.contains("tasks") {
            return .tasks
        }
        if heading == "notes" || heading == "quick notes" || heading.contains("notes") {
            return .notes
        }
        return .unmanaged
    }

    private static func extractFrontmatterDate(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("date:") else { return nil }
        let raw = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil else {
            return nil
        }
        return raw
    }

    private struct ParsedTask {
        let text: String
        let isDone: Bool
        let timestamp: Date
        let reminderTime: ReminderTime?
    }

    private static func parseTaskBullet(
        _ trimmed: String,
        fallbackDate: Date,
        dateKey: String,
        timeZone: TimeZone
    ) -> ParsedTask? {
        let pattern = "^[-*]\\s*\\[([ xX])\\]\\s*(.+)$"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let markRange = Range(match.range(at: 1), in: trimmed),
              let bodyRange = Range(match.range(at: 2), in: trimmed) else {
            return nil
        }

        let isDone = trimmed[markRange].lowercased() == "x"
        let rawBody = String(trimmed[bodyRange]).trimmingCharacters(in: .whitespaces)
        let (afterStamp, date1, foundStamp1) = stripTrailingTimestamp(rawBody, fallbackDate: fallbackDate, dateKey: dateKey, timeZone: timeZone)
        let extracted = ReminderTime.extractAtToken(from: afterStamp)

        let finalBody: String
        let finalDate: Date
        if !foundStamp1 {
            let (afterStamp2, date2, _) = stripTrailingTimestamp(extracted.text, fallbackDate: fallbackDate, dateKey: dateKey, timeZone: timeZone)
            finalBody = afterStamp2
            finalDate = date2
        } else {
            finalBody = extracted.text
            finalDate = date1
        }

        guard !finalBody.isEmpty else { return nil }
        return ParsedTask(text: finalBody, isDone: isDone, timestamp: finalDate, reminderTime: extracted.reminder)
    }

    private static func parsePlainBullet(_ trimmed: String) -> String? {
        guard trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") else { return nil }
        let body = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        return body.isEmpty ? nil : body
    }

    private struct ParsedNote {
        let text: String
        let timestamp: Date
    }

    private static func parseNoteBullet(
        _ trimmed: String,
        fallbackDate: Date,
        dateKey: String,
        timeZone: TimeZone
    ) -> ParsedNote? {
        guard let bulletBody = parsePlainBullet(trimmed) else { return nil }
        let pattern = "^`(\\d{2}:\\d{2})`\\s*(.*)$"
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: bulletBody, range: NSRange(bulletBody.startIndex..., in: bulletBody)),
           let timeRange = Range(match.range(at: 1), in: bulletBody),
           let textRange = Range(match.range(at: 2), in: bulletBody) {
            let hhmm = String(bulletBody[timeRange])
            let body = String(bulletBody[textRange]).trimmingCharacters(in: .whitespaces)
            let ts = combineDate(dateKey: dateKey, hhmm: hhmm, timeZone: timeZone) ?? fallbackDate
            return ParsedNote(text: body, timestamp: ts)
        }
        return ParsedNote(text: bulletBody, timestamp: fallbackDate)
    }

    private static func stripTrailingTimestamp(
        _ body: String,
        fallbackDate: Date,
        dateKey: String,
        timeZone: TimeZone
    ) -> (String, Date, Bool) {
        let pattern = "\\s+`(\\d{2}:\\d{2})`$"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let fullRange = Range(match.range, in: body),
              let timeRange = Range(match.range(at: 1), in: body) else {
            return (body, fallbackDate, false)
        }
        let hhmm = String(body[timeRange])
        let clean = String(body[..<fullRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let ts = combineDate(dateKey: dateKey, hhmm: hhmm, timeZone: timeZone) ?? fallbackDate
        return (clean, ts, true)
    }

    private static func combineDate(dateKey: String, hhmm: String, timeZone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: "\(dateKey) \(hhmm)")
    }

    private static func isPlaceholderLine(_ text: String) -> Bool {
        text.hasPrefix("_") && text.hasSuffix("_") && text.count >= 4
    }

    private static func singleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " ")
    }
}

public enum RoutineDocumentCodec {
    public static func parse(_ markdown: String) -> [RoutineItem] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")

        // Skip optional YAML frontmatter
        if lines.first == "---",
           let endIdx = lines.dropFirst().firstIndex(of: "---") {
            lines = Array(lines[(endIdx + 1)...])
        }

        var items: [RoutineItem] = []
        let taskRegex = try? NSRegularExpression(pattern: "^[-*]\\s*\\[[ xX]\\]\\s*(.+)$")
        let stampRegex = try? NSRegularExpression(pattern: "\\s+`\\d{2}:\\d{2}`$")

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }

            var rawBody: String? = nil
            if let taskRegex,
               let match = taskRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let bodyRange = Range(match.range(at: 1), in: trimmed) {
                rawBody = String(trimmed[bodyRange]).trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                rawBody = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }

            guard var body = rawBody, !body.isEmpty else { continue }

            if let stampRegex,
               let match = stampRegex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
               let fullRange = Range(match.range, in: body) {
                body = String(body[..<fullRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            }

            let extracted = ReminderTime.extractAtToken(from: body)
            guard !extracted.text.isEmpty else { continue }
            items.append(RoutineItem(text: extracted.text, reminderTime: extracted.reminder))
        }

        return items
    }

    public static func render(_ items: [RoutineItem]) -> String {
        var output: [String] = [
            "---",
            "type: today-dump-routines",
            "---",
            "",
            "# Daily Routines",
            ""
        ]

        for item in items {
            let cleanText = item.text.replacingOccurrences(of: "\n", with: " ")
            let reminderSuffix = item.reminderTime.map { " @\($0.formatted)" } ?? ""
            output.append("- [ ] \(cleanText)\(reminderSuffix)")
        }
        output.append("")

        return output.joined(separator: "\n")
    }
}
