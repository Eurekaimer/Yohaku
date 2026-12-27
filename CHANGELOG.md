# Changelog

All notable changes to **Yohaku** are documented in this file.

## 1.3.2

- Reduced the standalone ARM64 APK from about 45 MB to 20 MB. Android extracts native libraries during installation, so installed size does not shrink by the same amount.
- The bundled WenKai font now covers GB 2312, common traditional characters, kana and interface text. Other characters use system fonts. Import the full font for consistent rare glyphs.
- Faster Simplified-to-Traditional Chinese conversion. Interface text now switches languages immediately without a character-by-character animation.

## 1.3.1

- Long-press a book in this month's finished list or a monthly or yearly card to delete its history across all months, even after removing the book from Library. Books still in Library can also be opened or edited there.
- Clearing history resets reading progress and updates totals, rankings and the heatmap without deleting the book file, bookmarks or annotations.

## 1.3.0

- Switch Library between detailed rows, a cover grid and a compact text-only list. Yohaku remembers your choice.
- See this month's finished books above the annual heatmap. Choose finished and in-progress covers, group annual cards by month, and adjust or hide the ranking by reading time.

## 1.2.0

- Settings → About now shows the installed Android version and build automatically from `pubspec.yaml`. Backup metadata uses the same release version.
- Kept `lib/main.dart` as the entry point and separated Yohaku features in `lib/app/` from the local reader in `lib/engine/`.
- Standardized local and CI builds with `./release.sh`, SHA-256 checksums and `INTERNET`/`VIBRATE` permission checks. APKs use `dist/yohaku-v<version>-android-<abi>-release.apk`.

## 1.1.1

- Fixed a blank reading screen when opening books in scrolling and paginated modes.

## 1.1.0 — Minimalist Reader & Architecture Slimming

- **Zero haptic vibration**: Removed haptic feedback across the app, deleted `AppHapticsPlugin.kt`, and stripped `android.permission.VIBRATE` from Release manifests.
- **Flat rectangular reader chrome**: Replaced floating rounded reader toolbars and edge blur overlays with flush full-width rectangular top/bottom bars separated by `0.75px` hairline dividers; simplified reader appearance and page-turn panels.
- **Multi-file SAF book import**: Switched Android document picking to direct `ACTION_OPEN_DOCUMENT` with `EXTRA_ALLOW_MULTIPLE` and added batch import progress feedback.
- **Smarter reading session tracking & daily view**: Discards accidental sub-10s opens, coalesces same-book reopens within 5 minutes, and groups same-day sessions per book on the Statistics page with chronological time-period summaries (`HH:mm–HH:mm`) and inline period expansion.
- **Transparent local file location**: Displays storage mode, original filename, full copyable local path, file status, size, and SHA-256 directly in Book Details with guidance to export to visible folders.
- **Instant unbranded launch**: Unbranded paper launch background plus a default-on toggle in Settings to disable launch and route transition animations.
- **P0 + P1 codebase & APK slimming**: Removed ~6,000+ lines of dead upstream Dart code (legacy shelf/handoff/backup/cover flight/dual timer) and 8 unused Android Kotlin classes (`WenkuApplication`, `FrameRatePlugin`, `HighRefreshRateController`, `RefreshRatePolicy`, unwired `OpenBook` flow), unbundled redundant icon assets, and enforced strict `arm64-v8a`-only native packaging.

## 1.0.0 — Initial Release

- **Offline-first local reader**: Independent refactoring derived from the local EPUB/TXT/CJK reading engine of `mikufoxxx/Wenku8_Flutter` (and upstream `MewX/light-novel-library_Wenku8_Android`), with all online services, accounts, cloud sync, remote updates, telemetry, and unnecessary permissions removed. Release builds declare zero `INTERNET` permission.
- **Minimalist paper UI & typography**: Warm paper Light (`#FAF9F6`) and soft ink Dark (`#171819`) themes with System follow, flat 3-tab navigation (`Library`, `Statistics`, `Settings`), and 3 bundled OFL 1.1 fonts (`Kalam`, `Monaspace Xenon`, `LXGW WenKai Screen`).
- **Full data sovereignty**:
  - Copied local storage (`linkLocalBooks = false`) with background SHA-256 duplicate detection and byte-for-byte original EPUB/TXT export/share via Android SAF & `FileProvider`.
  - Editable `ReadingSession` history, monotonic reading timer with midnight splitting, and interactive annual GitHub-style heatmap.
  - Versioned UTF-8 JSON export/share and full ZIP backup/restore with idempotent merge.
- **Personal profile & summary cards**: Local-only custom display name and avatar, plus monthly and yearly high-resolution reading summary card image export.
- **Android packaging & licensing**: Independent Application ID (`io.github.eurekaimer.yohaku`), minimalist hand-drawn adaptive & monochrome icons, GNU GPL-3.0-or-later license compliance with preserved upstream notices.
