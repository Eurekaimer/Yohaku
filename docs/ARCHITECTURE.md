# Yohaku Architecture

Yohaku is an offline-first, minimalist personal e-book reader for Android built with Flutter, Dart, Kotlin, and native C (`libmobi`).

## 1. Design Principles

- **Offline-first & local-only**: Release builds declare zero `INTERNET` permission. All book parsing, reading statistics, profile storage, summary card rendering, and backups execute entirely on-device.
- **Flat paper typography**: Two paper-inspired themes (Light `#FAF9F6`, Dark `#171819`) plus System follow, organized with spacing, typography, and hairline dividers.
- **Full data sovereignty**: Original book files are stored verbatim for byte-for-byte export/share, and all reading records are editable and exportable in open UTF-8 JSON / ZIP formats.

## 2. Module Layout

```text
lib/
├── main.dart                    # Parallel offline bootstrap & YohakuApp
├── app/
│   ├── app_info.dart            # Installed version and release defaults
│   ├── storage/                 # LocalNovelRepository, BookFileActions (SAF export/share, SHA-256)
│   ├── theme/                   # YohakuColors, YohakuTypography, YohakuSpacing, buildYohakuTheme
│   ├── shell/                   # YohakuShell (flat 3-tab bottom bar)
│   ├── library/                 # YohakuLibraryPage, YohakuBookDetailPage
│   ├── statistics/              # ReadingSession, ReadingSessionStore, YohakuAnnualHeatmap,
│   │                            # YohakuStatisticsPage, ReadingSummaryCard (monthly/yearly export)
│   ├── profile/                 # UserProfileStore (local avatar & display name)
│   ├── backup/                  # YohakuDataPortability (versioned JSON & full ZIP backup/merge)
│   └── settings/                # YohakuSettingsPage
└── engine/
    ├── pages.dart               # Full-screen local ReaderPage
    ├── local_books.dart         # Local book store & EPUB/TXT importer
    ├── library_state.dart       # Preferences, bookmarks, reading positions, rollback journal
    ├── local_platform.dart      # LocalTools bridge
    └── reader_*.dart            # Pagination, text layout, scrolling, annotations, search
```

## 3. Core Subsystems

### Local Library & Storage
- **Book storage (`<appSupportDir>/local-books-v1/`)**: Books are indexed by SHA-256 content digest (`book.json`) with original files copied verbatim to `<bookId>/original` (`linkLocalBooks = false` by default).
- **File actions (`lib/app/storage/book_file_actions.dart`)**: Off-isolate SHA-256 hashing for duplicate detection, SAF `ACTION_CREATE_DOCUMENT` byte-for-byte export, and `FileProvider` system share.

### Reading Engine
- Supports local **EPUB**, **TXT** (automatic charset detection via `juniversalchardet`), **ZIP** book bundles, and **MOBI/AZW/AZW3/PRC** (offline conversion via JNI `libmobi`).
- Horizontal paged mode, vertical CJK (`tategaki`) mode, and continuous scroll stream.
- Ruby annotations, inline illustrations, bookmarks/highlights/notes, OpenCC simplified/traditional display conversion, in-book search, and offline dictionary lookups.

### Reading Statistics, Heatmap & Summary Cards
- **`ReadingSessionStore`**: Editable reading session log with monotonic timer, midnight splitting, lifecycle pause/resume, configurable idle timeout, and per-book reading lifecycle metadata (`started_at`, `completed_at`, `reread_count`).
- **`YohakuAnnualHeatmap`**: GitHub-style annual calendar heatmap with year switcher, leap-year support, and tap-to-inspect/edit daily sessions.
- **`ReadingSummaryCard` & `UserProfileStore`**: Local-only custom display name and avatar combined into high-resolution monthly or yearly reading summary PNG cards saved/shared on device.

### Portable Backups
- **`YohakuDataPortability`**: Exports UTF-8 `snake_case` ISO-8601 Reading Records JSON (for local archival or direct sharing, e.g. WeChat) and Full Backup ZIP archives containing metadata, sessions, bookmarks, covers, and original book files, with transactional idempotent merge on import.

## 4. Android Native Bridges

Located under `android/app/src/main/kotlin/org/mewx/wenku8_flutter/` (application ID: `io.github.eurekaimer.yohaku`):

| Channel | Implementation | Responsibility |
| --- | --- | --- |
| `org.mewx.wenku8/book_documents` | `BookDocuments.kt`, `BookArchiveImport.kt` | SAF document pickers, open-with intent queue, `juniversalchardet` decoding, JNI `libmobi` import |
| `org.mewx.wenku8/local_tools` | `LocalTools.kt`, `BookImageStore.kt` | Screen wake-lock, SAF file export/import, `FileProvider` share, saving illustrations & summary cards to `Pictures/Yohaku` |
| `org.mewx.wenku8/reader_controls` & `reader_status` | `ReaderControlsPlugin.kt` | Volume-key paging, window brightness, edge-to-edge insets, clock/battery events |

## 5. Release Versioning

Flutter maps `pubspec.yaml` to Android `versionName` and `versionCode`. Settings → About automatically resolves both via `LocalTools.getAppVersion` and `YohakuAppInfo`. Tests and non-Android hosts fall back to Dart constants, which also supply the version for JSON and ZIP backups.

`./release.sh` and the version test reject mismatched constants. Local and CI builds use `aapt2` to reject APKs with `INTERNET` or `VIBRATE` before writing `dist/yohaku-v<version>-android-<abi>-release.apk` and its SHA-256 checksum.
