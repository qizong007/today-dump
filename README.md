# Today Dump

一款原生 macOS 顶栏每日 Inbox 应用：把 **Big 3、Todo、Quick Note** 收束在一块从屏幕顶部丝滑展开的纯黑画布里，底层只保留一份纯 Markdown 文件，支持外部编辑器双向同步。

## 核心特性

- **单一画布，零分类摩擦**：鼠标轻触顶部中央（或按 `⌥ Space`）丝滑展开即聚焦输入。默认记为 **Todo**，按 `Tab` 一键切换 **Todo / Note**。
- **克制而灵活的 Big 3**：无空槽占位焦虑（1–3 项按需展示，支持拖拽调整优先级）；空白时可一键沿用上一天的重点，也可随时将下方任意 Todo 或 Note 直接 Pin 到 Big 3。
- **随完成度点亮的 `• • •` 图标**：菜单栏图标与顶栏收起态圆点均会随 Big 3 的完成度逐颗点亮。
- **纯 Markdown 唯一数据源（只保留一份）**：
  - **按日文件夹模式（默认）**：默认保存在 `~/Documents/TodayDump/YYYY-MM-DD.md`，也可指向任意自定义文件夹。
  - **单文件模式**：可直接关联任意一个 `.md` 文件。
  - **自动识别 Obsidian Vault**：向上遍历父目录检测到 `.obsidian` 时自动显示专属小图标，写回时无损保留自定义 frontmatter 与其它章节。
- **午夜切日与晨间轻提示**：按日模式下，次日自动切换到新的 `YYYY-MM-DD.md`；前一天未完成项仅在顶部轻声提示「结转今日 / 清空」。

## 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌥ Space`（可配置） | 全局唤出 / 收起面板 |
| `Tab` / `⌘ T` | 切换 Todo / Note 输入模式 |
| `↵` | 写入 Inbox |
| `⌘ 1` / `⌘ 2` / `⌘ 3` | 快速勾选 Big 3 第 1–3 项 |
| `⌘ ,` | 打开偏好设置 |
| `Esc` / `⌘ W` | 收起面板（兼容中文输入法候选态） |

## 本地运行与打包

要求 macOS 14+ 与 Swift 6 工具链：

```bash
swift test
swift run TodayDump
./Scripts/package-app.sh
open "dist/Today Dump.app"
```

## License

MIT
