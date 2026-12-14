# Today Dump

一款原生 macOS 刘海每日 Inbox 应用：把 **Big 3、Todo、Quick Note** 收束在一块从刘海展开的纯黑画布里，底层只保留一份纯 Markdown 文件，可直接与 Obsidian 双向读写。

## 为什么做它

日常工作时，打断专注的往往不是任务本身，而是「切软件 → 选文件夹 → 想标题 → 分类」的摩擦。Today Dump 的做法是做减法：

- **单一画布，零分类摩擦**：鼠标轻触顶部刘海（或按 `⌥ Space`）直接打字。回车默认记为 **Quick Note**；输入 `[] ` / `- ` 或按 `⌘T` 自动变成 **Todo**。
- **Big 3 约束**：每天最重要的 3 件事固定在最上方，硬上限 3 条；想加入第 4 条必须先完成或降级一项。收起后，刘海右侧只留 3 颗极小的状态圆点。
- **纯 Markdown 作为唯一数据源（只保留一份）**：
  - **按日文件夹模式（默认）**：默认保存在 `~/Documents/TodayDump/YYYY-MM-DD.md`，也可以直接指向 Obsidian Vault 里的任意目录。
  - **单文件模式**：也可以直接关联 Obsidian 里的某一个 `.md` 文件（例如 `Inbox.md`）。
  - **双向同步**：支持文件变更监听。在 Obsidian 里直接勾选任务、补充内容，Today Dump 会自动刷新；写回时会保留你自定义的 YAML frontmatter 和其它章节。
- **午夜切日与晨间轻提示**：按日模式下，次日自动切换到新的 `YYYY-MM-DD.md`；前一天未完成的 Big 3 和待办只会在顶部轻声询问「结转今日 / 清空」，不标红、不催促。

## 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌥ Space`（可在设置中修改） | 全局唤出 / 收起刘海面板 |
| `↵` | 写入 Inbox（支持 `[]` / `- ` / `todo:` 前缀自动识别为待办） |
| `⌘ T` | 在 Note 与 Todo 模式间切换 |
| `⌘ 1` / `⌘ 2` / `⌘ 3` | 快速聚焦或勾选 Big 3 第 1–3 项 |
| `⌘ ,` | 打开偏好设置 |
| `Esc` / `⌘ W` | 收起面板（兼容中文输入法候选态） |

## 本地运行与打包

要求 macOS 14+ 与 Swift 6 工具链：

```bash
# 运行单元测试
swift test

# 开发模式运行
swift run TodayDump

# 构建 Release 并打包为原生 .app
./Scripts/package-app.sh
open "dist/Today Dump.app"
```

## License

MIT
