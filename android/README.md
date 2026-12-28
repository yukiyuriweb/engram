# Engram for Android

Companion Expo app (Expo Router, SDK 58) for reading RSS feeds, Read Later, and Tomes, and syncing read state directly with Engram on macOS over Tailscale.

## Features

- **Read Later and Tomes** — Reads articles saved on your Mac in the same layout as the Mac app. Read Later articles are downloaded on sync; articles in other Tomes are downloaded when first opened. Downloaded articles, including their images, can be read offline.
- **Direct Tailscale sync** — Connects to `LocalSyncServer` on your Mac with a Bearer token. No cloud intermediary required.
- **Bi-directional read sync** — Opening an article marks it read locally, queues the key in `storage`, and flushes `POST /api/reads` to your Mac immediately (or on the next sync when back online).
- **QR code pairing** — Scan the QR code shown under **File → Direct Sync (Tailscale)…** on macOS using `expo-camera`, or paste the `engram-sync://pair?...` URL / host & token manually.
- **OTA updates & Web preview** — Configured with `expo-updates` (`fingerprint` runtime version) and `react-native-web`.

## Develop

```sh
npm install
npx expo start --web --localhost
```

## Typecheck

```sh
npm run typecheck
```

## Before First APK Build

1. Initialize an EAS project for `engram-android` (`npx eas-cli@latest init`) and replace `REPLACE_WITH_EAS_PROJECT_ID` in `app.json` with the generated project ID (or let `eas init` populate `extra.eas.projectId` and `updates.url`).
2. Note: Android cleartext HTTP traffic (`http://<Tailscale IP>:19840`) requires `usesCleartextTraffic` (e.g. via `expo-build-properties`) before building the standalone APK.
3. Run `npm run build:android` (builds `arm64-v8a` only).

## Ship a JS-only update (OTA)

```sh
npm run update -- --message "What changed"
```
