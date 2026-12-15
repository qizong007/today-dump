<h1 align="center">Today Dump</h1>

<p align="center">
  极简原生 macOS 顶栏每日 Inbox：<strong>Big 3 · Todo · Quick Note</strong>，纯 Markdown 存储。
</p>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

---

## 核心特性

- **顶栏零摩擦展开**：轻触屏幕顶部中央或按 `⌥ Space` 丝滑展开。「全部」下默认 Todo、按 `Tab` 切 Note；「待办 / 闪念」下自动锁定对应类型。
- **Big 3 + 暖金专注**：1–3 项动态重点，120Hz 原生拖拽改序；点亮当前专注的 1 件事，收起态顶栏即时显示任务标题。
- **三色信号灯**：菜单栏与顶栏 `• • •` 实时映射 Big 3 状态（翠绿已完成 / 暖金专注中 / 静谧灰待办）。
- **纯 Markdown 唯一数据源**：按日保存 `YYYY-MM-DD.md`，外部编辑双向同步，支持迁移目录与自动识别 `.obsidian` Vault，无损保留自定义 frontmatter 与其它章节。
- **历史归档 & 时区自由**：查看过往日期并单条同步回今日，支持独立时区、午夜切日与晨间轻提示。
- **多语言**：内置简体中文、繁體中文与 English。

## 下载安装

前往 [Releases](https://github.com/qizong007/today-dump/releases) 下载最新 `.dmg`，将 **Today Dump.app** 拖入 **Applications** 即可（macOS 14+ · Apple Silicon）。

## 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌥ Space` | 展开 / 收起（可自定义） |
| `Tab` / `⌘ T` | 切换 Todo / Note（「全部」下） |
| `↵` | 写入条目 |
| `⌘ 1` / `⌘ 2` / `⌘ 3` | 快速勾选 Big 3 第 1–3 项 |
| `⌘ ,` | 打开设置 |
| `Esc` / `⌘ W` | 取消编辑或删除 / 收起面板 |
| `⌘ Q` | 退出 Today Dump |

## 从源码构建

需要 macOS 14+ 与 Swift 6：

```bash
swift test
./Scripts/package-app.sh --install
./Scripts/build-dmg.sh
```

## License

MIT
