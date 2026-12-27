# Yohaku

[简体中文](README_ZH.md) | English

A quiet, minimalist, offline-first personal e-book reader for Android — built around typography, breathing room, and full user ownership of books and reading data.

<p align="center">
  <a href="docs/yohaku-preview.webp"><img src="docs/yohaku-preview.webp" width="540" alt="Yohaku: cover grid, detailed rows, text list, book details, statistics, settings, card options, monthly and yearly exports"></a>
</p>

<p align="center"><sub>Sample library and reading history · Click to enlarge</sub></p>

## Core Principles

- **Offline-first & local-only**: Release builds declare zero `INTERNET` permission. No accounts, no online bookshop, no cloud sync, no telemetry, and no startup network calls.
- **Mature local reading engine**: Local **EPUB**, **TXT** (automatic encoding detection), **ZIP**, and **MOBI/AZW3** reading with horizontal/vertical CJK typography, continuous scroll, ruby text, illustrations, bookmarks, highlights, OpenCC SC/TC conversion, and offline dictionaries.
- **Quiet paper aesthetic**: Warm paper Light theme (`#FAF9F6`) and soft ink Dark theme (`#171819`) with System follow — structured through typography, spacing, and hairline dividers.
- **Bundled typography (SIL OFL 1.1)**: **Kalam** for English section headers, **Monaspace Xenon** for tabular metrics, and **Yohaku WenKai** (a subset of LXGW WenKai GB Screen) for titles and default body text. The subset covers GB 2312, common traditional forms, kana and UI text. Other characters use system fallback; import the full font for consistent rare glyphs.
- **Full data sovereignty**:
  - Original EPUB/TXT files are copied into app-managed local storage (with off-isolate SHA-256 duplicate detection) and can always be **exported or shared byte-for-byte** via Android SAF or the system share sheet.
  - **Editable reading history & annual heatmap**: Every reading session can be inspected, manually added, edited, or deleted — updating statistics and the GitHub-style yearly heatmap immediately.
  - **Local profile & reading summary cards**: Customize a local display name and avatar to export high-resolution **monthly and yearly reading summary cards**.
  - **Versioned JSON / ZIP portability**: Export or share reading records as a clean local UTF-8 JSON file (e.g. directly to WeChat via Android FileProvider), or create full ZIP backups with original book files and idempotent merge restore. See [docs/DATA_FORMAT.md](docs/DATA_FORMAT.md).

## Information Architecture

Three quiet top-level views plus a full-screen reader:

1. **Library** — Switch between a cover grid, detailed rows and a text-only list. Your choice is remembered. Search by title, author or filename, sort and filter by status, or import, export and share local books.
2. **Statistics** — Long-press a book in this month’s finished list or a monthly or yearly card to clear its history and progress across all months, even after removing it from Library. Books still in Library can also be opened or edited there. Cards let you choose finished and in-progress covers, group a year by month, and adjust or hide the ranking by reading time.
3. **Settings** — Flat grouped settings for Profile, Appearance, Reading defaults, Library management, Data export/import, and About/Licenses.

## Building from Source

Requirements: Flutter SDK (`>= 3.50`, Dart `^3.11.3`), JDK 21, Android SDK (`compileSdk 36`).

```bash
flutter pub get
dart format --output=none --set-exit-if-changed lib/app test
flutter analyze --no-fatal-infos
flutter test
./release.sh arm64
```

`lib/main.dart` starts Yohaku. App features, theme and storage live in `lib/app/`; the local reader and parsers live in `lib/engine/`. Settings → About automatically shows the installed Android version and build from `pubspec.yaml`. Tests and release builds check that `YohakuAppInfo` matches.

`./release.sh` accepts `arm64` (default), `arm32`, `universal`, `aab`, or `all` (arm64, universal and bundle). It checks APKs for `INTERNET` and `VIBRATE` with `aapt2`, then writes `dist/yohaku-v<version>-android-<abi>-release.apk` or `dist/yohaku-v<version>-android-release.aab` with a `.sha256` checksum.

## Documentation

- [Architecture](docs/ARCHITECTURE.md)
- [On-Device Storage & Schema](docs/STORAGE.md)
- [Portable Data Format (JSON & ZIP)](docs/DATA_FORMAT.md)
- [Third-Party Components & Licenses](docs/THIRD_PARTY.md)

## Acknowledgements

Yohaku is an independent project whose local reading engine builds upon the open-source work of:

- **[mikufoxxx/Wenku8_Flutter](https://github.com/mikufoxxx/Wenku8_Flutter)**
- **[MewX/light-novel-library_Wenku8_Android](https://github.com/MewX/light-novel-library_Wenku8_Android)**

Deep gratitude to the upstream authors and contributors for their typography and local reader engineering.

## License

Yohaku is licensed under the **GNU General Public License v3.0 or later (GPL-3.0-or-later)**. See [LICENSE](LICENSE) and [NOTICE](NOTICE) for full details.

Bundled fonts (**Kalam**, **Monaspace Xenon**, **Yohaku WenKai**) remain under the **SIL Open Font License 1.1**.
