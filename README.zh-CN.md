<div align="center">
  <br />
  <img src="Resources/AppIcon-1024.png" width="104" height="104" alt="Today Dump 图标" />
  <h1>Today Dump</h1>
  <p>
    <strong>把今天的 Big 3、待办与闪念，收进 Mac 顶部的一块黑曜石画布。</strong><br />
    原生 macOS 顶栏每日 Inbox，底层只保留一份纯 Markdown。
  </p>

  <p>
    <a href="https://github.com/qizong007/today-dump/releases/latest">
      <img src="https://img.shields.io/badge/下载-v0.1.5%20(.dmg)-F5C26B?style=for-the-badge&logo=apple&logoColor=000000" alt="下载 v0.1.5 DMG" />
    </a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B-111319?style=flat-square" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/架构-Apple%20Silicon-111319?style=flat-square" alt="Apple Silicon" />
    <img src="https://img.shields.io/badge/Swift-6.0-111319?style=flat-square" alt="Swift 6" />
    <img src="https://img.shields.io/badge/存储-纯%20Markdown-111319?style=flat-square" alt="纯 Markdown" />
    <img src="https://img.shields.io/badge/License-MIT-111319?style=flat-square" alt="MIT License" />
  </p>

  <p>
    <a href="README.md">English</a> &nbsp;·&nbsp; <strong>简体中文</strong>
  </p>

  <br />
  <img src="docs/hero-zh.png" width="100%" alt="Today Dump 产品界面预览" />
</div>

<br />

## 平时隐身，需要时一秒到位

大多数笔记与待办软件太重——只是想记下一句闪念或盯紧今天的重点，却要切窗口、选分类、翻目录。**Today Dump** 反其道而行：鼠标滑到屏幕顶部中央（或按 `⌥ Space`），黑曜石画布顺滑展开，写完即走，不打断心流。

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>顶部黑曜石流态画布</h3>
      <p>以非对称有机非线性弹簧从屏幕顶部边缘展开，支持多屏自动跟随指针；自由选择悬停、点击或仅菜单栏唤出。</p>
    </td>
    <td width="50%" valign="top">
      <h3>Big 3 与暖金专注</h3>
      <p>1–3 项动态重点，无空槽焦虑，支持 120Hz 原生拖拽改序；可将当前最想攻克的 1 件事点亮为<strong>暖金专注</strong>，收起态顶栏常驻显示任务标题。</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>三色呼吸信号灯</h3>
      <p>菜单栏与顶栏 <code>• • •</code> 实时映射 Big 3 状态——翠绿已完成、暖金专注中、静谧灰待办，常驻待机接近 0% CPU 占用。</p>
    </td>
    <td width="50%" valign="top">
      <h3>纯 Markdown · 无缝协作 Obsidian</h3>
      <p>按日保存为 <code>YYYY-MM-DD.md</code> 唯一源文件，外部修改双向实时同步；自动向上识别 <code>.obsidian</code> Vault，写回时无损保留自定义 frontmatter 与其它章节。</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>零摩擦底部输入</h3>
      <p>输入框常驻底部，新条目自然追加到末尾。「全部」下默认记 Todo、按 <code>Tab</code> 切 Note；「待办 / 闪念」下自动锁定对应类型。</p>
    </td>
    <td width="50%" valign="top">
      <h3>历史归档、时区与防误触</h3>
      <p>点进任意过往日期查看详情并单条同步回今日；支持独立时区选择、午夜切日、行内双击失焦自动保存、防双击误删二次确认，以及简中 / 繁中 / English。</p>
    </td>
  </tr>
</table>

<br />

## 只保留一份干净的 Markdown

每天对应一份纯文本 `YYYY-MM-DD.md`（默认位于 `~/Documents/TodayDump/`，也可直接指向 Obsidian Vault 内的任意目录并一键迁移历史笔记）：

```markdown
---
date: 2026-12-15
type: today-dump
---

# Today Dump · 2026-12-15

## Big 3
- [ ] 发布 Today Dump v0.1.0
- [x] 打磨展开非线性弹簧动效

## Tasks
- [ ] 录制 30 秒产品演示 `10:15`

## Notes
- `10:22` 好工具平时隐身，需要时一秒到位。
```

<br />

## 下载安装

1. 前往 [**Releases**](https://github.com/qizong007/today-dump/releases/latest) 下载 **`Today-Dump-0.1.5-macOS-arm64.dmg`**。
2. 打开 `.dmg`，将 **Today Dump.app** 拖入 **Applications**。
3. 打开即可使用（已完成 Developer ID 正式签名与 Apple 官方公证）。

<br />

## 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌥ Space` | 展开 / 收起面板（可在设置中更改） |
| `Tab` / `⌘ T` | 切换 Todo / Note（「全部」分类下） |
| `@` | 给 Todo / Big 3 设提醒时间（`↑↓←→` 选择，`↵` 确认） |
| `↵` | 写入条目并追加至末尾 |
| `⌘ 1` `⌘ 2` `⌘ 3` | 快速勾选 Big 3 第 1–3 项 |
| `⌘ ,` | 打开偏好设置 |
| `Esc` / `⌘ W` | 取消删除或编辑 → 返回 → 收起面板 |
| `⌘ Q` | 退出 Today Dump |

<br />

## 从源码构建

需要 **macOS 14+** 与 **Swift 6**：

```bash
swift test
./Scripts/package-app.sh --install
./Scripts/build-dmg.sh
```

<br />

## License

MIT
