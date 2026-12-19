import AppKit
import Foundation
import Security
import TodayDumpCore

/// In-app updater: downloads the release ZIP, checks it is signed by the same Developer ID team
/// as the running app, swaps the bundle in place and relaunches.
enum AppInstaller {
    enum Phase: Sendable {
        case downloading(Double?)
        case verifying
        case installing
    }

    enum InstallError: Error {
        case network
        case badSignature
        case notWritable
        case badPackage
    }

    static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.todaydump.app"

    /// Team ID of the running app's Developer ID signature; nil for ad-hoc / unsigned dev builds,
    /// which therefore never self-update (they fall back to the manual download).
    static func runningTeamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    static var canSelfUpdate: Bool { runningTeamID() != nil }

    /// Downloads, verifies and installs `release` over the running app. Returns the installed app's URL.
    static func install(
        _ release: AppRelease,
        teamID: String,
        onPhase: @escaping @Sendable (Phase) -> Void
    ) async throws -> URL {
        guard let zipURL = release.zipURL else { throw InstallError.badPackage }
        let fm = FileManager.default
        let target = Bundle.main.bundleURL

        guard fm.isWritableFile(atPath: target.deletingLastPathComponent().path),
              fm.isWritableFile(atPath: target.path) else {
            throw InstallError.notWritable
        }

        // Same volume as the app, so the final swap is an atomic rename.
        let workDir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: workDir) }

        onPhase(.downloading(nil))
        let archive = workDir.appendingPathComponent("update.zip")
        try await download(zipURL, to: archive) { fraction in
            onPhase(.downloading(fraction))
        }

        onPhase(.verifying)
        let unpacked = workDir.appendingPathComponent("unpacked", isDirectory: true)
        try await unzip(archive, into: unpacked)
        guard let newApp = try fm.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else {
            throw InstallError.badPackage
        }
        try verifySignature(of: newApp, teamID: teamID)
        let plist = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist"))
        guard plist?["CFBundleIdentifier"] as? String == bundleIdentifier,
              plist?["CFBundleShortVersionString"] as? String == release.version else {
            throw InstallError.badPackage
        }

        onPhase(.installing)
        do {
            _ = try fm.replaceItemAt(target, withItemAt: newApp)
        } catch {
            throw InstallError.notWritable
        }
        return target
    }

    /// Opens the freshly installed copy once this process has exited.
    @MainActor
    static func relaunch(_ appURL: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c",
            "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
            "relaunch", String(pid), appURL.path
        ]
        try? task.run()
        NSApp.terminate(nil)
    }

    // MARK: - Steps

    private static func verifySignature(of appURL: URL, teamID: String) throws {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(appURL as CFURL, [], &staticCode) == errSecSuccess, let staticCode else {
            throw InstallError.badSignature
        }
        // Developer ID chain, our bundle ID, and the same team that signed the running app.
        let requirementText = "anchor apple generic and identifier \"\(bundleIdentifier)\" and certificate leaf[subject.OU] = \"\(teamID)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess,
              let requirement else {
            throw InstallError.badSignature
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(staticCode, flags, requirement) == errSecSuccess else {
            throw InstallError.badSignature
        }
    }

    private static func unzip(_ archive: URL, into directory: URL) async throws {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", archive.path, directory.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw InstallError.badPackage }
        }.value
    }

    private static func download(
        _ url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let delegate = DownloadDelegate(destination: destination, onProgress: onProgress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            delegate.continuation = continuation
            var request = URLRequest(url: url, timeoutInterval: 60)
            request.setValue("TodayDump-Updater", forHTTPHeaderField: "User-Agent")
            session.downloadTask(with: request).resume()
        }
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let destination: URL
    let onProgress: @Sendable (Double) -> Void
    var continuation: CheckedContinuation<Void, Error>?
    private var movedFile = false

    init(destination: URL, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The temp file is deleted as soon as this returns, so move it now.
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return
        }
        movedFile = (try? FileManager.default.moveItem(at: location, to: destination)) != nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error == nil, movedFile {
            continuation?.resume()
        } else {
            continuation?.resume(throwing: AppInstaller.InstallError.network)
        }
        continuation = nil
    }
}
