<div align="center">
  <br />
  <img src="Resources/AppIcon-1024.png" width="104" height="104" alt="Today Dump App Icon" />
  <h1>Today Dump</h1>
  <p>
    <strong>Your calm daily Inbox — living quietly inside the top bezel of your Mac.</strong><br />
    Big 3, Tasks, and Quick Notes in one obsidian canvas, backed by pure Markdown.
  </p>

  <p>
    <a href="https://github.com/qizong007/today-dump/releases/latest">
      <img src="https://img.shields.io/badge/Download-v0.1.3%20(.dmg)-F5C26B?style=for-the-badge&logo=apple&logoColor=000000" alt="Download v0.1.3 DMG" />
    </a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B-111319?style=flat-square" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Arch-Apple%20Silicon-111319?style=flat-square" alt="Apple Silicon" />
    <img src="https://img.shields.io/badge/Swift-6.0-111319?style=flat-square" alt="Swift 6" />
    <img src="https://img.shields.io/badge/Storage-Pure%20Markdown-111319?style=flat-square" alt="Pure Markdown" />
    <img src="https://img.shields.io/badge/License-MIT-111319?style=flat-square" alt="MIT License" />
  </p>

  <p>
    <strong>English</strong> &nbsp;·&nbsp; <a href="README.zh-CN.md">简体中文</a>
  </p>

  <br />
  <img src="docs/hero-en.png" width="100%" alt="Today Dump Product Preview" />
</div>

<br />

## Designed to stay invisible until you need it

Most note and task apps pull you into folders, tags, and heavy workspaces just to capture a passing thought. **Today Dump** does the opposite: glide your pointer to the top center of your screen (or press `⌥ Space`), drop what matters into today's canvas, and go right back to work.

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>Fluid Top-Bezel Canvas</h3>
      <p>Emerges from the display edge with an organic non-linear spring and follows your pointer across multiple monitors. Choose Hover, Click, or Menu Bar activation.</p>
    </td>
    <td width="50%" valign="top">
      <h3>Big 3 & Warm Gold Focus</h3>
      <p>Keep 1–3 priorities without empty-slot clutter. Drag at 120Hz to reprioritize, or spotlight your single active task in <strong>Warm Gold</strong> so it stays visible right in the collapsed top strip.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Three-State Status Dots</h3>
      <p>Both the menu bar icon and top strip render live <code>• • •</code> indicators — emerald for done, warm gold for focusing, and quiet dim for pending — with near-zero idle CPU.</p>
    </td>
    <td width="50%" valign="top">
      <h3>Pure Markdown · Obsidian Ready</h3>
      <p>One daily <code>YYYY-MM-DD.md</code> file is the single source of truth with real-time two-way sync. Automatically detects enclosing <code>.obsidian</code> Vaults while preserving custom frontmatter and extra sections.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Zero-Friction Capture</h3>
      <p>Bottom-anchored input appends naturally to the end of your list. Press <code>Tab</code> to toggle Todo / Note in <strong>All</strong>; <strong>Tasks</strong> and <strong>Notes</strong> tabs lock capture to their respective type.</p>
    </td>
    <td width="50%" valign="top">
      <h3>Past Days, Time Zones & Safety</h3>
      <p>Inspect any previous day and cherry-pick items back into Today. Supports independent time zones, midnight rollover, inline blur-to-save editing, two-step delete confirmation, and EN / 简中 / 繁中.</p>
    </td>
  </tr>
</table>

<br />

## One Clean Markdown File — Zero Lock-In

Every day lives in a plain `YYYY-MM-DD.md` file (default `~/Documents/TodayDump/`, or any folder inside your Obsidian Vault). Edit it in Today Dump or any external editor — both stay in live sync.

```markdown
---
date: 2026-12-15
type: today-dump
---

# Today Dump · 2026-12-15

## Big 3
- [ ] Ship Today Dump v0.1.0
- [x] Polish organic spring physics

## Tasks
- [ ] Record launch clip `10:15`

## Notes
- `10:22` Great tools stay invisible until you need them.
```

<br />

## Install

1. Download **`Today-Dump-0.1.3-macOS-arm64.dmg`** from [**Releases**](https://github.com/qizong007/today-dump/releases/latest).
2. Open the `.dmg` and drag **Today Dump.app** into **Applications**.
3. Launch **Today Dump** — signed with Developer ID and notarized by Apple.

<br />

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌥ Space` | Expand / collapse drawer (customizable) |
| `Tab` / `⌘ T` | Switch Todo / Note (in **All** tab) |
| `@` | Set a reminder time on a Todo / Big 3 (`↑↓←→` pick, `↵` confirm) |
| `↵` | Capture item to bottom of list |
| `⌘ 1` `⌘ 2` `⌘ 3` | Toggle Big 3 item 1–3 |
| `⌘ ,` | Open Settings |
| `Esc` / `⌘ W` | Cancel delete or edit → back → collapse |
| `⌘ Q` | Quit Today Dump |

<br />

## Build from Source

Requires **macOS 14+** and **Swift 6**:

```bash
swift test
./Scripts/package-app.sh --install
./Scripts/build-dmg.sh
```

<br />

## License

MIT
