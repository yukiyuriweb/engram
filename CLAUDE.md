# CLAUDE.md

Engram is a lightweight native macOS app (SwiftUI + WebKit, no external Swift dependencies) for saving articles as durable, self-contained Markdown bundles and reading them in focused Tomes.

## Build and run

- `./build.sh` builds a release binary and assembles `build/Engram.app` with its icon and ad-hoc signature. `./build.sh --install` installs it to `~/Applications`.
- `swift test` runs automated unit tests.
- Requires macOS 27 (`swift-tools-version:6.4`, `platforms: [.macOS(.v27)]`, `swiftLanguageModes: [.v5]`).

## Storage conventions

- **Self-contained article bundles.** Each saved article lives at `~/brain/engram/articles/YYYY/MM/YYYY-MM-DD_<id>_<slug>/index.md` with its images in `./assets/` using relative links (`./assets/01.png`). `<id>` is the first 8 hex characters of the SHA-256 hash of the normalized URL.
- **No Obsidian coupling.** Use standard Markdown links and clean YAML frontmatter (`id`, `title`, `url`, `author`, `site`, `published`, `saved`, `conversion`, `missing`). Omit empty fields.
- **Immutable articles, separate state.** Articles are only written on save or explicit re-fetch. Reading progress and future RSS state live in `~/Library/Application Support/Engram/state.json`.
- **Safe re-fetching.** Re-fetching replaces an existing `index.md` only when it succeeds and does not produce a worse conversion status or more missing structures.
- **Structural verification.** Compare headings, code blocks (including content), images, tables, math expressions, and embeds before and after conversion. Record discrepancies in `conversion: partial` and `missing`.

## Workflow

- Commits, PRs, README, and code comments are in English.
- UI strings are written in English with `String(localized:)` and translated in `Localization/ja.lproj/Localizable.strings`.
