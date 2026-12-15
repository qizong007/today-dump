<h1 align="center">Today Dump</h1>

<p align="center">
  A minimalist native macOS top-bezel daily Inbox: <strong>Big 3 · Todo · Quick Note</strong>, backed by pure Markdown.
</p>

<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
</p>

---

## Highlights

- **Zero-Friction Top Bezel**: Hover the top center or press `⌥ Space` to glide open. Default to Todo, press `Tab` to switch Note (automatically locked inside Tasks / Notes tabs).
- **Big 3 & Warm Gold Focus**: Dynamic 1–3 priorities with direct 120Hz drag reordering. Highlight your single current focus in Warm Gold — it stays visible in the collapsed top strip.
- **Live Status Dots**: Menu bar & top strip `• • •` dots reflect Big 3 state (emerald done / warm gold focusing / dim pending).
- **Pure Markdown Single Source**: Daily `YYYY-MM-DD.md` files with two-way external sync, folder migration, and automatic `.obsidian` Vault detection without touching custom frontmatter or extra sections.
- **History & Time Zones**: Browse past days and sync individual items back to Today, with independent time zone selection and morning carryover.
- **Multilingual**: Built-in English, 简体中文, and 繁體中文.

## Download

Grab the latest `.dmg` from [Releases](https://github.com/qizong007/today-dump/releases) and drag **Today Dump.app** into **Applications** (macOS 14+ · Apple Silicon).

## Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌥ Space` | Toggle drawer (customizable) |
| `Tab` / `⌘ T` | Switch Todo / Note (in All tab) |
| `↵` | Add item |
| `⌘ 1` / `⌘ 2` / `⌘ 3` | Toggle Big 3 item 1–3 |
| `⌘ ,` | Settings |
| `Esc` / `⌘ W` | Cancel edit or delete / collapse |
| `⌘ Q` | Quit Today Dump |

## Build from Source

Requires macOS 14+ and Swift 6:

```bash
swift test
./Scripts/package-app.sh --install
./Scripts/build-dmg.sh
```

## License

MIT
