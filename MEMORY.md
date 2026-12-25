# MEMORY.md — Project Decisions & Context

## Identity & Repository
- **App Name**: `Yohaku`.
- **Author / Maintainer**: `Eurekaimer`.
- **Repository**: Independent public GitHub repository `Eurekaimer/Yohaku`.
- **Android Application ID**: `io.github.eurekaimer.yohaku`.
- **License**: `GNU GPL-3.0-or-later` (compliant with upstream GPL & LGPL-3.0 `libmobi`). Bundled fonts remain `SIL OFL 1.1`.

## Visual & Asset Decisions
- **App Icon**: Minimalist hand-drawn ink line art with muted dusty-blue hair and sage-green eyes on a pure white `#FFFFFF` background (`assets/branding/icon.png` + Android Adaptive Icon + Android 13 monochrome layer).
- **Bundled Fonts (strictly 3)**:
  1. `Kalam` (Regular, Bold) — English primary headers
  2. `MonaspaceXenon` (Regular, Medium) — tabular statistics, progress, dates
  3. `LXGWWenKaiScreen` (v1.530 full CJK charset) — Chinese/Japanese UI and default reader body
- **Themes**: Warm paper Light (`#FAF9F6`) and soft ink Dark (`#171819`) + System follow.

## Feature Scope
- **Android-first offline reader**: Zero network permissions in Release builds; purely local EPUB/TXT/ZIP/MOBI reading.
- **Data Exchange**: Local JSON export, direct system share of JSON (e.g. WeChat via Android `FileProvider`), and full ZIP backup (including original EPUB/TXT files) with idempotent SHA-256/ID merge.
- **Profile & Summary Cards**: Local-only custom display name & avatar (`UserProfileStore`) rendered into high-resolution monthly and yearly reading summary PNG cards (`ReadingSummaryCard`).
- **Native Bridges**: `LocalTools.kt` supports `exportFile` (SAF `ACTION_CREATE_DOCUMENT`), `shareFile` (`FileProvider` + `ACTION_SEND`), and `importFile` (SAF `ACTION_OPEN_DOCUMENT` streaming up to 512 MiB). `BookImageStore.kt` saves illustrations and summary cards under `Pictures/Yohaku`.

## Toolchain Notes (Local Dev Machine)
- Flutter `3.50.4` (Dart `3.14.4`) at `~/flutter`
- Android Gradle toolchain: Gradle `9.5.0`, AGP `9.3.1`, Kotlin `2.4.20`
- Android SDK (`android-36`, `build-tools 36.0.0`, `ndk 28.2.13676358`, `cmake 3.22.1`) at `~/Android/Sdk`
- JDK 21 at `/usr/lib/jvm/java-21-openjdk`
