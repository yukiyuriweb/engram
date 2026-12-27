# Engram

A lightweight native macOS app for saving, bundling, and reading articles as durable Markdown.

Every saved article lives in its own self-contained folder (`index.md` + `./assets/`) under `~/brain/engram/articles/YYYY/MM/`, completely independent from Obsidian-specific conventions.

## Requirements

- macOS 27 or later
- Xcode 27 or later (Swift 6.4+)

## Build

```sh
./build.sh
```

This builds `build/Engram.app`. `./build.sh --install` copies it to `~/Applications`.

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

Mutable reading state lives separately under `~/Library/Application Support/Engram/state.json`.

## License

[MIT](LICENSE)
