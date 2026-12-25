<div align="center">

# 📓 Reflect: encrypted offline journal and diary for Android

### A private space to think.

An encrypted journal locked with your PIN or fingerprint — calm, searchable, and completely yours.

![License](https://img.shields.io/badge/License-MIT-7C3AED?style=flat-square)
![Platform](https://img.shields.io/badge/Platform-Android%20%7C%20iOS-7C3AED?style=flat-square)
![Built with Flutter](https://img.shields.io/badge/Built%20with-Flutter-027DFD?style=flat-square&logo=flutter)
![Privacy](https://img.shields.io/badge/Data-Offline%20%26%20Encrypted-34D399?style=flat-square)
![Trackers](https://img.shields.io/badge/Trackers-0-34D399?style=flat-square)

[![Get it on Offlyne](https://img.shields.io/badge/Get_it_on-Offlyne-C81E5B?style=for-the-badge)](https://offlyne-store.vercel.app/reflect)
[![Download APK](https://img.shields.io/github/v/release/MalicKAbdullah/reflect?label=Download%20APK&style=for-the-badge&color=C81E5B)](https://github.com/MalicKAbdullah/reflect/releases/latest)

</div>

> ### 🔒 Private by design
> Writing, searching and looking back all work **offline**. Every entry is **encrypted and unlocked only by you** — with a PIN or your fingerprint/face. No account, no servers, no analytics. Your journal leaves your phone only in a backup or year book you make yourself.

Reflect is a quiet place to write, remember, and notice patterns over time — built so you can be completely honest, because nobody else can ever read it.

## ✨ Features

**Write freely**
- Simple, distraction-free entries with an optional title and mood
- **Full Markdown** formatting — headings, bold, italics, ordered & unordered
  lists, task lists, blockquotes, inline & fenced code, links, and rules.
  The editor stays plain-text Markdown source; styling shows when reading.
- Gentle daily reminder and rotating writing prompts

**Remember more**
- **Encrypted photo attachments** from your gallery or camera
- **Full-text search** across everything you've written
- Calendar view, tags, and an **"On This Day"** look back

**See your patterns**
- Mood trends, distributions, and writing streaks
- Writing goals to build the habit
- Export a beautiful **Year-in-Review PDF** — full Markdown bodies, mood
  **emoji**, and your **photos** embedded (toggle on export, up to 4 per
  entry). PDF emoji render monochrome (from a bundled Noto emoji font); the
  same year book renders identically offline on any device.

**Locked down**
- **PIN + optional biometric unlock**, with auto-lock when you leave the app
- **Encrypted backup & restore** — a passphrase-protected file you control

## 🔒 Privacy & Security

Reflect has the strongest lock in the suite, because a journal demands it:

- **Offline.** Reflect uses the network only to check GitHub for a new version and to download it. It sends nothing about you, and you can switch the check off in Settings.
- **Not in Android's backup.** Reflect switches off Android's own app backup and phone-to-phone transfer for its files. To keep a copy or move phones, use its encrypted backup.
- **Unlocked by you.** Your data key is derived from your PIN with **Argon2id** (a slow, brute-force-resistant algorithm). It lives only in memory while unlocked and is wiped the moment the app locks.
- **Encrypted at rest.** Entries and photos are encrypted with **AES-256-GCM**.
- **Unsaved writing is kept.** If Reflect locks while you write, the text is saved encrypted and is there when you unlock.
- **Your backups, your key.** Backups use a separate passphrase only you know. A year book PDF is not encrypted: it goes to the app you share it with, and Reflect keeps no copy.
- **No accounts, no telemetry, no ads.**

## 📸 Screenshots

| Timeline | Entry | Mood analytics | Unlock |
| :---: | :---: | :---: | :---: |
| _coming soon_ | _coming soon_ | _coming soon_ | _coming soon_ |

## 🚀 Getting Started

**Prerequisites:** [Flutter SDK](https://docs.flutter.dev/get-started/install) (stable channel) and Android Studio / Xcode.

```sh
# 1. Clone
git clone https://github.com/MalicKAbdullah/reflect.git
cd reflect

# 2. Install dependencies (also fetches secure-suite-core)
flutter pub get

# 3. Run on a connected device or emulator
flutter run
```

**Build a release APK:**

```sh
flutter build apk --release
```

Run the checks the way CI does:

```sh
flutter analyze
flutter test
```

## 🏬 Store builds (F-Droid / IzzyOnDroid)

F-Droid and IzzyOnDroid deliver updates themselves, so their build is made with a
compile-time flag:

```sh
flutter build apk --release --dart-define=OFFLYNE_STORE=fdroid
```

With `OFFLYNE_STORE=fdroid` Reflect removes the **Check for updates** row in Settings,
the home **update banner**, and every automatic update request. Without the flag
(the default, and what the GitHub Release APKs use) the in-app updater is on.
Fastlane listing text and screenshots live in
[`fastlane/metadata/android/en-US`](fastlane/metadata/android/en-US).

## 🧱 Built With

- **Flutter** & **Dart** — one codebase, Android & iOS
- **Riverpod** (state) · **go_router** (navigation) · **fl_chart** (analytics) · **pdf** (year book)
- [**secure-suite-core**](https://github.com/MalicKAbdullah/secure-suite-core) — shared encryption, storage & design system

## 📄 License

[MIT](LICENSE) © 2026 Abdullah Malik — part of the [Secure Suite](https://github.com/MalicKAbdullah/secure-suite-core).
