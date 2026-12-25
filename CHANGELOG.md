# Changelog

All notable changes to **Yohaku** are documented in this file.

## 1.0.0 — Initial Release

- **Offline-first local reader**: Independent refactoring derived from the local EPUB/TXT/CJK reading engine of `mikufoxxx/Wenku8_Flutter` (and upstream `MewX/light-novel-library_Wenku8_Android`), with all online services, accounts, cloud sync, remote updates, telemetry, and unnecessary permissions removed. Release builds declare zero `INTERNET` permission.
- **Minimalist paper UI & typography**: Warm paper Light (`#FAF9F6`) and soft ink Dark (`#171819`) themes with System follow, flat 3-tab navigation (`Library`, `Statistics`, `Settings`), and 3 bundled OFL 1.1 fonts (`Kalam`, `Monaspace Xenon`, `LXGW WenKai Screen`).
- **Full data sovereignty**:
  - Copied local storage (`linkLocalBooks = false`) with background SHA-256 duplicate detection and byte-for-byte original EPUB/TXT export/share via Android SAF & `FileProvider`.
  - Editable `ReadingSession` history, monotonic reading timer with midnight splitting, and interactive annual GitHub-style heatmap.
  - Versioned UTF-8 JSON export/share and full ZIP backup/restore with idempotent merge.
- **Personal profile & summary cards**: Local-only custom display name and avatar, plus monthly and yearly high-resolution reading summary card image export.
- **Android packaging & licensing**: Independent Application ID (`io.github.eurekaimer.yohaku`), minimalist hand-drawn adaptive & monochrome icons, GNU GPL-3.0-or-later license compliance with preserved upstream notices.
