# AGENTS.md — Yohaku Engineering Guide

## Project Overview

**Yohaku** is an independent, minimalist, offline-first personal e-book reader for Android built with Flutter and Dart. It combines a mature local EPUB/TXT/CJK reading engine with a quiet, typography-driven UI and full user data sovereignty.

## Non-Negotiable Invariants

1. **Strict Offline-First**:
   - Release builds (`android/app/src/main/AndroidManifest.xml`) must NEVER declare `android.permission.INTERNET` or unnecessary permissions (`MANAGE_EXTERNAL_STORAGE`, `REQUEST_INSTALL_PACKAGES`, `FOREGROUND_SERVICE`).
   - Debug/Profile manifests may keep `INTERNET` strictly for Flutter DevTools and hot reload.
   - Zero startup network calls, zero telemetry, zero remote fonts, zero accounts or cloud services.
2. **Design & Typography Discipline**:
   - Two flat paper-like themes only: Light (`#FAF9F6` / `#FFFFFF` / `#242424` / `#526B89`) and Dark (`#171819` / `#1E2022` / `#E5E4E0` / `#91A8C4`), plus System follow.
   - Exactly 3 bundled OFL 1.1 fonts: **Kalam** (English primary headers), **Monaspace Xenon** (tabular metrics/dates/progress), **LXGW WenKai Screen** (CJK UI & default reader body). Do not add redundant bundled fonts.
   - Avoid stacked Cards, glass blur (`BackdropFilter`), heavy shadows, and continuous idle animations.
3. **Data Sovereignty**:
   - Imported books default to copying original files into app-managed storage (`linkLocalBooks = false`) with off-isolate SHA-256 duplicate detection.
   - Users must always be able to export or share original EPUB/TXT files byte-for-byte via Android SAF / `FileProvider` without fabricating missing files.
   - Reading history (`ReadingSession`) must remain editable, midnight-split accurately, and exportable/shareable as UTF-8 `snake_case` ISO-8601 JSON or full ZIP backups with idempotent merge.
4. **License Compliance**:
   - Project source is **GNU GPL-3.0-or-later**. Preserve copyright notices and upstream attributions in `LICENSE`, `NOTICE`, and `docs/THIRD_PARTY.md`.
   - Bundled fonts retain **SIL OFL 1.1**.

## Architecture Layout

```text
lib/
├── core/
│   ├── storage/         # LocalNovelRepository, BookFileActions (SAF export/share, SHA-256)
│   └── theme/           # YohakuColors, YohakuTypography, YohakuSpacing, buildYohakuTheme
├── features/
│   ├── shell/           # YohakuShell (flat 3-tab bottom bar)
│   ├── library/         # YohakuLibraryPage, YohakuBookDetailPage
│   ├── statistics/      # ReadingSession, ReadingSessionStore, YohakuAnnualHeatmap,
│   │                    # YohakuStatisticsPage, ReadingSummaryCard
│   ├── profile/         # UserProfileStore (local avatar & display name)
│   ├── backup/          # YohakuDataPortability (JSON & ZIP export/import/merge)
│   └── settings/        # YohakuSettingsPage
├── pages.dart           # Offline ReaderPage core
├── local_books.dart     # Local EPUB/TXT store & parser
├── reader_*.dart        # Pagination, vertical/horizontal text, scroll stream, annotations
└── main.dart            # Parallel offline startup & YohakuApp
```

## Development & Verification Commands

```bash
flutter pub get
dart format --output=none --set-exit-if-changed lib/core lib/features test
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release --target-platform android-arm64
```

## Commit & PR Conventions

- Use Conventional Commits scoped by module (`feat(library): ...`, `fix(statistics): ...`, `refactor(android): ...`, `test(core): ...`, `docs: ...`).
- Keep commits modular and atomic; run `flutter analyze` and `flutter test` before committing.
- Never commit signing keystores (`*.jks`, `*.keystore`, `key.properties`), raw reference artwork, or build outputs.
