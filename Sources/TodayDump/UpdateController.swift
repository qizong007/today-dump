import AppKit
import Observation
import TodayDumpCore

/// Checks GitHub Releases for a newer Today Dump.
/// Runs quietly at launch and then about once a day; announces each new version once.
@MainActor
@Observable
final class UpdateController {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppRelease)
        case failed
    }

    private(set) var state: State = .idle

    var availableRelease: AppRelease? {
        if case let .available(release) = state { return release }
        return nil
    }

    let currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"

    @ObservationIgnored private let l10n: () -> L10n
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let lastCheckKey = "update.lastCheckAt"
    private static let announcedVersionKey = "update.announcedVersion"
    private static let autoCheckInterval: TimeInterval = 24 * 60 * 60

    init(l10n: @escaping () -> L10n) {
        self.l10n = l10n
    }

    /// Starts background checks: shortly after launch, then re-evaluated every few hours.
    func startAutomaticChecks() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.checkInBackgroundIfDue()
        }
        timer?.invalidate()
        let timer = Timer(timeInterval: 3 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkInBackgroundIfDue() }
        }
        timer.tolerance = 10 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func checkInBackgroundIfDue() {
        if let last = defaults.object(forKey: Self.lastCheckKey) as? Date,
           Date().timeIntervalSince(last) < Self.autoCheckInterval {
            return
        }
        Task { await check(userInitiated: false) }
    }

    /// Manual check from the menu or Settings: always reports the outcome.
    func checkNow() {
        Task { await check(userInitiated: true) }
    }

    private func check(userInitiated: Bool) async {
        if state == .checking { return }
        state = .checking
        do {
            let release = try await UpdateChecker.fetchLatestRelease(currentVersion: currentVersion)
            defaults.set(Date(), forKey: Self.lastCheckKey)
            if UpdateChecker.isNewer(release.version, than: currentVersion) {
                state = .available(release)
                let alreadyAnnounced = defaults.string(forKey: Self.announcedVersionKey) == release.version
                if userInitiated || !alreadyAnnounced {
                    defaults.set(release.version, forKey: Self.announcedVersionKey)
                    presentAvailable(release)
                }
            } else {
                state = .upToDate
                if userInitiated { presentUpToDate() }
            }
        } catch {
            state = .failed
            if userInitiated { presentFailed() }
        }
    }

    // MARK: - Alerts

    func presentAvailable(_ release: AppRelease) {
        let t = l10n()
        let alert = NSAlert()
        alert.messageText = t.updateAvailableTitle(release.version)
        alert.informativeText = t.updateAvailableBody(
            current: currentVersion,
            notes: Self.trimmedNotes(release.localizedNotes(for: t.lang))
        )
        alert.alertStyle = .informational
        alert.addButton(withTitle: t.updateDownloadButton)
        alert.addButton(withTitle: t.updateViewReleaseButton)
        alert.addButton(withTitle: t.updateLaterButton)
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(release.dmgURL ?? release.pageURL)
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(release.pageURL)
        default:
            break
        }
    }

    private func presentUpToDate() {
        let t = l10n()
        let alert = NSAlert()
        alert.messageText = t.updateUpToDateTitle
        alert.informativeText = t.updateUpToDateBody(currentVersion)
        alert.addButton(withTitle: t.okButton)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func presentFailed() {
        let t = l10n()
        let alert = NSAlert()
        alert.messageText = t.updateFailedTitle
        alert.informativeText = t.updateFailedBody
        alert.alertStyle = .warning
        alert.addButton(withTitle: t.okButton)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    /// Keeps the alert compact: markdown markers stripped, long notes cut.
    private static func trimmedNotes(_ notes: String) -> String {
        let plain = notes
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
        let limit = 600
        guard plain.count > limit else { return plain }
        return String(plain.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
