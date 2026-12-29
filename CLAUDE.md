# CLAUDE.md

Engram is a lightweight native macOS app (SwiftUI + AppKit/WebKit, no external Swift dependencies) for subscribing to RSS feeds, saving articles as durable, self-contained Markdown bundles, and reading them in focused Tomes.

## Build and run

- `./build.sh` builds a release binary and assembles `build/Engram.app` with its crimson icon and ad-hoc signature. `./build.sh --install` installs it to `~/Applications`.
- `swift test` runs automated unit tests.
- Requires macOS 27 (`swift-tools-version:6.4`, `platforms: [.macOS(.v27)]`, `swiftLanguageModes: [.v5]`).

## Storage conventions

- **Self-contained article bundles.** Each saved article lives at `~/brain/engram/articles/YYYY/MM/YYYY-MM-DD_<id>_<slug>/index.md` with its images in `./assets/` using relative links (`./assets/01.png`). `<id>` is the first 8 hex characters of the SHA-256 hash of the normalized URL.
- **No Obsidian coupling.** Use standard Markdown links and clean YAML frontmatter (`id`, `title`, `url`, `author`, `site`, `published`, `saved`, `conversion`, `missing`). Omit empty fields.
- **Immutable articles, separate state.** Articles are only written on save or explicit re-fetch. Reading progress, font size, recent Tomes, resurfacing history, RSS feeds, and feed articles live in `~/Library/Application Support/Engram/state.json`.
- **Safe re-fetching.** Re-fetching replaces an existing `index.md` only when it succeeds and does not produce a worse conversion status or more missing structures.
- **Structural verification.** Compare headings, code blocks (including content), images, tables, math expressions, and embeds before and after conversion. Record discrepancies in `conversion: partial` and `missing`.
- **Translations are separate bundles.** `ArticleTranslator` never modifies the original. A translation has its own ID, a copy of `assets/`, and `translation_of` / `language` in the frontmatter. It shares the original's `url`, so it must be excluded from re-fetching.
- **Tome edits preserve user content.** `TomeStore` only edits matching link lines or appends to the end of `tomes/*.md` so handwritten headings and notes remain untouched. Handle escaped brackets (`\[`, `\]`) in link labels.

## Rendering & security

- **Strict CSP & asset isolation.** Saved articles are rendered via `MarkdownHTMLRenderer` with raw HTML escaped (except safe `<br>`), `javascript:` links stripped, and `engram-asset://<article.id>/` restricted to the active article's `assets/` folder with `Cache-Control: no-store`.
- **Offline bundled JS/CSS.** KaTeX (`engram-katex://`), Mermaid (`engram-mermaid://`), and highlight.js (`engram-hljs://`) are served from the app bundle with no CDN calls.
- **Embeds.** X/Twitter embeds recognize both bare status URLs and Defuddle attribution blockquotes ending in a status link (`blockquote.twitter-tweet`), keeping the saved quote as offline fallback. YouTube embeds use `youtube-nocookie.com` with `baseURL: https://engram.local/` and `strict-origin-when-cross-origin` referrer policy to avoid Error 153.
- **Feed web views.** RSS articles render as live web pages (never extracted/replaced) with `ContentBlocker` and toggleable `ArticleOnly` mode (`⇧⌘R`).

## Translation

- `AgyCommand` runs `agy -p` in an empty temporary directory with file, command, and MCP tools denied through `--settings`, because article text is untrusted. `search_web` ignores deny rules (checked 2026-12-29), so never put anything but the article in the prompt. Never add `--dangerously-skip-permissions`.
- Fenced code and `$$` blocks are swapped for `⟦BLOCK-n⟧` tokens before translation and restored verbatim.

## Architecture notes

- **Shortcuts & menus.** App menu commands live in `EngramCommands` (`EngramApp.swift`) backed by action closures on `EngramStore`. Unmodified single-key shortcuts (`j`, `k`, `l`, `t`, `m`, `o`, `←`, `→`) are handled by a local `NSEvent` keyDown monitor in `EngramAppDelegate` so `NSTableView` type-ahead does not swallow them.
- **Menu bar residency.** `MenuBarController` keeps the app running when the main window closes, refreshes feeds every 30 minutes and on wake, and reopens the main window on click.
- **Undo & file watching.** Tome add/remove operations register `UndoManager` actions. `DirectoryWatcher` monitors `tomes/` for external changes.

## Workflow

- Commits, PRs, README, and code comments are in English.
- UI strings are written in English with `String(localized:)` and translated in `Localization/ja.lproj/Localizable.strings`.
