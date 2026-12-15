import AppKit
import SwiftUI
import TodayDumpCore
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var store: DumpStore
    let onHotKeyChanged: (HotKeyPreset) -> Void
    let onTriggerModeChanged: () -> Void

    @State private var launchAtLogin: Bool = LaunchAtLogin.isEnabled

    var body: some View {
        Form {
            Section("Markdown 存储") {
                HStack(spacing: 8) {
                    if let vault = store.detectedObsidianVault {
                        ObsidianGemIcon(size: 14)
                            .help("已自动识别 Vault：\(vault.vaultName)")
                    } else {
                        Image(systemName: store.settings.storageMode == .dailyFolder ? "folder" : "doc.text")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Text(displayPath)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    Spacer()

                    Button {
                        revealInFinder()
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.borderless)
                    .help("在 Finder 中显示")
                }

                HStack(spacing: 8) {
                    Button("选择文件夹…") {
                        chooseFolder()
                    }
                    Button("关联单个 .md…") {
                        chooseSingleMarkdownFile()
                    }
                    Spacer()
                    if isCustomLocation {
                        Button("恢复默认") {
                            confirmAndSwitchFolder(to: AppSettings.defaultDocumentsFolderPath())
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Section("通用") {
                Picker("唤出方式", selection: $store.settings.triggerMode) {
                    ForEach(TriggerMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .onChange(of: store.settings.triggerMode) { _, _ in
                    onTriggerModeChanged()
                }

                Picker("全局快捷键", selection: $store.settings.hotKeyPreset) {
                    ForEach(HotKeyPreset.allCases) { preset in
                        Text(preset.displayTitle).tag(preset)
                    }
                }
                .onChange(of: store.settings.hotKeyPreset) { _, newValue in
                    onHotKeyChanged(newValue)
                }

                Toggle("登录时自动启动", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        if !LaunchAtLogin.setEnabled(enabled) {
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 430, height: 278)
    }

    private var displayPath: String {
        let home = NSHomeDirectory()
        if store.settings.storagePath.hasPrefix(home) {
            return "~" + store.settings.storagePath.dropFirst(home.count)
        }
        return store.settings.storagePath
    }

    private var isCustomLocation: Bool {
        store.settings.storageMode != .dailyFolder
            || store.settings.storagePath != AppSettings.defaultDocumentsFolderPath()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择 Markdown 文件夹"
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            confirmAndSwitchFolder(to: url.path)
        }
    }

    private func confirmAndSwitchFolder(to newPath: String) {
        let normalizedNew = URL(fileURLWithPath: newPath, isDirectory: true).standardizedFileURL.path
        let normalizedOld = store.activeStorageDirectoryURL.standardizedFileURL.path
        guard normalizedNew != normalizedOld || store.settings.storageMode != .dailyFolder else {
            return
        }

        let existingNotes = store.markdownFilesInCurrentFolder()
        guard !existingNotes.isEmpty else {
            store.switchDailyFolder(to: newPath, migrateFiles: false)
            return
        }

        let alert = NSAlert()
        alert.messageText = "是否将现有 \(existingNotes.count) 份笔记一并带到新目录？"
        alert.informativeText = "目标目录已有同名文件时会自动保留，不会被覆盖。"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "一并迁移")
        alert.addButton(withTitle: "仅切换目录")
        alert.addButton(withTitle: "取消")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            store.switchDailyFolder(to: newPath, migrateFiles: true)
        case .alertSecondButtonReturn:
            store.switchDailyFolder(to: newPath, migrateFiles: false)
        default:
            break
        }
    }

    private func chooseSingleMarkdownFile() {
        let panel = NSOpenPanel()
        panel.title = "选择要关联的 Markdown 文件"
        panel.prompt = "关联"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]

        if panel.runModal() == .OK, let url = panel.url {
            store.setSingleMarkdownFile(path: url.path)
        }
    }

    private func revealInFinder() {
        let fileURL = store.activeMarkdownFileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(store.activeStorageDirectoryURL)
        }
    }
}
