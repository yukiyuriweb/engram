# Engram

A lightweight native macOS app for subscribing to RSS feeds, saving articles as durable self-contained Markdown bundles, and reading them in focused Tomes.

Every saved article lives in its own folder (`index.md` + `./assets/`) under `~/brain/engram/articles/YYYY/MM/`, completely independent from Obsidian-specific conventions.

## Features

- **Durable Markdown bundles** — Converts articles via bundled Defuddle with structural verification (`ok` / `partial` / `failed`), local image caching, and safe re-fetching that never overwrites a file with a worse result.
- **Tomes & Read Later** — Group saved articles into ordered Markdown reading lists under `~/brain/engram/tomes/`. Line-level edits preserve handwritten headings and notes. Supports `⌘Z` Undo and watches `tomes/` for external edits.
- **Japanese translation** — Translates an article through the [Antigravity CLI](https://antigravity.google) (`agy -p`, tools denied) into its own bundle and lists it right after the original in every Tome that contains it. Code blocks and display math are kept verbatim.
- **Sanitized offline-first reader** — Renders Markdown in `WKWebView` with a strict CSP and per-article asset isolation (`engram-asset://<id>/`). Includes bundled offline KaTeX, Mermaid, and highlight.js, plus link cards, X/Twitter embeds (with quote fallback), YouTube embeds (`youtube-nocookie.com`), font scaling, dark mode, and scroll position restore.
- **RSS / Atom feeds & OPML** — Subscribe to feeds, import OPML, read original web pages with ad blocking and Article Only mode (`⇧⌘R`), and save live pages directly into Read Later or a Tome.
- **Batch & Advent Calendar import** — Paste multiple URLs or import Qiita / Adventar Advent Calendars in date order with paced, pausable, resumable fetching and one-click calendar updates.
- **Search & weekly resurfacing** — Search saved articles across title, author, URL, and body. Once a week, 3 unread articles saved 30+ days ago are randomly resurfaced in Read Later.
- **Menu bar residency** — Stays in the menu bar when the window closes, refreshes feeds in the background (every 30 minutes and on wake), and highlights unread state.

## Keyboard Shortcuts

All shortcuts are also listed in the **File**, **Article**, and **View** menus.

| Key | Scope | Action |
|---|---|---|
| `⌘N` | Global | Save article from URL |
| `⇧⌘N` | Global | New Tome |
| `⌘R` | Global | Refresh feeds / reload saved articles |
| `K` / `J` | Feeds | Previous / next feed article |
| `←` / `→` | Saved | Previous / next saved article |
| `L` | Both | Save to Read Later |
| `T` | Both | Add to Tome… |
| `M` | Both | Toggle read / finished |
| `O` | Both | Open in browser / original page |
| `⇧⌘R` | Feeds | Toggle Article Only mode |
| `⌘+` / `⌘-` | Saved | Bigger / smaller text |

## Requirements

- macOS 27 or later
- Xcode 27 or later (Swift 6.4+)
- `agy`, signed in, for translation (optional)

## Build

```sh
./build.sh
```

This builds `build/Engram.app`. `./build.sh --install` copies it to `~/Applications`.

Run unit tests with:

```sh
swift test
```

## Storage Layout

```text
~/brain/engram/
├── articles/
│   └── YYYY/MM/YYYY-MM-DD_<url-hash>_<slug>/
│       ├── index.md
│       └── assets/
└── tomes/
    └── read-later.md
```

Mutable reading progress, feed subscriptions, feed items, and resurfacing state live separately under `~/Library/Application Support/Engram/state.json`.

## Bundled Libraries

No external Swift packages are used. Read-only JavaScript/CSS assets are bundled inside the app:

- `defuddle.full.js` (article extraction)
- KaTeX 0.16.22 (MIT — offline math rendering via `engram-katex://`)
- Mermaid 11.4.1 (offline diagram rendering via `engram-mermaid://`)
- highlight.js 11.11.1 (BSD-3-Clause — offline code syntax highlighting via `engram-hljs://`)

## License

[MIT](LICENSE)
