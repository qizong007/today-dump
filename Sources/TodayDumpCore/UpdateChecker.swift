import Foundation

/// A published GitHub release of Today Dump.
public struct AppRelease: Equatable, Sendable {
    /// Version without the leading "v", e.g. "0.1.3".
    public let version: String
    public let pageURL: URL
    /// Direct download of the macOS DMG, when the release has one.
    public let dmgURL: URL?
    /// The notarized `.app` zipped up; what the in-app updater downloads and installs.
    public let zipURL: URL?
    public let notes: String

    public init(version: String, pageURL: URL, dmgURL: URL?, zipURL: URL? = nil, notes: String) {
        self.version = version
        self.pageURL = pageURL
        self.dmgURL = dmgURL
        self.zipURL = zipURL
        self.notes = notes
    }

    /// Release notes are written Chinese first, then English, split by a `---` line.
    public func localizedNotes(for lang: ResolvedLanguage) -> String {
        let parts = notes
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n---\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard parts.count >= 2 else { return parts.first ?? "" }
        return lang == .en ? parts[1] : parts[0]
    }

    /// Notes for the in-app update prompt: the manual install paragraph (drag the `.dmg`…) is dropped,
    /// since the app installs itself, and markdown is flattened to plain text with `•` bullets.
    public func promptNotes(for lang: ResolvedLanguage) -> String {
        localizedNotes(for: lang)
            .components(separatedBy: "\n\n")
            .filter { !$0.contains(".dmg") }
            .joined(separator: "\n\n")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .components(separatedBy: "\n")
            .map { $0.hasPrefix("- ") ? "• " + $0.dropFirst(2) : $0 }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum UpdateChecker {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/qizong007/today-dump/releases/latest")!

    public enum CheckError: Error, Equatable {
        case badResponse(Int)
        case malformed
    }

    /// True when `candidate` is a strictly higher dotted version than `current` ("v" prefixes allowed).
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = components(candidate)
        let b = components(current)
        guard !a.isEmpty else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func components(_ version: String) -> [Int] {
        var v = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.first == "v" || v.first == "V" { v.removeFirst() }
        // Ignore pre-release / build suffixes such as "0.2.0-beta".
        let core = v.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? v
        return core.split(separator: ".").compactMap { Int($0) }
    }

    /// Parses the GitHub `releases/latest` JSON.
    public static func parseRelease(_ data: Data) throws -> AppRelease {
        struct Payload: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
            }
            let tag_name: String
            let html_url: URL
            let body: String?
            let assets: [Asset]
            let draft: Bool?
            let prerelease: Bool?
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw CheckError.malformed
        }
        var version = payload.tag_name
        if version.first == "v" || version.first == "V" { version.removeFirst() }
        let dmg = payload.assets.first { $0.name.lowercased().hasSuffix(".dmg") }?.browser_download_url
        let zip = payload.assets.first { $0.name.lowercased().hasSuffix(".zip") }?.browser_download_url
        return AppRelease(version: version, pageURL: payload.html_url, dmgURL: dmg, zipURL: zip, notes: payload.body ?? "")
    }

    public static func fetchLatestRelease(currentVersion: String, session: URLSession = .shared) async throws -> AppRelease {
        var request = URLRequest(url: latestReleaseURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("TodayDump/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CheckError.badResponse(http.statusCode)
        }
        return try parseRelease(data)
    }
}
