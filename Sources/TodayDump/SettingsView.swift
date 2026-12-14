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
            Section("Markdown 数据源（唯一份，与 Obsidian 双向同步）") {
                Picker("存储方式", selection: Binding(
                    get: { store.settings.storageMode },
                    set: { newMode in
                        if newMode == .dailyFolder {
                            if store.settings.storageMode == .singleFile {
                                let parent = URL(fileURLWithPath: store.settings.storagePath).deletingLastPathComponent().path
                                store.setDailyFolder(path: parent)
                            }
                        } else {
                            if store.settings.storageMode == .dailyFolder {
                                store.setSingleMarkdownFile(path: store.activeMarkdownFileURL.path)
                            }
                        }
                    }
                )) {
                    ForEach(StorageMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Text(store.settings.storageMode.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text(store.settings.storagePath)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    Text(syncStatusSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    if store.settings.storageMode == .dailyFolder {
                        Button("选择文件夹 / Obsidian 目录…") {
                            chooseFolder()
                        }
                    } else {
                        Button("关联现有 .md 文件…") {
                            chooseExistingMarkdownFile()
                        }
                        Button("新建 .md 文件…") {
                            createNewMarkdownFile()
                        }
                    }

                    Spacer()

                    Button("在 Finder 中打开") {
                        revealInFinder()
                    }
                }

                if store.settings.storagePath != AppSettings.defaultDocumentsFolderPath() || store.settings.storageMode != .dailyFolder {
                    Button("恢复默认目录（~/Documents/TodayDump）") {
                        store.setDailyFolder(path: AppSettings.defaultDocumentsFolderPath())
                    }
                    .font(.caption)
                }
            }

            Section("唤出与刘海") {
                Picker("唤出方式", selection: $store.settings.triggerMode) {
                    ForEach(TriggerMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .onChange(of: store.settings.triggerMode) { _, _ in
                    onTriggerModeChanged()
                }

                Text(store.settings.triggerMode.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if store.settings.triggerMode == .hoverAndShortcut {
                    HStack {
                        Text("悬停防误触延迟")
                        Spacer()
                        Slider(
                            value: Binding(
                                get: { Double(store.settings.hoverDwellMilliseconds) },
                                set: { store.settings.hoverDwellMilliseconds = Int($0) }
                            ),
                            in: 100...400,
                            step: 20
                        )
                        .frame(width: 140)
                        Text("\(store.settings.hoverDwellMilliseconds) ms")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                Picker("全局快捷键", selection: $store.settings.hotKeyPreset) {
                    ForEach(HotKeyPreset.allCases) { preset in
                        Text(preset.displayTitle).tag(preset)
                    }
                }
                .onChange(of: store.settings.hotKeyPreset) { _, newValue in
                    onHotKeyChanged(newValue)
                }

                Toggle("收起时在刘海右侧显示 Big 3 微光圆点", isOn: $store.settings.showAmbientDots)
                Toggle("完成 Big 3 时轻触觉与微音效反馈", isOn: $store.settings.playSubtleSound)
            }

            Section("每日节奏与系统") {
                Toggle("午夜切日 + 次日晨间未完成轻提示", isOn: $store.settings.midnightResetEnabled)
                    .disabled(store.settings.storageMode == .singleFile)
                Text(
                    store.settings.storageMode == .singleFile
                        ? "单文件模式下不会自动清空文件，所有内容保留在你关联的 .md 文件中。"
                        : "次日自动切换到新的 YYYY-MM-DD.md；前一日未完成项会在顶部轻声询问是否结转。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Toggle("登录时自动启动", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        if !LaunchAtLogin.setEnabled(enabled) {
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 540)
    }

    private var syncStatusSummary: String {
        switch store.syncStatus {
        case .ready(let fileName):
            return "当前读写文件：\(fileName)（支持在 Obsidian 中直接双向编辑）"
        case .reloadedFromDisk(let date):
            return "已从外部编辑器同步最新改动 · \(DateKeyFormatter.timeString(for: date))"
        case .failed(let message):
            return "读写异常：\(message)"
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择 Markdown 文件夹（或 Obsidian Vault 子目录）"
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            store.setDailyFolder(path: url.path)
        }
    }

    private func chooseExistingMarkdownFile() {
        let panel = NSOpenPanel()
        panel.title = "选择要直接关联的 Markdown 文件"
        panel.prompt = "关联"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]

        if panel.runModal() == .OK, let url = panel.url {
            store.setSingleMarkdownFile(path: url.path)
        }
    }

    private func createNewMarkdownFile() {
        let panel = NSSavePanel()
        panel.title = "新建并关联 Markdown 文件"
        panel.nameFieldStringValue = "Today Dump.md"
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
