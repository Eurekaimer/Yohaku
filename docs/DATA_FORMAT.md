# Yohaku Portable Data Format

> **Format ID:** `yohaku-reader-export`  
> **Schema Version:** `1` (`schema_version: 1`)  
> **Encoding:** UTF-8 (no BOM), `snake_case` keys, ISO-8601 timestamps

Yohaku stores and exports all reading data in open, self-describing, human-readable formats designed for long-term archival, device migration, sharing (e.g. sending a JSON snapshot via system share sheet / WeChat), and custom scripting.

## 1. Export Modes

| Mode | Output | Contains Book Files | Primary Use Case |
| --- | --- | --- | --- |
| **Reading Records JSON** | Single `.json` file (`yohaku-records-YYYY-MM-DD.json`) | No | Lightweight archival, sharing reading logs, scripting, statistics analysis |
| **Full Backup ZIP** | `.zip` archive (`yohaku-backup-YYYY-MM-DD.zip`) | Yes (`files/` & `covers/`) | Complete device-to-device migration and disaster recovery |

Both formats support transactional preview and **idempotent merge** on import: re-importing the same file never duplicates existing books, sessions, or bookmarks.

## 2. Reading Records JSON Structure

```json
{
  "format": "yohaku-reader-export",
  "schema_version": 1,
  "exported_at": "2026-12-26T00:30:00Z",
  "app": {
    "name": "Yohaku",
    "version": "1.0.0"
  },
  "summary": {
    "total_books": 12,
    "completed_books": 5,
    "reading_books": 3,
    "total_reading_seconds": 148200,
    "active_days": 94,
    "current_streak_days": 7,
    "longest_streak_days": 21
  },
  "books": [
    {
      "id": "1610612737",
      "title": "Example Book",
      "author": "Author Name",
      "format": "epub",
      "file_name": "example.epub",
      "file_size_bytes": 1048576,
      "file_sha256": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      "status": "reading",
      "progress": 0.42,
      "started_at": "2026-11-01",
      "completed_at": null,
      "reread_count": 0,
      "total_reading_seconds": 18600,
      "tags": ["fiction"],
      "updated_at": "2026-12-25T15:00:00Z"
    }
  ],
  "sessions": [
    {
      "id": "sess_20261225_001",
      "book_id": "1610612737",
      "book_title": "Example Book",
      "book_sha256": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      "date": "2026-12-25",
      "started_at": "2026-12-25T13:10:00Z",
      "ended_at": "2026-12-25T13:55:00Z",
      "duration_seconds": 2700,
      "source": "auto",
      "note": ""
    }
  ],
  "bookmarks": [
    {
      "id": "bm_001",
      "book_id": "1610612737",
      "chapter_index": 3,
      "chapter_title": "Chapter 4",
      "excerpt": "Selected passage...",
      "note": "Personal note",
      "created_at": "2026-12-25T13:30:00Z"
    }
  ],
  "daily_totals": {
    "2026-12-25": 2700
  }
}
```

### Field Conventions

- **Timestamps**: UTC ISO-8601 (`YYYY-MM-DDTHH:mm:ssZ`).
- **Civil dates**: Local calendar date strings (`YYYY-MM-DD`) used for heatmap bucketing, `started_at`, and `completed_at`.
- **Durations**: Non-negative integers in `duration_seconds` / `total_reading_seconds`.
- **Session `source`**: `"auto"` (recorded by reading timer), `"manual"` (user-created), or `"edited"` (user-modified).
- **Book `status`**: `"unread"`, `"reading"`, or `"completed"`.

## 3. Full Backup ZIP Layout

A Full Backup ZIP archive is a standard deflate-compressed `.zip` file containing:

```text
yohaku-backup-YYYY-MM-DD.zip
├── manifest.json       # Format ID, schema_version, exported_at, checksums & counts
├── books.json          # Full book catalog & reading lifecycle metadata
├── sessions.jsonl      # Newline-delimited JSON (one ReadingSession per line)
├── bookmarks.json      # Bookmarks, highlights, and notes per book
├── statistics.json     # Aggregated daily totals & summary counters
├── settings.json       # Portable appearance & reader typography preferences
├── covers/
│   └── <bookId>.<ext>  # Extracted cover images
└── files/
    └── <bookId>/<originalFileName>  # Verbatim original EPUB/TXT files
```

### Deduplication & Merge Rules on Import

1. **Books**: Matched first by `file_sha256`, falling back to `book.id`. Original files in `files/` are restored into app-managed storage if missing locally.
2. **Sessions**: Deduplicated by `session.id`. If an incoming session has the same `id`, the more recently updated record wins.
3. **Bookmarks**: Deduplicated by `(book_id, chapter_index, excerpt, created_at)` / bookmark `id`.
4. **Settings**: Optional during import; unknown keys are ignored safely for forward compatibility.

## 4. Quick Scripting Examples

### Python — Aggregate Monthly Reading Hours

```python
import json
from collections import defaultdict

with open("yohaku-records-2026-12-26.json", encoding="utf-8") as f:
    data = json.load(f)

monthly = defaultdict(int)
for s in data["sessions"]:
    month = s["date"][:7]  # YYYY-MM
    monthly[month] += s["duration_seconds"]

for month, secs in sorted(monthly.items()):
    print(f"{month}: {secs / 3600:.2f} hours")
```

### JavaScript / Node.js — List Completed Books

```js
import fs from "node:fs";

const data = JSON.parse(fs.readFileSync("yohaku-records-2026-12-26.json", "utf8"));
const completed = data.books.filter((b) => b.status === "completed");
for (const book of completed) {
  console.log(`${book.completed_at ?? "?"} — ${book.title} (${book.author})`);
}
```
