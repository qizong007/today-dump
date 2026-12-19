import AppKit
import Observation
import SwiftUI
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
    private(set) var isInstalling = false
    @ObservationIgnored private let installProgress = UpdateInstallProgress()
    @ObservationIgnored private var progressWindow: NSWindow?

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
        guard !isInstalling else {
            progressWindow?.makeKeyAndOrderFront(nil)
            return
        }
        let t = l10n()
        let teamID = AppInstaller.runningTeamID()
        // Self-update needs a Developer ID–signed build and a ZIP asset; otherwise fall back to the DMG.
        let canInstall = teamID != nil && release.zipURL != nil

        let alert = NSAlert()
        alert.messageText = t.updateAvailableTitle(release.version)
        alert.informativeText = t.updateAvailableBody(
            current: currentVersion,
            notes: Self.trimmedNotes(release.promptNotes(for: t.lang))
        )
        alert.alertStyle = .informational
        alert.addButton(withTitle: canInstall ? t.updateInstallButton : t.updateDownloadButton)
        alert.addButton(withTitle: t.updateViewReleaseButton)
        alert.addButton(withTitle: t.updateLaterButton)
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if canInstall, let teamID {
                install(release, teamID: teamID)
            } else {
                NSWorkspace.shared.open(release.dmgURL ?? release.pageURL)
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(release.pageURL)
        default:
            break
        }
    }

    // MARK: - In-app install

    private func install(_ release: AppRelease, teamID: String) {
        guard !isInstalling else { return }
        isInstalling = true
        let t = l10n()
        installProgress.title = t.updateInstallingTitle(release.version)
        installProgress.phase = t.updatePhaseDownloading
        installProgress.fraction = nil
        showProgressWindow()

        let progress = installProgress
        Task { [weak self] in
            do {
                let installed = try await AppInstaller.install(release, teamID: teamID) { phase in
                    Task { @MainActor in
                        switch phase {
                        case let .downloading(fraction):
                            progress.phase = t.updatePhaseDownloading
                            progress.fraction = fraction
                        case .verifying:
                            progress.phase = t.updatePhaseVerifying
                            progress.fraction = nil
                        case .installing:
                            progress.phase = t.updatePhaseInstalling
                            progress.fraction = nil
                        }
                    }
                }
                progress.phase = t.updatePhaseRelaunching
                progress.fraction = 1
                try? await Task.sleep(for: .milliseconds(500))
                AppInstaller.relaunch(installed)
            } catch {
                guard let self else { return }
                self.isInstalling = false
                self.progressWindow?.close()
                self.progressWindow = nil
                self.presentInstallFailed(error, release: release)
            }
        }
    }

    private func showProgressWindow() {
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 96),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: UpdateInstallProgressView(progress: installProgress))
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        progressWindow = window
    }

    private func presentInstallFailed(_ error: Error, release: AppRelease) {
        let t = l10n()
        let reason: String = switch error as? AppInstaller.InstallError {
        case .badSignature: t.updateErrorSignature
        case .notWritable: t.updateErrorNotWritable
        case .badPackage: t.updateErrorPackage
        case .network, nil: t.updateErrorNetwork
        }
        let alert = NSAlert()
        alert.messageText = t.updateInstallFailedTitle
        alert.informativeText = t.updateInstallFailedBody(reason)
        alert.alertStyle = .warning
        alert.addButton(withTitle: t.updateDownloadButton)
        alert.addButton(withTitle: t.updateLaterButton)
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(release.dmgURL ?? release.pageURL)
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

    /// Keeps the alert compact: long notes are cut.
    private static func trimmedNotes(_ plain: String) -> String {
        let limit = 600
        guard plain.count > limit else { return plain }
        return String(plain.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}

@MainActor
@Observable
final class UpdateInstallProgress {
    var title: String = ""
    var phase: String = ""
    /// nil = indeterminate.
    var fraction: Double?
}

private struct UpdateInstallProgressView: View {
    let progress: UpdateInstallProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(progress.title)
                .font(.system(size: 13, weight: .semibold))
            if let fraction = progress.fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Text(progress.phase)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .frame(width: 320, alignment: .leading)
    }
}
