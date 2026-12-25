# On-Device Storage & Schema

This document describes how Yohaku persists books, reading progress, sessions, bookmarks, user profile assets, and settings locally on Android.

## 1. Storage Overview

Yohaku uses two complementary local persistence layers:

1. **App-managed file storage (`<appSupportDir>/`)** — Binary book files, covers, custom fonts, and local profile avatar.
2. **`SharedPreferences` + crash-safe rollback journal** — Reading positions, bookmarks/notes, session logs, per-book metadata, and user preferences.

No cloud database or remote sync backend exists; all data stays in the device's app-private storage unless explicitly exported or shared by the user.

## 2. File Storage Layout

```text
<appSupportDir>/
├── local-books-v1/
│   ├── index.json                  # Local book catalog index
│   └── <bookId>/
│       ├── book.json               # Metadata, chapters, format, file SHA-256
│       ├── original                # Verbatim copy of imported EPUB/TXT file
│       ├── cover.*                 # Extracted cover image (if present)
│       └── media/                  # Extracted EPUB illustrations
├── user-profile/
│   └── avatar.png                  # Local custom avatar (if configured)
└── custom-fonts/                   # User-imported custom reader fonts
```

- **Book IDs**: Derived deterministically from content SHA-256 digest (`0x60000000 | (digestPrefix & 0x1fffffff)`), preventing collisions while keeping IDs compact.
- **Original file retention**: Imports default to managed copy mode (`linkLocalBooks = false`), guaranteeing that books remain readable offline and can always be exported or shared byte-for-byte.

## 3. Preference & Record Keys

| Key | Format | Owner | Contents |
| --- | --- | --- | --- |
| `reading_position_<bookId>` | JSON | `LibraryState` | Active chapter index, character/page offset, progress percentage |
| `reader_bookmarks_<bookId>` | JSON list | `LibraryState` | Bookmarks, text highlights, and user notes |
| `novel_meta_<bookId>` | JSON | `LibraryState` | Cached display title, author, last-opened timestamp |
| `reader_style_<bookId>` | JSON | `LibraryState` | Per-book typography/layout overrides |
| `yohaku_reading_sessions_v1` | JSON list | `ReadingSessionStore` | Editable `ReadingSession` records (UTC ISO-8601 timestamps, civil date, duration seconds, book reference, note, source) |
| `yohaku_book_meta_v1` | JSON map | `ReadingSessionStore` | Per-book reading lifecycle metadata (`status`, `started_at`, `completed_at`, `reread_count`, `tags`, `updated_at`) |
| `reading_activity_v1` | JSON | `ReadingActivity` | Aggregated daily activity history (kept in sync with session store) |
| `yohaku_user_profile_v1` | JSON | `UserProfileStore` | Local display name, bio/subtitle, and managed avatar path |
| `library_restore_journal` | JSON | `LibraryState` | Transactional snapshot written before restore/merge operations |

## 4. Reading Session Consistency

- **Midnight splitting**: Continuous reading across local midnight is automatically split into separate civil-day segments so annual heatmaps and daily totals stay accurate across timezones.
- **Idle protection**: `ReadingTimerController` uses a monotonic `Stopwatch`, pauses on app lifecycle backgrounding or idle timeout, and checkpoints periodically so sudden process termination loses minimal progress.
- **Manual editing**: Adding, editing, or deleting any `ReadingSession` immediately recomputes daily/monthly/yearly totals, active streaks, and the annual heatmap.

## 5. Crash-Safe Backup & Restore

Before applying a JSON or ZIP restore/merge via `YohakuDataPortability`:

1. Incoming archive schema version and payload integrity are validated.
2. Current state is snapshotted to `library_restore_journal`.
3. Records are merged idempotently by `session.id`, `book.file_sha256`, and bookmark identity.
4. On unexpected interruption, the rollback journal ensures existing library state is never left half-written.
