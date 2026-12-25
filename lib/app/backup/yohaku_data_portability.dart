import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../app_info.dart';
import '../statistics/reading_session.dart';

/// Strategy for resolving conflicts when importing records that already exist
/// locally.
enum YohakuConflictPolicy {
  /// Keeps whichever record has the newer `updated_at` timestamp.
  /// Equal timestamps keep the local record so repeated imports never mutate
  /// local state.
  preferNewer,

  /// Always preserves existing local records on conflict.
  preferLocal,

  /// Replaces existing local records with imported records on conflict.
  preferImported,
}

/// Thrown when an import package declares a `schema_version` newer than this
/// version of Yohaku supports.
class YohakuUnsupportedSchemaException implements Exception {
  YohakuUnsupportedSchemaException({
    required this.foundVersion,
    required this.supportedVersion,
    String? message,
  }) : message =
           message ??
           '此备份来自更新版本的 Yohaku（schema v$foundVersion），请更新应用后再导入 '
               '(Unsupported backup schema v$foundVersion; '
               'max supported is v$supportedVersion).';

  final int foundVersion;
  final int supportedVersion;
  final String message;

  @override
  String toString() => message;
}

/// Portable book metadata & reading progress record for Yohaku exports/imports.
class YohakuExportBook {
  const YohakuExportBook({
    required this.id,
    required this.title,
    this.author = '',
    this.volume,
    this.format = 'epub',
    this.status = BookReadingStatus.unread,
    this.progress = 0.0,
    this.chapterIndex,
    this.chapterCount,
    this.fileName,
    this.fileSizeBytes,
    this.fileSha256,
    this.coverPath,
    this.filePath,
    this.startedAt,
    this.completedAt,
    this.rereadCount = 0,
    this.isPublicForBlog = true,
    this.tags = const <String>[],
    this.summary,
    this.addedAt,
    this.updatedAt,
    this.timezoneOffsetMinutes,
    this.totalReadingSeconds,
  });

  final String id;
  final String title;
  final String author;
  final int? volume;

  /// Normalized lower-case format extension (e.g. `epub`, `txt`).
  final String format;
  final BookReadingStatus status;

  /// Reading progress in `[0.0, 1.0]`.
  final double progress;
  final int? chapterIndex;
  final int? chapterCount;
  final String? fileName;
  final int? fileSizeBytes;

  /// Lower-case hex SHA-256 of the original file, if known.
  final String? fileSha256;

  /// Archive-relative cover path (e.g. `covers/<bookId>.jpg`). Never an
  /// absolute filesystem path.
  final String? coverPath;

  /// Archive-relative original file path (e.g. `files/<bookId>/<fileName>`).
  /// Never an absolute filesystem path.
  final String? filePath;

  /// Civil date `YYYY-MM-DD`.
  final String? startedAt;

  /// Civil date `YYYY-MM-DD`.
  final String? completedAt;
  final int rereadCount;
  final bool isPublicForBlog;
  final List<String> tags;
  final String? summary;
  final DateTime? addedAt;
  final DateTime? updatedAt;
  final int? timezoneOffsetMinutes;
  final int? totalReadingSeconds;

  String? get normalizedSha256 {
    final value = fileSha256?.trim().toLowerCase();
    if (value == null || value.isEmpty) return null;
    return value;
  }

  YohakuExportBook copyWith({
    String? id,
    String? title,
    String? author,
    int? volume,
    bool clearVolume = false,
    String? format,
    BookReadingStatus? status,
    double? progress,
    int? chapterIndex,
    bool clearChapterIndex = false,
    int? chapterCount,
    bool clearChapterCount = false,
    String? fileName,
    bool clearFileName = false,
    int? fileSizeBytes,
    bool clearFileSizeBytes = false,
    String? fileSha256,
    bool clearFileSha256 = false,
    String? coverPath,
    bool clearCoverPath = false,
    String? filePath,
    bool clearFilePath = false,
    String? startedAt,
    bool clearStartedAt = false,
    String? completedAt,
    bool clearCompletedAt = false,
    int? rereadCount,
    bool? isPublicForBlog,
    List<String>? tags,
    String? summary,
    bool clearSummary = false,
    DateTime? addedAt,
    bool clearAddedAt = false,
    DateTime? updatedAt,
    bool clearUpdatedAt = false,
    int? timezoneOffsetMinutes,
    int? totalReadingSeconds,
    bool clearTotalReadingSeconds = false,
  }) => YohakuExportBook(
    id: id ?? this.id,
    title: title ?? this.title,
    author: author ?? this.author,
    volume: clearVolume ? null : (volume ?? this.volume),
    format: format ?? this.format,
    status: status ?? this.status,
    progress: (progress ?? this.progress).clamp(0.0, 1.0).toDouble(),
    chapterIndex: clearChapterIndex
        ? null
        : (chapterIndex ?? this.chapterIndex),
    chapterCount: clearChapterCount
        ? null
        : (chapterCount ?? this.chapterCount),
    fileName: clearFileName ? null : (fileName ?? this.fileName),
    fileSizeBytes: clearFileSizeBytes
        ? null
        : (fileSizeBytes ?? this.fileSizeBytes),
    fileSha256: clearFileSha256 ? null : (fileSha256 ?? this.fileSha256),
    coverPath: clearCoverPath ? null : (coverPath ?? this.coverPath),
    filePath: clearFilePath ? null : (filePath ?? this.filePath),
    startedAt: clearStartedAt ? null : (startedAt ?? this.startedAt),
    completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
    rereadCount: rereadCount ?? this.rereadCount,
    isPublicForBlog: isPublicForBlog ?? this.isPublicForBlog,
    tags: tags != null ? List<String>.unmodifiable(tags) : this.tags,
    summary: clearSummary ? null : (summary ?? this.summary),
    addedAt: clearAddedAt ? null : (addedAt ?? this.addedAt),
    updatedAt: clearUpdatedAt ? null : (updatedAt ?? this.updatedAt),
    timezoneOffsetMinutes: timezoneOffsetMinutes ?? this.timezoneOffsetMinutes,
    totalReadingSeconds: clearTotalReadingSeconds
        ? null
        : (totalReadingSeconds ?? this.totalReadingSeconds),
  );

  /// Overlays editable lifecycle metadata from [BookReadingMeta] onto this
  /// book snapshot.
  YohakuExportBook applyMeta(BookReadingMeta meta) {
    final effectiveUpdatedAt = _latestDateTime(updatedAt, meta.updatedAt);
    final mergedTags = meta.tags.isNotEmpty ? meta.tags : tags;
    return copyWith(
      status: meta.statusOverride ?? status,
      startedAt: meta.startedDate ?? startedAt,
      completedAt: meta.completedDate ?? completedAt,
      rereadCount: math.max(rereadCount, meta.rereadCount),
      isPublicForBlog: meta.isPublicForBlog,
      volume: meta.volume ?? volume,
      tags: mergedTags,
      updatedAt: effectiveUpdatedAt,
    );
  }

  /// Extracts a [BookReadingMeta] compatible with `reading_session.dart`.
  BookReadingMeta toBookReadingMeta() => BookReadingMeta(
    bookId: id,
    statusOverride: status,
    startedDate: startedAt,
    completedDate: completedAt,
    rereadCount: rereadCount,
    isPublicForBlog: isPublicForBlog,
    volume: volume,
    tags: List<String>.unmodifiable(tags),
    updatedAt: updatedAt,
  );

  Map<String, Object?> toJson({
    int? computedTotalReadingSeconds,
    String? coverPathOverride,
    String? filePathOverride,
    String? fileSha256Override,
    int? fileSizeBytesOverride,
  }) {
    final effectiveSha = _normalizeOptionalSha256(
      fileSha256Override ?? fileSha256,
    );
    final effectiveCoverPath = _sanitizeRelativeArchivePath(
      coverPathOverride ?? coverPath,
    );
    final effectiveFilePath = _sanitizeRelativeArchivePath(
      filePathOverride ?? filePath,
    );
    return <String, Object?>{
      'id': id,
      'title': title,
      'author': author,
      'volume': volume,
      'format': _normalizeFormat(format),
      'status': status.name,
      'progress': _roundProgress(progress),
      'chapter_index': chapterIndex,
      'chapter_count': chapterCount,
      'file_name': _nullIfEmpty(fileName),
      'file_size_bytes': fileSizeBytesOverride ?? fileSizeBytes,
      'file_sha256': effectiveSha,
      'cover_path': effectiveCoverPath,
      'file_path': effectiveFilePath,
      'started_at': _normalizeCivilDate(startedAt),
      'completed_at': _normalizeCivilDate(completedAt),
      'reread_count': math.max(0, rereadCount),
      'is_public': isPublicForBlog,
      'tags': List<String>.from(tags),
      'summary': _nullIfEmpty(summary),
      'added_at': addedAt == null
          ? null
          : formatIso8601WithOffset(
              addedAt!,
              offsetMinutes: timezoneOffsetMinutes,
            ),
      'updated_at': updatedAt == null
          ? null
          : formatIso8601WithOffset(
              updatedAt!,
              offsetMinutes: timezoneOffsetMinutes,
            ),
      'total_reading_seconds':
          computedTotalReadingSeconds ?? totalReadingSeconds ?? 0,
    };
  }

  /// Privacy-safe public JSON projection (excludes local paths, digests, and notes).
  Map<String, Object?> toBlogJson({required int totalReadingSeconds}) =>
      <String, Object?>{
        'id': id,
        'title': title,
        'author': author,
        'volume': volume,
        'format': _normalizeFormat(format),
        'status': status.name,
        'progress': _roundProgress(progress),
        'started_at': _normalizeCivilDate(startedAt),
        'completed_at': _normalizeCivilDate(completedAt),
        'tags': List<String>.from(tags),
        'total_reading_seconds': math.max(0, totalReadingSeconds),
      };

  bool contentEquals(YohakuExportBook other) =>
      id == other.id &&
      title == other.title &&
      author == other.author &&
      volume == other.volume &&
      _normalizeFormat(format) == _normalizeFormat(other.format) &&
      status == other.status &&
      _roundProgress(progress) == _roundProgress(other.progress) &&
      chapterIndex == other.chapterIndex &&
      chapterCount == other.chapterCount &&
      _nullIfEmpty(fileName) == _nullIfEmpty(other.fileName) &&
      fileSizeBytes == other.fileSizeBytes &&
      normalizedSha256 == other.normalizedSha256 &&
      _nullIfEmpty(coverPath) == _nullIfEmpty(other.coverPath) &&
      _nullIfEmpty(filePath) == _nullIfEmpty(other.filePath) &&
      _normalizeCivilDate(startedAt) == _normalizeCivilDate(other.startedAt) &&
      _normalizeCivilDate(completedAt) ==
          _normalizeCivilDate(other.completedAt) &&
      rereadCount == other.rereadCount &&
      isPublicForBlog == other.isPublicForBlog &&
      _stringListEquals(tags, other.tags) &&
      _nullIfEmpty(summary) == _nullIfEmpty(other.summary) &&
      _nullableDateTimeEquals(addedAt, other.addedAt) &&
      _nullableDateTimeEquals(updatedAt, other.updatedAt);

  static YohakuExportBook? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim();
    final title = raw['title']?.toString().trim();
    if (id == null || id.isEmpty || title == null || title.isEmpty) {
      return null;
    }

    DateTime? addedAt;
    int? offsetMinutes;
    if (raw['added_at'] is String && (raw['added_at'] as String).isNotEmpty) {
      try {
        final parsed = parseIso8601WithOffset(raw['added_at'] as String);
        addedAt = parsed.dateTime;
        offsetMinutes = parsed.offsetMinutes;
      } catch (_) {}
    }

    DateTime? updatedAt;
    if (raw['updated_at'] is String &&
        (raw['updated_at'] as String).isNotEmpty) {
      try {
        final parsed = parseIso8601WithOffset(raw['updated_at'] as String);
        updatedAt = parsed.dateTime;
        offsetMinutes ??= parsed.offsetMinutes;
      } catch (_) {}
    }

    final rawProgress = raw['progress'];
    final progress = rawProgress is num && rawProgress.isFinite
        ? rawProgress.toDouble().clamp(0.0, 1.0).toDouble()
        : 0.0;

    final rawTags = raw['tags'];
    final tags = rawTags is List
        ? rawTags
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList(growable: false)
        : const <String>[];

    final rawIsPublic = raw.containsKey('is_public')
        ? raw['is_public']
        : raw['is_public_for_blog'];

    return YohakuExportBook(
      id: id,
      title: title,
      author: raw['author']?.toString() ?? '',
      volume: (raw['volume'] as num?)?.toInt(),
      format: _normalizeFormat(raw['format']?.toString() ?? 'epub'),
      status: BookReadingStatus.fromWire(raw['status']?.toString()),
      progress: progress,
      chapterIndex: (raw['chapter_index'] as num?)?.toInt(),
      chapterCount: (raw['chapter_count'] as num?)?.toInt(),
      fileName: _nullIfEmpty(raw['file_name']?.toString()),
      fileSizeBytes: (raw['file_size_bytes'] as num?)?.toInt(),
      fileSha256: _normalizeOptionalSha256(raw['file_sha256']?.toString()),
      coverPath: _sanitizeRelativeArchivePath(raw['cover_path']?.toString()),
      filePath: _sanitizeRelativeArchivePath(raw['file_path']?.toString()),
      startedAt: _normalizeCivilDate(raw['started_at']?.toString()),
      completedAt: _normalizeCivilDate(raw['completed_at']?.toString()),
      rereadCount: math.max(0, (raw['reread_count'] as num?)?.toInt() ?? 0),
      isPublicForBlog: rawIsPublic is bool ? rawIsPublic : true,
      tags: tags,
      summary: _nullIfEmpty(raw['summary']?.toString()),
      addedAt: addedAt,
      updatedAt: updatedAt,
      timezoneOffsetMinutes: offsetMinutes,
      totalReadingSeconds: (raw['total_reading_seconds'] as num?)?.toInt(),
    );
  }
}

/// Portable bookmark / highlight / note record.
class YohakuExportBookmark {
  const YohakuExportBookmark({
    required this.id,
    required this.bookId,
    required this.chapterIndex,
    this.chapterId,
    required this.chapterTitle,
    this.fraction = 0.0,
    this.paragraphIndex,
    this.textOffset,
    this.quote,
    this.note,
    this.category,
    this.style = 'bookmark',
    this.createdAt,
    this.updatedAt,
    this.timezoneOffsetMinutes,
  });

  final String id;
  final String bookId;
  final int chapterIndex;
  final int? chapterId;
  final String chapterTitle;
  final double fraction;
  final int? paragraphIndex;
  final int? textOffset;
  final String? quote;
  final String? note;
  final String? category;

  /// E.g. `bookmark`, `underline`, `highlight`.
  final String style;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final int? timezoneOffsetMinutes;

  YohakuExportBookmark copyWith({
    String? id,
    String? bookId,
    int? chapterIndex,
    int? chapterId,
    String? chapterTitle,
    double? fraction,
    int? paragraphIndex,
    int? textOffset,
    String? quote,
    String? note,
    String? category,
    String? style,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? timezoneOffsetMinutes,
  }) => YohakuExportBookmark(
    id: id ?? this.id,
    bookId: bookId ?? this.bookId,
    chapterIndex: chapterIndex ?? this.chapterIndex,
    chapterId: chapterId ?? this.chapterId,
    chapterTitle: chapterTitle ?? this.chapterTitle,
    fraction: (fraction ?? this.fraction).clamp(0.0, 1.0).toDouble(),
    paragraphIndex: paragraphIndex ?? this.paragraphIndex,
    textOffset: textOffset ?? this.textOffset,
    quote: quote ?? this.quote,
    note: note ?? this.note,
    category: category ?? this.category,
    style: style ?? this.style,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    timezoneOffsetMinutes: timezoneOffsetMinutes ?? this.timezoneOffsetMinutes,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'book_id': bookId,
    'chapter_index': chapterIndex,
    'chapter_id': chapterId,
    'chapter_title': chapterTitle,
    'fraction': _roundProgress(fraction),
    'paragraph_index': paragraphIndex,
    'text_offset': textOffset,
    'quote': _nullIfEmpty(quote),
    'note': _nullIfEmpty(note),
    'category': _nullIfEmpty(category),
    'style': style,
    'created_at': createdAt == null
        ? null
        : formatIso8601WithOffset(
            createdAt!,
            offsetMinutes: timezoneOffsetMinutes,
          ),
    'updated_at': updatedAt == null
        ? null
        : formatIso8601WithOffset(
            updatedAt!,
            offsetMinutes: timezoneOffsetMinutes,
          ),
  };

  bool contentEquals(YohakuExportBookmark other) =>
      id == other.id &&
      bookId == other.bookId &&
      chapterIndex == other.chapterIndex &&
      chapterId == other.chapterId &&
      chapterTitle == other.chapterTitle &&
      _roundProgress(fraction) == _roundProgress(other.fraction) &&
      paragraphIndex == other.paragraphIndex &&
      textOffset == other.textOffset &&
      _nullIfEmpty(quote) == _nullIfEmpty(other.quote) &&
      _nullIfEmpty(note) == _nullIfEmpty(other.note) &&
      _nullIfEmpty(category) == _nullIfEmpty(other.category) &&
      style == other.style &&
      _nullableDateTimeEquals(createdAt, other.createdAt) &&
      _nullableDateTimeEquals(updatedAt, other.updatedAt);

  static YohakuExportBookmark? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim();
    final bookId = raw['book_id']?.toString().trim();
    if (id == null || id.isEmpty || bookId == null || bookId.isEmpty) {
      return null;
    }

    DateTime? createdAt;
    int? offsetMinutes;
    if (raw['created_at'] is String &&
        (raw['created_at'] as String).isNotEmpty) {
      try {
        final parsed = parseIso8601WithOffset(raw['created_at'] as String);
        createdAt = parsed.dateTime;
        offsetMinutes = parsed.offsetMinutes;
      } catch (_) {}
    }

    DateTime? updatedAt;
    if (raw['updated_at'] is String &&
        (raw['updated_at'] as String).isNotEmpty) {
      try {
        final parsed = parseIso8601WithOffset(raw['updated_at'] as String);
        updatedAt = parsed.dateTime;
        offsetMinutes ??= parsed.offsetMinutes;
      } catch (_) {}
    }

    final rawFraction = raw['fraction'];
    final fraction = rawFraction is num && rawFraction.isFinite
        ? rawFraction.toDouble().clamp(0.0, 1.0).toDouble()
        : 0.0;

    return YohakuExportBookmark(
      id: id,
      bookId: bookId,
      chapterIndex: math.max(0, (raw['chapter_index'] as num?)?.toInt() ?? 0),
      chapterId: (raw['chapter_id'] as num?)?.toInt(),
      chapterTitle: raw['chapter_title']?.toString() ?? '',
      fraction: fraction,
      paragraphIndex: (raw['paragraph_index'] as num?)?.toInt(),
      textOffset: (raw['text_offset'] as num?)?.toInt(),
      quote: _nullIfEmpty(raw['quote']?.toString()),
      note: _nullIfEmpty(raw['note']?.toString()),
      category: _nullIfEmpty(raw['category']?.toString()),
      style: _nullIfEmpty(raw['style']?.toString()) ?? 'bookmark',
      createdAt: createdAt,
      updatedAt: updatedAt,
      timezoneOffsetMinutes: offsetMinutes,
    );
  }
}

/// Portable reading & appearance preferences.
///
/// Strictly excludes absolute local paths, device IDs, and credentials.
class YohakuExportSettings {
  const YohakuExportSettings({
    this.themeMode = 'system',
    this.readerPaper = 'system',
    this.readerMode = 'scroll',
    this.fontSize = 19.0,
    this.lineHeight = 1.72,
    this.letterSpacing = 0.1,
    this.marginHorizontal = 26.0,
    this.marginVertical = 8.0,
    this.paragraphGap = 12.0,
    this.indent = false,
    this.justify = false,
    this.appLanguage = 'system',
    this.readerTypeface = 'system',
    this.keepScreenOn = false,
    this.volumePaging = false,
    this.tapPaging = false,
    this.idleTimeoutMinutes = 5,
    this.extra = const <String, Object?>{},
  });

  final String themeMode;
  final String readerPaper;
  final String readerMode;
  final double fontSize;
  final double lineHeight;
  final double letterSpacing;
  final double marginHorizontal;
  final double marginVertical;
  final double paragraphGap;
  final bool indent;
  final bool justify;
  final String appLanguage;
  final String readerTypeface;
  final bool keepScreenOn;
  final bool volumePaging;
  final bool tapPaging;
  final int idleTimeoutMinutes;
  final Map<String, Object?> extra;

  static final RegExp _forbiddenKeyPattern = RegExp(
    r'(path|dir|folder|uri|url|token|secret|password|passwd|cookie|credential|auth|device_id|android_id|installation_id|api_key)',
    caseSensitive: false,
  );

  static final RegExp _absolutePathValuePattern = RegExp(
    r'^(/|[A-Za-z]:\\|file://|content://)',
  );

  static Map<String, Object?> sanitizeExtra(Map<String, Object?> input) {
    final cleaned = <String, Object?>{};
    for (final entry in input.entries) {
      final key = entry.key.trim();
      if (key.isEmpty || _forbiddenKeyPattern.hasMatch(key)) continue;
      final value = entry.value;
      if (value is String && _absolutePathValuePattern.hasMatch(value.trim())) {
        continue;
      }
      if (value == null || value is bool || value is num || value is String) {
        cleaned[key] = value;
      }
    }
    return Map<String, Object?>.unmodifiable(cleaned);
  }

  YohakuExportSettings copyWith({
    String? themeMode,
    String? readerPaper,
    String? readerMode,
    double? fontSize,
    double? lineHeight,
    double? letterSpacing,
    double? marginHorizontal,
    double? marginVertical,
    double? paragraphGap,
    bool? indent,
    bool? justify,
    String? appLanguage,
    String? readerTypeface,
    bool? keepScreenOn,
    bool? volumePaging,
    bool? tapPaging,
    int? idleTimeoutMinutes,
    Map<String, Object?>? extra,
  }) => YohakuExportSettings(
    themeMode: themeMode ?? this.themeMode,
    readerPaper: readerPaper ?? this.readerPaper,
    readerMode: readerMode ?? this.readerMode,
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    letterSpacing: letterSpacing ?? this.letterSpacing,
    marginHorizontal: marginHorizontal ?? this.marginHorizontal,
    marginVertical: marginVertical ?? this.marginVertical,
    paragraphGap: paragraphGap ?? this.paragraphGap,
    indent: indent ?? this.indent,
    justify: justify ?? this.justify,
    appLanguage: appLanguage ?? this.appLanguage,
    readerTypeface: readerTypeface ?? this.readerTypeface,
    keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    volumePaging: volumePaging ?? this.volumePaging,
    tapPaging: tapPaging ?? this.tapPaging,
    idleTimeoutMinutes: idleTimeoutMinutes ?? this.idleTimeoutMinutes,
    extra: extra ?? this.extra,
  );

  Map<String, Object?> toJson() {
    final safeExtra = sanitizeExtra(extra);
    final safeTypeface =
        _absolutePathValuePattern.hasMatch(readerTypeface.trim())
        ? 'system'
        : readerTypeface;
    return <String, Object?>{
      'theme_mode': themeMode,
      'reader_paper': readerPaper,
      'reader_mode': readerMode,
      'font_size': fontSize,
      'line_height': lineHeight,
      'letter_spacing': letterSpacing,
      'margin_horizontal': marginHorizontal,
      'margin_vertical': marginVertical,
      'paragraph_gap': paragraphGap,
      'indent': indent,
      'justify': justify,
      'app_language': appLanguage,
      'reader_typeface': safeTypeface,
      'keep_screen_on': keepScreenOn,
      'volume_paging': volumePaging,
      'tap_paging': tapPaging,
      'idle_timeout_minutes': math.max(1, idleTimeoutMinutes),
      if (safeExtra.isNotEmpty) 'extra': safeExtra,
    };
  }

  static YohakuExportSettings? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    double readDouble(String key, double fallback, double min, double max) {
      final value = raw[key];
      if (value is num && value.isFinite) {
        return value.toDouble().clamp(min, max).toDouble();
      }
      return fallback;
    }

    String readEnum(String key, List<String> allowed, String fallback) {
      final value = raw[key]?.toString();
      return value != null && allowed.contains(value) ? value : fallback;
    }

    final rawExtra = raw['extra'];
    final safeExtra = rawExtra is Map
        ? sanitizeExtra(
            rawExtra.map((k, v) => MapEntry(k.toString(), v as Object?)),
          )
        : const <String, Object?>{};

    final rawTypeface = raw['reader_typeface']?.toString() ?? 'system';
    final safeTypeface = _absolutePathValuePattern.hasMatch(rawTypeface.trim())
        ? 'system'
        : rawTypeface;

    return YohakuExportSettings(
      themeMode: readEnum('theme_mode', const [
        'system',
        'light',
        'dark',
      ], 'system'),
      readerPaper: readEnum('reader_paper', const [
        'system',
        'milk',
        'parchment',
        'sage',
        'night',
      ], 'system'),
      readerMode: readEnum('reader_mode', const [
        'scroll',
        'paged',
        'vertical',
      ], 'scroll'),
      fontSize: readDouble('font_size', 19.0, 10.0, 40.0),
      lineHeight: readDouble('line_height', 1.72, 1.2, 2.5),
      letterSpacing: readDouble('letter_spacing', 0.1, -0.5, 4.0),
      marginHorizontal: readDouble('margin_horizontal', 26.0, 0.0, 96.0),
      marginVertical: readDouble('margin_vertical', 8.0, 0.0, 96.0),
      paragraphGap: readDouble('paragraph_gap', 12.0, 0.0, 48.0),
      indent: raw['indent'] == true,
      justify: raw['justify'] == true,
      appLanguage: readEnum('app_language', const [
        'system',
        'simplified',
        'hongKong',
        'taiwan',
      ], 'system'),
      readerTypeface: safeTypeface,
      keepScreenOn: raw['keep_screen_on'] == true,
      volumePaging: raw['volume_paging'] == true,
      tapPaging: raw['tap_paging'] == true,
      idleTimeoutMinutes: ((raw['idle_timeout_minutes'] as num?)?.toInt() ?? 5)
          .clamp(1, 120),
      extra: safeExtra,
    );
  }
}

/// Aggregated statistics snapshot (always regenerable from `sessions` +
/// `books`).
class YohakuStatisticsSnapshot {
  const YohakuStatisticsSnapshot({
    required this.totalReadingSeconds,
    required this.totalBooks,
    required this.completedBooks,
    required this.readingBooks,
    required this.unreadBooks,
    required this.readingDays,
    required this.currentStreak,
    required this.longestStreak,
    required this.yearlyTotals,
    required this.dailyHeatmap,
    required this.yearlyHeatmap,
    required this.perBookSeconds,
  });

  final int totalReadingSeconds;
  final int totalBooks;
  final int completedBooks;
  final int readingBooks;
  final int unreadBooks;
  final int readingDays;
  final int currentStreak;
  final int longestStreak;
  final Map<String, int> yearlyTotals;
  final Map<String, int> dailyHeatmap;
  final Map<String, Map<String, int>> yearlyHeatmap;
  final Map<String, int> perBookSeconds;

  /// Deterministically computes all summary metrics, streaks, yearly totals,
  /// and daily heatmaps from [books] and [sessions].
  factory YohakuStatisticsSnapshot.compute({
    required List<YohakuExportBook> books,
    required List<ReadingSession> sessions,
    DateTime? referenceDate,
  }) {
    final dailyTotals = <String, int>{};
    final perBook = <String, int>{};
    var totalSeconds = 0;

    for (final session in sessions) {
      final duration = math.max(0, session.durationSeconds);
      if (duration <= 0) continue;
      totalSeconds += duration;
      perBook[session.bookId] = (perBook[session.bookId] ?? 0) + duration;
      final split = session.splitDurationByCivilDay();
      for (final entry in split.entries) {
        if (entry.value <= 0) continue;
        dailyTotals[entry.key] = (dailyTotals[entry.key] ?? 0) + entry.value;
      }
    }

    final sortedDays = dailyTotals.keys.toList()..sort();
    final orderedDaily = <String, int>{
      for (final day in sortedDays) day: dailyTotals[day]!,
    };

    final yearlyBuckets = <String, Map<String, int>>{};
    final yearlySums = <String, int>{};
    for (final day in sortedDays) {
      final year = day.substring(0, 4);
      final seconds = dailyTotals[day]!;
      yearlySums[year] = (yearlySums[year] ?? 0) + seconds;
      final bucket = yearlyBuckets.putIfAbsent(year, () => <String, int>{});
      bucket[day] = seconds;
    }

    final sortedYears = yearlySums.keys.toList()..sort();
    final orderedYearlyTotals = <String, int>{
      for (final y in sortedYears) y: yearlySums[y]!,
    };
    final orderedYearlyHeatmap = <String, Map<String, int>>{
      for (final y in sortedYears)
        y: Map<String, int>.unmodifiable(yearlyBuckets[y]!),
    };

    final sortedBookIds = perBook.keys.toList()..sort();
    final orderedPerBook = <String, int>{
      for (final id in sortedBookIds) id: perBook[id]!,
    };

    final streaks = _computeStreaks(
      sortedDays,
      referenceDate: referenceDate ?? DateTime.now(),
    );

    var completed = 0;
    var reading = 0;
    var unread = 0;
    for (final book in books) {
      switch (book.status) {
        case BookReadingStatus.completed:
          completed++;
        case BookReadingStatus.reading:
          reading++;
        case BookReadingStatus.unread:
          unread++;
      }
    }

    return YohakuStatisticsSnapshot(
      totalReadingSeconds: totalSeconds,
      totalBooks: books.length,
      completedBooks: completed,
      readingBooks: reading,
      unreadBooks: unread,
      readingDays: sortedDays.length,
      currentStreak: streaks.current,
      longestStreak: streaks.longest,
      yearlyTotals: Map<String, int>.unmodifiable(orderedYearlyTotals),
      dailyHeatmap: Map<String, int>.unmodifiable(orderedDaily),
      yearlyHeatmap: Map<String, Map<String, int>>.unmodifiable(
        orderedYearlyHeatmap,
      ),
      perBookSeconds: Map<String, int>.unmodifiable(orderedPerBook),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'summary': <String, Object?>{
      'total_seconds': totalReadingSeconds,
      'total_books': totalBooks,
      'completed_books': completedBooks,
      'reading_books': readingBooks,
      'unread_books': unreadBooks,
      'reading_days': readingDays,
      'current_streak': currentStreak,
      'longest_streak': longestStreak,
    },
    'yearly_totals': yearlyTotals,
    'daily_heatmap': dailyHeatmap,
    'yearly_heatmap': yearlyHeatmap,
    'per_book_seconds': perBookSeconds,
  };

  /// Compact summary block for privacy-safe public JSON exports.
  Map<String, Object?> toBlogSummaryJson() => <String, Object?>{
    'total_seconds': totalReadingSeconds,
    'total_books': totalBooks,
    'completed_books': completedBooks,
    'reading_days': readingDays,
    'current_streak': currentStreak,
    'longest_streak': longestStreak,
  };

  static YohakuStatisticsSnapshot? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final summary = raw['summary'] is Map ? raw['summary'] as Map : raw;

    Map<String, int> readIntMap(Object? value) {
      if (value is! Map) return const <String, int>{};
      final out = <String, int>{};
      for (final entry in value.entries) {
        final v = entry.value;
        if (v is num && v.isFinite) {
          out[entry.key.toString()] = math.max(0, v.round());
        }
      }
      return Map<String, int>.unmodifiable(out);
    }

    final yearlyHeatmap = <String, Map<String, int>>{};
    if (raw['yearly_heatmap'] is Map) {
      for (final entry in (raw['yearly_heatmap'] as Map).entries) {
        yearlyHeatmap[entry.key.toString()] = readIntMap(entry.value);
      }
    }

    return YohakuStatisticsSnapshot(
      totalReadingSeconds: math.max(
        0,
        (summary['total_seconds'] as num?)?.round() ?? 0,
      ),
      totalBooks: math.max(0, (summary['total_books'] as num?)?.toInt() ?? 0),
      completedBooks: math.max(
        0,
        (summary['completed_books'] as num?)?.toInt() ?? 0,
      ),
      readingBooks: math.max(
        0,
        (summary['reading_books'] as num?)?.toInt() ?? 0,
      ),
      unreadBooks: math.max(0, (summary['unread_books'] as num?)?.toInt() ?? 0),
      readingDays: math.max(0, (summary['reading_days'] as num?)?.toInt() ?? 0),
      currentStreak: math.max(
        0,
        (summary['current_streak'] as num?)?.toInt() ?? 0,
      ),
      longestStreak: math.max(
        0,
        (summary['longest_streak'] as num?)?.toInt() ?? 0,
      ),
      yearlyTotals: readIntMap(raw['yearly_totals']),
      dailyHeatmap: readIntMap(raw['daily_heatmap']),
      yearlyHeatmap: Map<String, Map<String, int>>.unmodifiable(yearlyHeatmap),
      perBookSeconds: readIntMap(raw['per_book_seconds']),
    );
  }
}

/// Complete structured representation of an export/import payload.
class YohakuExportPayload {
  const YohakuExportPayload({
    this.schemaVersion = YohakuDataPortability.currentSchemaVersion,
    this.format = YohakuDataPortability.formatId,
    this.appVersion = YohakuAppInfo.version,
    required this.exportedAt,
    required this.timezone,
    required this.mode,
    required this.books,
    required this.sessions,
    this.bookmarks = const <YohakuExportBookmark>[],
    this.bookMetas = const <BookReadingMeta>[],
    this.statistics,
    this.settings,
  });

  final int schemaVersion;
  final String format;
  final String appVersion;
  final DateTime exportedAt;
  final String timezone;

  /// `"records"` for Mode 1 JSON or `"full_backup"` for Mode 2 ZIP.
  final String mode;
  final List<YohakuExportBook> books;
  final List<ReadingSession> sessions;
  final List<YohakuExportBookmark> bookmarks;
  final List<BookReadingMeta> bookMetas;
  final YohakuStatisticsSnapshot? statistics;
  final YohakuExportSettings? settings;
}

/// Raw binary file extracted from a Mode 2 full backup ZIP (`files/` or
/// `covers/`).
class YohakuExtractedFile {
  const YohakuExtractedFile({
    required this.bookId,
    required this.fileName,
    required this.archivePath,
    required this.bytes,
    required this.sha256Hex,
  });

  final String bookId;
  final String fileName;
  final String archivePath;
  final Uint8List bytes;
  final String sha256Hex;

  int get sizeBytes => bytes.length;
}

/// Non-mutating summary displayed to the user before confirming an import.
class YohakuImportPreview {
  const YohakuImportPreview({
    required this.schemaVersion,
    required this.format,
    required this.appVersion,
    required this.exportedAt,
    required this.timezone,
    required this.mode,
    required this.bookCount,
    required this.sessionCount,
    required this.bookmarkCount,
    required this.hasFiles,
    required this.fileCount,
    required this.coverCount,
    required this.duplicateSessionCount,
    required this.duplicateBookCount,
  });

  final int schemaVersion;
  final String format;
  final String? appVersion;
  final DateTime? exportedAt;
  final String? timezone;
  final String mode;
  final int bookCount;
  final int sessionCount;
  final int bookmarkCount;
  final bool hasFiles;
  final int fileCount;
  final int coverCount;
  final int duplicateSessionCount;
  final int duplicateBookCount;

  YohakuImportPreview copyWith({
    int? duplicateSessionCount,
    int? duplicateBookCount,
  }) => YohakuImportPreview(
    schemaVersion: schemaVersion,
    format: format,
    appVersion: appVersion,
    exportedAt: exportedAt,
    timezone: timezone,
    mode: mode,
    bookCount: bookCount,
    sessionCount: sessionCount,
    bookmarkCount: bookmarkCount,
    hasFiles: hasFiles,
    fileCount: fileCount,
    coverCount: coverCount,
    duplicateSessionCount: duplicateSessionCount ?? this.duplicateSessionCount,
    duplicateBookCount: duplicateBookCount ?? this.duplicateBookCount,
  );
}

/// Result of parsing an import JSON or full backup ZIP package.
class YohakuImportPackage {
  const YohakuImportPackage({
    required this.preview,
    required this.payload,
    this.files = const <String, YohakuExtractedFile>{},
    this.covers = const <String, YohakuExtractedFile>{},
    this.warnings = const <String>[],
  });

  final YohakuImportPreview preview;
  final YohakuExportPayload payload;
  final Map<String, YohakuExtractedFile> files;
  final Map<String, YohakuExtractedFile> covers;
  final List<String> warnings;
}

/// Result of merging incoming reading sessions with existing sessions.
class YohakuSessionMergeResult {
  const YohakuSessionMergeResult({
    required this.sessions,
    required this.addedCount,
    required this.updatedCount,
    required this.skippedDuplicateCount,
    required this.snapshot,
  });

  final List<ReadingSession> sessions;
  final int addedCount;
  final int updatedCount;
  final int skippedDuplicateCount;

  /// Immutable snapshot of the pre-merge `existing` list.
  final List<ReadingSession> snapshot;
}

/// Result of merging incoming books with existing books.
class YohakuBookMergeResult {
  const YohakuBookMergeResult({
    required this.books,
    required this.addedCount,
    required this.updatedCount,
    required this.skippedDuplicateCount,
    required this.bookIdRemap,
    required this.snapshot,
  });

  final List<YohakuExportBook> books;
  final int addedCount;
  final int updatedCount;
  final int skippedDuplicateCount;

  /// Maps incoming `book.id` -> existing `book.id` when matched by
  /// `file_sha256` under a different ID.
  final Map<String, String> bookIdRemap;

  /// Immutable snapshot of the pre-merge `existing` list.
  final List<YohakuExportBook> snapshot;
}

/// Result of merging incoming bookmarks with existing bookmarks.
class YohakuBookmarkMergeResult {
  const YohakuBookmarkMergeResult({
    required this.bookmarks,
    required this.addedCount,
    required this.updatedCount,
    required this.skippedDuplicateCount,
    required this.snapshot,
  });

  final List<YohakuExportBookmark> bookmarks;
  final int addedCount;
  final int updatedCount;
  final int skippedDuplicateCount;
  final List<YohakuExportBookmark> snapshot;
}

/// Immutable pre-merge state captured before executing [YohakuDataPortability.mergePayloads].
class YohakuImportSnapshot {
  const YohakuImportSnapshot({
    required this.books,
    required this.sessions,
    required this.bookmarks,
    required this.bookMetas,
    required this.settings,
  });

  final List<YohakuExportBook> books;
  final List<ReadingSession> sessions;
  final List<YohakuExportBookmark> bookmarks;
  final Map<String, BookReadingMeta> bookMetas;
  final YohakuExportSettings? settings;
}

/// Complete result of a transactional payload merge.
class YohakuImportResult {
  const YohakuImportResult({
    required this.books,
    required this.sessions,
    required this.bookmarks,
    required this.bookMetas,
    required this.settings,
    required this.statistics,
    required this.addedBooks,
    required this.updatedBooks,
    required this.skippedDuplicateBooks,
    required this.addedSessions,
    required this.updatedSessions,
    required this.skippedDuplicateSessions,
    required this.addedBookmarks,
    required this.updatedBookmarks,
    required this.skippedDuplicateBookmarks,
    required this.bookIdRemap,
    required this.snapshot,
  });

  final List<YohakuExportBook> books;
  final List<ReadingSession> sessions;
  final List<YohakuExportBookmark> bookmarks;
  final Map<String, BookReadingMeta> bookMetas;
  final YohakuExportSettings? settings;
  final YohakuStatisticsSnapshot statistics;
  final int addedBooks;
  final int updatedBooks;
  final int skippedDuplicateBooks;
  final int addedSessions;
  final int updatedSessions;
  final int skippedDuplicateSessions;
  final int addedBookmarks;
  final int updatedBookmarks;
  final int skippedDuplicateBookmarks;
  final Map<String, String> bookIdRemap;

  /// Pre-merge immutable snapshot preserved for caller rollback if persistence
  /// fails downstream.
  final YohakuImportSnapshot snapshot;
}

/// Pure-Dart, UI-independent data portability engine for Yohaku.
///
/// Supports:
/// 1. Reading Records JSON (`encodeReadingRecordsJson`)
/// 2. Full Backup ZIP (`buildFullBackupZipBytes` / `writeFullBackupZipFile`)
/// 3. Privacy-safe Public Summary JSON (`encodeBlogDataJson`)
/// 4. Unified Import, Preview, Schema Validation & Idempotent Merge
///    (`parseImportBytes`, `parseImportJson`, `mergeSessions`, `mergeBooks`,
///    `mergeBookmarks`, `mergePayloads`).
class YohakuDataPortability {
  const YohakuDataPortability._();

  static const int currentSchemaVersion = 1;
  static const String formatId = 'yohaku-reader-export';
  static const String blogFormatId = 'yohaku-blog-export';
  static const String archiveRootDir = 'reader-export';

  static const int maxJsonBytes = 32 * 1024 * 1024;
  static const int maxArchiveBytes = 512 * 1024 * 1024;
  static const int maxArchiveEntryBytes = 128 * 1024 * 1024;
  static const int maxArchiveEntries = 20000;

  // ---------------------------------------------------------------------------
  // Export Mode 1 — Reading Records JSON
  // ---------------------------------------------------------------------------

  /// Encodes all reading records into a single UTF-8 JSON document (`mode: "records"`).
  static String encodeReadingRecordsJson({
    required List<YohakuExportBook> books,
    required List<ReadingSession> sessions,
    List<BookReadingMeta> bookMetas = const <BookReadingMeta>[],
    List<YohakuExportBookmark> bookmarks = const <YohakuExportBookmark>[],
    YohakuExportSettings? settings,
    String appVersion = YohakuAppInfo.version,
    DateTime? exportedAt,
    String? timezone,
    DateTime? statisticsReferenceDate,
    bool pretty = true,
  }) {
    final now = exportedAt ?? DateTime.now();
    final tz = timezone ?? formatTimezoneOffset(now.timeZoneOffset.inMinutes);
    final effectiveBooks = _applyBookMetas(books, bookMetas);
    final stats = YohakuStatisticsSnapshot.compute(
      books: effectiveBooks,
      sessions: sessions,
      referenceDate: statisticsReferenceDate ?? now,
    );

    final document = <String, Object?>{
      'schema_version': currentSchemaVersion,
      'format': formatId,
      'app_version': appVersion,
      'exported_at': formatIso8601WithOffset(now),
      'timezone': tz,
      'mode': 'records',
      'books': effectiveBooks
          .map(
            (b) => b.toJson(
              computedTotalReadingSeconds: stats.perBookSeconds[b.id] ?? 0,
            ),
          )
          .toList(growable: false),
      'sessions': sessions.map(_serializeSession).toList(growable: false),
      'bookmarks': bookmarks.map((m) => m.toJson()).toList(growable: false),
      'statistics': stats.toJson(),
      'settings': settings?.toJson(),
    };

    return _encodeJson(document, pretty: pretty);
  }

  // ---------------------------------------------------------------------------
  // Export Mode 2 — Full Backup ZIP
  // ---------------------------------------------------------------------------

  /// Builds a full backup ZIP archive containing structured JSON/JSONL files,
  /// optional covers (`reader-export/covers/<bookId>.<ext>`), and optional
  /// byte-for-byte original book files (`reader-export/files/<bookId>/<originalFileName>`).
  static Future<Uint8List> buildFullBackupZipBytes({
    required List<YohakuExportBook> books,
    required List<ReadingSession> sessions,
    List<BookReadingMeta> bookMetas = const <BookReadingMeta>[],
    List<YohakuExportBookmark> bookmarks = const <YohakuExportBookmark>[],
    YohakuExportSettings? settings,
    Map<String, File>? bookFiles,
    Map<String, File>? coverFiles,
    Map<String, ({String fileName, Uint8List bytes})>? bookFileBytes,
    Map<String, ({String extension, Uint8List bytes})>? coverBytes,
    String appVersion = YohakuAppInfo.version,
    DateTime? exportedAt,
    String? timezone,
    DateTime? statisticsReferenceDate,
  }) async {
    final now = exportedAt ?? DateTime.now();
    final tz = timezone ?? formatTimezoneOffset(now.timeZoneOffset.inMinutes);
    final effectiveBooks = _applyBookMetas(books, bookMetas);
    final stats = YohakuStatisticsSnapshot.compute(
      books: effectiveBooks,
      sessions: sessions,
      referenceDate: statisticsReferenceDate ?? now,
    );

    final archive = Archive();
    final includedBookPaths = <String, String>{};
    final includedBookSha = <String, String>{};
    final includedBookSize = <String, int>{};
    final includedCoverPaths = <String, String>{};

    final bookById = <String, YohakuExportBook>{
      for (final b in effectiveBooks) b.id: b,
    };

    // 1. Collect covers (in-memory bytes take precedence over Files if both exist).
    final coverIds = <String>{
      ...?coverFiles?.keys,
      ...?coverBytes?.keys,
    }.toList()..sort();

    for (final bookId in coverIds) {
      final safeBookId = _sanitizePathSegment(bookId);
      if (safeBookId == null) continue;

      Uint8List? rawBytes;
      String ext = 'jpg';

      final mem = coverBytes?[bookId];
      if (mem != null && mem.bytes.isNotEmpty) {
        rawBytes = mem.bytes;
        ext = _normalizeExtension(mem.extension, fallback: 'jpg');
      } else {
        final file = coverFiles?[bookId];
        if (file != null && await file.exists()) {
          rawBytes = await file.readAsBytes();
          ext = _normalizeExtension(
            _extensionOfFileName(file.path),
            fallback: 'jpg',
          );
        }
      }

      if (rawBytes == null || rawBytes.isEmpty) continue;
      final relPath = 'covers/$safeBookId.$ext';
      includedCoverPaths[bookId] = relPath;
      archive.addFile(
        ArchiveFile('$archiveRootDir/$relPath', rawBytes.length, rawBytes),
      );
    }

    // 2. Collect byte-for-byte original book files.
    final fileIds = <String>{
      ...?bookFiles?.keys,
      ...?bookFileBytes?.keys,
    }.toList()..sort();

    for (final bookId in fileIds) {
      final safeBookId = _sanitizePathSegment(bookId);
      if (safeBookId == null) continue;

      Uint8List? rawBytes;
      String? rawName;

      final mem = bookFileBytes?[bookId];
      if (mem != null && mem.bytes.isNotEmpty) {
        rawBytes = mem.bytes;
        rawName = mem.fileName;
      } else {
        final file = bookFiles?[bookId];
        if (file != null && await file.exists()) {
          rawBytes = await file.readAsBytes();
          rawName = bookById[bookId]?.fileName ?? _baseName(file.path);
        }
      }

      if (rawBytes == null || rawBytes.isEmpty) continue;
      final fallbackExt = _normalizeFormat(bookById[bookId]?.format ?? 'epub');
      final safeFileName =
          _sanitizeFileName(rawName) ?? '$safeBookId.$fallbackExt';
      final relPath = 'files/$safeBookId/$safeFileName';
      includedBookPaths[bookId] = relPath;
      includedBookSize[bookId] = rawBytes.length;
      includedBookSha[bookId] = sha256.convert(rawBytes).toString();
      archive.addFile(
        ArchiveFile('$archiveRootDir/$relPath', rawBytes.length, rawBytes),
      );
    }

    // 3. Serialize JSON / JSONL entries.
    final booksJson = _encodeJson(
      effectiveBooks
          .map(
            (b) => b.toJson(
              computedTotalReadingSeconds: stats.perBookSeconds[b.id] ?? 0,
              coverPathOverride: includedCoverPaths[b.id],
              filePathOverride: includedBookPaths[b.id],
              fileSha256Override: includedBookSha[b.id],
              fileSizeBytesOverride: includedBookSize[b.id],
            ),
          )
          .toList(growable: false),
      pretty: true,
    );

    final sessionsJsonl = encodeSessionsJsonl(sessions);

    final bookmarksJson = _encodeJson(
      bookmarks.map((m) => m.toJson()).toList(growable: false),
      pretty: true,
    );

    final statisticsJson = _encodeJson(stats.toJson(), pretty: true);

    final settingsJson = _encodeJson(
      (settings ?? const YohakuExportSettings()).toJson(),
      pretty: true,
    );

    final manifestJson = _encodeJson(<String, Object?>{
      'schema_version': currentSchemaVersion,
      'format': formatId,
      'app_version': appVersion,
      'exported_at': formatIso8601WithOffset(now),
      'timezone': tz,
      'mode': 'full_backup',
      'contents': <String, Object?>{
        'books': 'books.json',
        'sessions': 'sessions.jsonl',
        'bookmarks': 'bookmarks.json',
        'statistics': 'statistics.json',
        'settings': 'settings.json',
        'covers_dir': 'covers/',
        'files_dir': 'files/',
      },
      'counts': <String, Object?>{
        'books': effectiveBooks.length,
        'sessions': sessions.length,
        'bookmarks': bookmarks.length,
        'covers': includedCoverPaths.length,
        'files': includedBookPaths.length,
      },
      'has_files': includedBookPaths.isNotEmpty,
    }, pretty: true);

    void addUtf8Entry(String relativePath, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(
        ArchiveFile('$archiveRootDir/$relativePath', bytes.length, bytes),
      );
    }

    addUtf8Entry('manifest.json', manifestJson);
    addUtf8Entry('books.json', booksJson);
    addUtf8Entry('sessions.jsonl', sessionsJsonl);
    addUtf8Entry('bookmarks.json', bookmarksJson);
    addUtf8Entry('statistics.json', statisticsJson);
    addUtf8Entry('settings.json', settingsJson);

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  /// Atomically writes a full backup ZIP archive to [targetFile] via a
  /// temporary sibling file + rename.
  static Future<File> writeFullBackupZipFile({
    required File targetFile,
    required List<YohakuExportBook> books,
    required List<ReadingSession> sessions,
    List<BookReadingMeta> bookMetas = const <BookReadingMeta>[],
    List<YohakuExportBookmark> bookmarks = const <YohakuExportBookmark>[],
    YohakuExportSettings? settings,
    Map<String, File>? bookFiles,
    Map<String, File>? coverFiles,
    Map<String, ({String fileName, Uint8List bytes})>? bookFileBytes,
    Map<String, ({String extension, Uint8List bytes})>? coverBytes,
    String appVersion = YohakuAppInfo.version,
    DateTime? exportedAt,
    String? timezone,
    DateTime? statisticsReferenceDate,
  }) async {
    final zipBytes = await buildFullBackupZipBytes(
      books: books,
      sessions: sessions,
      bookMetas: bookMetas,
      bookmarks: bookmarks,
      settings: settings,
      bookFiles: bookFiles,
      coverFiles: coverFiles,
      bookFileBytes: bookFileBytes,
      coverBytes: coverBytes,
      appVersion: appVersion,
      exportedAt: exportedAt,
      timezone: timezone,
      statisticsReferenceDate: statisticsReferenceDate,
    );

    await targetFile.parent.create(recursive: true);
    final tempFile = File(
      '${targetFile.path}.tmp-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await tempFile.writeAsBytes(zipBytes, flush: true);
      return await tempFile.rename(targetFile.path);
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Privacy-Safe Public Summary JSON Export
  // ---------------------------------------------------------------------------

  /// Encodes a strictly privacy-safe public summary JSON payload
  /// (`format: "yohaku-blog-export"`).
  ///
  /// Privacy guarantees:
  /// - Only includes books where `isPublicForBlog == true`.
  /// - Excludes sessions belonging to explicitly private books
  ///   (`isPublicForBlog == false`).
  /// - Strictly excludes original files, local file paths, `file_sha256`,
  ///   bookmarks, notes, highlights, device IDs, and second-level session
  ///   `started_at`/`ended_at` routine timestamps.
  static String encodeBlogDataJson({
    required List<YohakuExportBook> books,
    required List<ReadingSession> sessions,
    List<BookReadingMeta> bookMetas = const <BookReadingMeta>[],
    DateTime? exportedAt,
    String? timezone,
    DateTime? statisticsReferenceDate,
    bool pretty = true,
  }) {
    final now = exportedAt ?? DateTime.now();
    final tz = timezone ?? formatTimezoneOffset(now.timeZoneOffset.inMinutes);
    final effectiveBooks = _applyBookMetas(books, bookMetas);

    final privateBookIds = <String>{
      for (final b in effectiveBooks)
        if (!b.isPublicForBlog) b.id,
      for (final m in bookMetas)
        if (!m.isPublicForBlog) m.bookId,
    };

    final publicBooks = effectiveBooks
        .where((b) => b.isPublicForBlog)
        .toList(growable: false);

    final publicSessions = sessions
        .where((s) => !privateBookIds.contains(s.bookId))
        .toList(growable: false);

    final stats = YohakuStatisticsSnapshot.compute(
      books: publicBooks,
      sessions: publicSessions,
      referenceDate: statisticsReferenceDate ?? now,
    );

    final document = <String, Object?>{
      'schema_version': currentSchemaVersion,
      'format': blogFormatId,
      'exported_at': formatIso8601WithOffset(now),
      'timezone': tz,
      'summary': stats.toBlogSummaryJson(),
      'yearly_heatmap': stats.yearlyHeatmap,
      'books': publicBooks
          .map(
            (b) => b.toBlogJson(
              totalReadingSeconds: stats.perBookSeconds[b.id] ?? 0,
            ),
          )
          .toList(growable: false),
    };

    return _encodeJson(document, pretty: pretty);
  }

  // ---------------------------------------------------------------------------
  // JSONL Utilities (Sessions)
  // ---------------------------------------------------------------------------

  /// Encodes reading sessions as newline-delimited JSON (JSONL).
  static String encodeSessionsJsonl(List<ReadingSession> sessions) {
    if (sessions.isEmpty) return '';
    final buffer = StringBuffer();
    for (final session in sessions) {
      buffer.writeln(jsonEncode(_serializeSession(session)));
    }
    return buffer.toString();
  }

  /// Parses newline-delimited JSON (JSONL) into [ReadingSession] records.
  static List<ReadingSession> parseSessionsJsonl(
    String text, {
    List<String>? warnings,
  }) {
    final cleaned = _stripUtf8Bom(text);
    final result = <ReadingSession>[];
    final lines = const LineSplitter().convert(cleaned);
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      try {
        final decoded = jsonDecode(line);
        final session = ReadingSession.tryFromJson(decoded);
        if (session == null) {
          warnings?.add('Skipped invalid session at line ${i + 1}.');
          continue;
        }
        result.add(session);
      } catch (_) {
        warnings?.add('Skipped malformed JSONL session at line ${i + 1}.');
      }
    }
    return List<ReadingSession>.unmodifiable(result);
  }

  // ---------------------------------------------------------------------------
  // Import & Preview
  // ---------------------------------------------------------------------------

  /// Auto-detects ZIP vs JSON from raw bytes and parses the import package
  /// without mutating any local state.
  static YohakuImportPackage parseImportBytes(
    Uint8List bytes, {
    List<YohakuExportBook> existingBooks = const <YohakuExportBook>[],
    List<ReadingSession> existingSessions = const <ReadingSession>[],
  }) {
    if (bytes.isEmpty) {
      throw const FormatException('导入文件为空 (Import file is empty).');
    }
    if (_looksLikeZip(bytes)) {
      return _parseFullBackupZipBytes(
        bytes,
        existingBooks: existingBooks,
        existingSessions: existingSessions,
      );
    }
    if (bytes.length > maxJsonBytes) {
      throw const FormatException(
        'JSON 备份文件过大，超过 32 MiB 上限 (JSON backup exceeds 32 MiB limit).',
      );
    }
    final text = utf8.decode(bytes);
    return parseImportJson(
      text,
      existingBooks: existingBooks,
      existingSessions: existingSessions,
    );
  }

  /// Parses a Mode 1 single-file reading records JSON document.
  static YohakuImportPackage parseImportJson(
    String jsonText, {
    List<YohakuExportBook> existingBooks = const <YohakuExportBook>[],
    List<ReadingSession> existingSessions = const <ReadingSession>[],
  }) {
    final cleaned = _stripUtf8Bom(jsonText).trim();
    if (cleaned.isEmpty) {
      throw const FormatException('导入文件为空 (Import JSON is empty).');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(cleaned);
    } catch (error) {
      throw FormatException('JSON 格式解析失败 (Invalid JSON): $error');
    }
    if (decoded is! Map) {
      throw const FormatException(
        'JSON 顶层必须是对象 (Top-level JSON value must be an object).',
      );
    }

    final header = _validateHeader(decoded);
    final warnings = <String>[];

    final books = _parseBookList(decoded['books'], warnings);
    final sessions = _parseSessionList(decoded['sessions'], warnings);
    final bookmarks = _parseBookmarkList(decoded['bookmarks'], warnings);
    final bookMetas = books
        .map((b) => b.toBookReadingMeta())
        .toList(growable: false);
    final settings = YohakuExportSettings.tryFromJson(decoded['settings']);
    final statistics =
        YohakuStatisticsSnapshot.tryFromJson(decoded['statistics']) ??
        YohakuStatisticsSnapshot.compute(
          books: books,
          sessions: sessions,
          referenceDate: header.exportedAt,
        );

    final payload = YohakuExportPayload(
      schemaVersion: header.schemaVersion,
      format: header.format,
      appVersion: header.appVersion,
      exportedAt: header.exportedAt,
      timezone: header.timezone,
      mode: header.mode,
      books: books,
      sessions: sessions,
      bookmarks: bookmarks,
      bookMetas: bookMetas,
      statistics: statistics,
      settings: settings,
    );

    final preview = _buildPreview(
      payload: payload,
      fileCount: 0,
      coverCount: 0,
      existingBooks: existingBooks,
      existingSessions: existingSessions,
    );

    return YohakuImportPackage(
      preview: preview,
      payload: payload,
      warnings: List<String>.unmodifiable(warnings),
    );
  }

  /// Convenience wrapper for reading and parsing a JSON or ZIP file from disk.
  static Future<YohakuImportPackage> parseImportFile(
    File file, {
    List<YohakuExportBook> existingBooks = const <YohakuExportBook>[],
    List<ReadingSession> existingSessions = const <ReadingSession>[],
  }) async {
    if (!await file.exists()) {
      throw FileSystemException('导入文件不存在 (Import file not found)', file.path);
    }
    final bytes = await file.readAsBytes();
    return parseImportBytes(
      bytes,
      existingBooks: existingBooks,
      existingSessions: existingSessions,
    );
  }

  static YohakuImportPackage _parseFullBackupZipBytes(
    Uint8List bytes, {
    required List<YohakuExportBook> existingBooks,
    required List<ReadingSession> existingSessions,
  }) {
    if (bytes.length > maxArchiveBytes) {
      throw const FormatException(
        'ZIP 备份包超过 512 MiB 上限 (ZIP backup exceeds 512 MiB limit).',
      );
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (error) {
      throw FormatException('ZIP 备份包已损坏或无法解压 (Invalid ZIP archive): $error');
    }

    if (archive.length > maxArchiveEntries) {
      throw const FormatException(
        'ZIP 备份包包含过多条目 (ZIP archive contains too many entries).',
      );
    }

    final entries = <String, Uint8List>{};
    var totalUncompressed = 0;

    for (final file in archive) {
      if (!file.isFile) continue;
      final normalizedPath = _normalizeArchiveEntryName(file.name);
      if (normalizedPath == null) {
        throw FormatException(
          'ZIP 包含不安全路径，已拒绝导入 (Unsafe archive path): ${file.name}',
        );
      }
      if (file.size > maxArchiveEntryBytes) {
        throw FormatException(
          'ZIP 内单文件过大 (Archive entry exceeds limit): $normalizedPath',
        );
      }
      final rawBytes = _readArchiveEntryBytes(file);
      totalUncompressed += rawBytes.length;
      if (totalUncompressed > maxArchiveBytes) {
        throw const FormatException(
          'ZIP 解压后总大小超过 512 MiB 上限 (Uncompressed archive exceeds 512 MiB).',
        );
      }
      entries[normalizedPath] = rawBytes;
    }

    // Locate prefix: standard `reader-export/` or root-level manifest.json.
    final String prefix;
    if (entries.containsKey('$archiveRootDir/manifest.json')) {
      prefix = '$archiveRootDir/';
    } else if (entries.containsKey('manifest.json')) {
      prefix = '';
    } else {
      throw const FormatException(
        'ZIP 中缺少 reader-export/manifest.json (Missing reader-export/manifest.json).',
      );
    }

    final manifestText = _stripUtf8Bom(
      utf8.decode(entries['${prefix}manifest.json']!),
    );
    final Object? manifestRaw;
    try {
      manifestRaw = jsonDecode(manifestText);
    } catch (error) {
      throw FormatException('manifest.json 解析失败 (Invalid manifest): $error');
    }
    if (manifestRaw is! Map) {
      throw const FormatException('manifest.json 必须是 JSON 对象。');
    }

    final header = _validateHeader(manifestRaw, defaultMode: 'full_backup');
    final warnings = <String>[];

    // Parse books.json
    var books = const <YohakuExportBook>[];
    final booksBytes = entries['${prefix}books.json'];
    if (booksBytes != null) {
      final booksRaw = jsonDecode(_stripUtf8Bom(utf8.decode(booksBytes)));
      if (booksRaw is List) {
        books = _parseBookList(booksRaw, warnings);
      } else if (booksRaw is Map && booksRaw['books'] is List) {
        books = _parseBookList(booksRaw['books'], warnings);
      } else {
        warnings.add('books.json did not contain a list of books.');
      }
    }

    // Parse sessions.jsonl (fallback to sessions.json if present)
    var sessions = const <ReadingSession>[];
    final sessionsJsonlBytes = entries['${prefix}sessions.jsonl'];
    final sessionsJsonBytes = entries['${prefix}sessions.json'];
    if (sessionsJsonlBytes != null) {
      sessions = parseSessionsJsonl(
        utf8.decode(sessionsJsonlBytes),
        warnings: warnings,
      );
    } else if (sessionsJsonBytes != null) {
      final raw = jsonDecode(_stripUtf8Bom(utf8.decode(sessionsJsonBytes)));
      sessions = _parseSessionList(raw, warnings);
    }

    // Parse bookmarks.json
    var bookmarks = const <YohakuExportBookmark>[];
    final bookmarksBytes = entries['${prefix}bookmarks.json'];
    if (bookmarksBytes != null) {
      final raw = jsonDecode(_stripUtf8Bom(utf8.decode(bookmarksBytes)));
      if (raw is List) {
        bookmarks = _parseBookmarkList(raw, warnings);
      } else if (raw is Map && raw['bookmarks'] is List) {
        bookmarks = _parseBookmarkList(raw['bookmarks'], warnings);
      }
    }

    // Parse settings.json
    YohakuExportSettings? settings;
    final settingsBytes = entries['${prefix}settings.json'];
    if (settingsBytes != null) {
      try {
        final raw = jsonDecode(_stripUtf8Bom(utf8.decode(settingsBytes)));
        settings = YohakuExportSettings.tryFromJson(raw);
      } catch (_) {
        warnings.add('Skipped malformed settings.json.');
      }
    }

    // Parse statistics.json (or recompute deterministically)
    YohakuStatisticsSnapshot? statistics;
    final statsBytes = entries['${prefix}statistics.json'];
    if (statsBytes != null) {
      try {
        final raw = jsonDecode(_stripUtf8Bom(utf8.decode(statsBytes)));
        statistics = YohakuStatisticsSnapshot.tryFromJson(raw);
      } catch (_) {
        warnings.add('Recomputing statistics from sessions.');
      }
    }
    statistics ??= YohakuStatisticsSnapshot.compute(
      books: books,
      sessions: sessions,
      referenceDate: header.exportedAt,
    );

    // Extract covers (`covers/<bookId>.<ext>`) and original files
    // (`files/<bookId>/<originalFileName>`).
    final extractedCovers = <String, YohakuExtractedFile>{};
    final extractedFiles = <String, YohakuExtractedFile>{};

    final coversPrefix = '${prefix}covers/';
    final filesPrefix = '${prefix}files/';

    for (final entry in entries.entries) {
      final path = entry.key;
      final data = entry.value;
      if (path.startsWith(coversPrefix)) {
        final rest = path.substring(coversPrefix.length);
        if (rest.isEmpty || rest.contains('/')) continue;
        final dot = rest.lastIndexOf('.');
        final bookId = dot > 0 ? rest.substring(0, dot) : rest;
        if (bookId.isEmpty) continue;
        extractedCovers[bookId] = YohakuExtractedFile(
          bookId: bookId,
          fileName: rest,
          archivePath: path,
          bytes: data,
          sha256Hex: sha256.convert(data).toString(),
        );
      } else if (path.startsWith(filesPrefix)) {
        final rest = path.substring(filesPrefix.length);
        final slash = rest.indexOf('/');
        if (slash <= 0 || slash == rest.length - 1) continue;
        final bookId = rest.substring(0, slash);
        final fileName = rest.substring(slash + 1);
        if (bookId.isEmpty || fileName.contains('/')) continue;
        extractedFiles[bookId] = YohakuExtractedFile(
          bookId: bookId,
          fileName: fileName,
          archivePath: path,
          bytes: data,
          sha256Hex: sha256.convert(data).toString(),
        );
      }
    }

    final bookMetas = books
        .map((b) => b.toBookReadingMeta())
        .toList(growable: false);

    final payload = YohakuExportPayload(
      schemaVersion: header.schemaVersion,
      format: header.format,
      appVersion: header.appVersion,
      exportedAt: header.exportedAt,
      timezone: header.timezone,
      mode: header.mode,
      books: books,
      sessions: sessions,
      bookmarks: bookmarks,
      bookMetas: bookMetas,
      statistics: statistics,
      settings: settings,
    );

    final preview = _buildPreview(
      payload: payload,
      fileCount: extractedFiles.length,
      coverCount: extractedCovers.length,
      existingBooks: existingBooks,
      existingSessions: existingSessions,
    );

    return YohakuImportPackage(
      preview: preview,
      payload: payload,
      files: Map<String, YohakuExtractedFile>.unmodifiable(extractedFiles),
      covers: Map<String, YohakuExtractedFile>.unmodifiable(extractedCovers),
      warnings: List<String>.unmodifiable(warnings),
    );
  }

  // ---------------------------------------------------------------------------
  // Idempotent Merge & Conflict Resolution
  // ---------------------------------------------------------------------------

  /// Merges [incoming] sessions into [existing] according to [policy].
  ///
  /// - Deduplicates by `session.id`.
  /// - Repeating the exact same import is 100% idempotent and never
  ///   double-counts reading duration.
  /// - Never overwrites newer local records unless
  ///   `policy == YohakuConflictPolicy.preferImported`.
  /// - Captures an immutable snapshot of [existing] before merging.
  static YohakuSessionMergeResult mergeSessions(
    List<ReadingSession> existing,
    List<ReadingSession> incoming, {
    YohakuConflictPolicy policy = YohakuConflictPolicy.preferNewer,
    Map<String, String> bookIdRemap = const <String, String>{},
  }) {
    final snapshot = List<ReadingSession>.unmodifiable(existing);
    final byId = <String, ReadingSession>{for (final s in snapshot) s.id: s};

    var added = 0;
    var updated = 0;
    var skipped = 0;

    for (final rawSession in incoming) {
      final remappedBookId =
          bookIdRemap[rawSession.bookId] ?? rawSession.bookId;
      final session = remappedBookId == rawSession.bookId
          ? rawSession
          : rawSession.copyWith(bookId: remappedBookId);

      final current = byId[session.id];
      if (current == null) {
        byId[session.id] = session;
        added++;
        continue;
      }

      if (_sessionContentEquals(current, session)) {
        skipped++;
        continue;
      }

      final shouldReplace = switch (policy) {
        YohakuConflictPolicy.preferLocal => false,
        YohakuConflictPolicy.preferImported => true,
        YohakuConflictPolicy.preferNewer => session.updatedAt.isAfter(
          current.updatedAt,
        ),
      };

      if (shouldReplace) {
        byId[session.id] = session;
        updated++;
      } else {
        skipped++;
      }
    }

    final merged = byId.values.toList()
      ..sort((a, b) {
        final cmp = a.startedAt.compareTo(b.startedAt);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });

    return YohakuSessionMergeResult(
      sessions: List<ReadingSession>.unmodifiable(merged),
      addedCount: added,
      updatedCount: updated,
      skippedDuplicateCount: skipped,
      snapshot: snapshot,
    );
  }

  /// Merges [incoming] books into [existing] according to [policy].
  ///
  /// - Detects duplicates by `book.id` OR non-empty `file_sha256`.
  /// - Records `bookIdRemap[incoming.id] = existing.id` whenever a book matches
  ///   an existing book by `file_sha256` under a different ID so dependent
  ///   sessions and bookmarks re-link cleanly.
  /// - Never overwrites newer local records unless
  ///   `policy == YohakuConflictPolicy.preferImported`.
  static YohakuBookMergeResult mergeBooks(
    List<YohakuExportBook> existing,
    List<YohakuExportBook> incoming, {
    YohakuConflictPolicy policy = YohakuConflictPolicy.preferNewer,
  }) {
    final snapshot = List<YohakuExportBook>.unmodifiable(existing);
    final byId = <String, YohakuExportBook>{for (final b in snapshot) b.id: b};
    final idBySha = <String, String>{};
    for (final b in snapshot) {
      final sha = b.normalizedSha256;
      if (sha != null) idBySha[sha] = b.id;
    }

    final remap = <String, String>{};
    var added = 0;
    var updated = 0;
    var skipped = 0;

    for (final incomingBook in incoming) {
      final sha = incomingBook.normalizedSha256;
      String? matchedId;
      if (byId.containsKey(incomingBook.id)) {
        matchedId = incomingBook.id;
      } else if (sha != null && idBySha.containsKey(sha)) {
        matchedId = idBySha[sha];
      }

      if (matchedId == null) {
        byId[incomingBook.id] = incomingBook;
        if (sha != null) idBySha[sha] = incomingBook.id;
        added++;
        continue;
      }

      if (matchedId != incomingBook.id) {
        remap[incomingBook.id] = matchedId;
      }

      final current = byId[matchedId]!;
      final normalizedIncoming = matchedId == incomingBook.id
          ? incomingBook
          : incomingBook.copyWith(id: matchedId);

      if (current.contentEquals(normalizedIncoming)) {
        skipped++;
        continue;
      }

      final shouldReplace = switch (policy) {
        YohakuConflictPolicy.preferLocal => false,
        YohakuConflictPolicy.preferImported => true,
        YohakuConflictPolicy.preferNewer => _isStrictlyNewer(
          normalizedIncoming.updatedAt,
          current.updatedAt,
        ),
      };

      if (shouldReplace) {
        byId[matchedId] = normalizedIncoming;
        final nextSha = normalizedIncoming.normalizedSha256;
        if (nextSha != null) idBySha[nextSha] = matchedId;
        updated++;
      } else {
        skipped++;
      }
    }

    final merged = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));

    return YohakuBookMergeResult(
      books: List<YohakuExportBook>.unmodifiable(merged),
      addedCount: added,
      updatedCount: updated,
      skippedDuplicateCount: skipped,
      bookIdRemap: Map<String, String>.unmodifiable(remap),
      snapshot: snapshot,
    );
  }

  /// Merges [incoming] bookmarks into [existing] according to [policy].
  static YohakuBookmarkMergeResult mergeBookmarks(
    List<YohakuExportBookmark> existing,
    List<YohakuExportBookmark> incoming, {
    YohakuConflictPolicy policy = YohakuConflictPolicy.preferNewer,
    Map<String, String> bookIdRemap = const <String, String>{},
  }) {
    final snapshot = List<YohakuExportBookmark>.unmodifiable(existing);
    final byKey = <String, YohakuExportBookmark>{
      for (final m in snapshot) '${m.bookId}::${m.id}': m,
    };

    var added = 0;
    var updated = 0;
    var skipped = 0;

    for (final rawMark in incoming) {
      final mappedBookId = bookIdRemap[rawMark.bookId] ?? rawMark.bookId;
      final mark = mappedBookId == rawMark.bookId
          ? rawMark
          : rawMark.copyWith(bookId: mappedBookId);
      final key = '${mark.bookId}::${mark.id}';
      final current = byKey[key];
      if (current == null) {
        byKey[key] = mark;
        added++;
        continue;
      }
      if (current.contentEquals(mark)) {
        skipped++;
        continue;
      }
      final shouldReplace = switch (policy) {
        YohakuConflictPolicy.preferLocal => false,
        YohakuConflictPolicy.preferImported => true,
        YohakuConflictPolicy.preferNewer => _isStrictlyNewer(
          mark.updatedAt ?? mark.createdAt,
          current.updatedAt ?? current.createdAt,
        ),
      };
      if (shouldReplace) {
        byKey[key] = mark;
        updated++;
      } else {
        skipped++;
      }
    }

    final merged = byKey.values.toList()
      ..sort((a, b) {
        final cmp = a.bookId.compareTo(b.bookId);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });

    return YohakuBookmarkMergeResult(
      bookmarks: List<YohakuExportBookmark>.unmodifiable(merged),
      addedCount: added,
      updatedCount: updated,
      skippedDuplicateCount: skipped,
      snapshot: snapshot,
    );
  }

  /// Merges per-book [BookReadingMeta] maps according to [policy].
  static Map<String, BookReadingMeta> mergeBookMetas(
    Map<String, BookReadingMeta> existing,
    Iterable<BookReadingMeta> incoming, {
    YohakuConflictPolicy policy = YohakuConflictPolicy.preferNewer,
    Map<String, String> bookIdRemap = const <String, String>{},
  }) {
    final result = <String, BookReadingMeta>{...existing};
    for (final rawMeta in incoming) {
      final targetId = bookIdRemap[rawMeta.bookId] ?? rawMeta.bookId;
      final meta = targetId == rawMeta.bookId
          ? rawMeta
          : BookReadingMeta(
              bookId: targetId,
              statusOverride: rawMeta.statusOverride,
              startedDate: rawMeta.startedDate,
              completedDate: rawMeta.completedDate,
              rereadCount: rawMeta.rereadCount,
              isPublicForBlog: rawMeta.isPublicForBlog,
              volume: rawMeta.volume,
              tags: rawMeta.tags,
              updatedAt: rawMeta.updatedAt,
            );

      final current = result[targetId];
      if (current == null) {
        result[targetId] = meta;
        continue;
      }

      final shouldReplace = switch (policy) {
        YohakuConflictPolicy.preferLocal => false,
        YohakuConflictPolicy.preferImported => true,
        YohakuConflictPolicy.preferNewer => _isStrictlyNewer(
          meta.updatedAt,
          current.updatedAt,
        ),
      };
      if (shouldReplace) {
        result[targetId] = meta;
      }
    }
    return Map<String, BookReadingMeta>.unmodifiable(result);
  }

  /// Transactional high-level merge of an imported [YohakuExportPayload] into
  /// existing local collections.
  ///
  /// Captures an immutable [YohakuImportSnapshot] before performing any merge
  /// operations on fresh copies. If schema validation fails or any exception is
  /// thrown, the caller's existing collections remain completely untouched.
  static YohakuImportResult mergePayloads({
    required List<YohakuExportBook> existingBooks,
    required List<ReadingSession> existingSessions,
    List<YohakuExportBookmark> existingBookmarks =
        const <YohakuExportBookmark>[],
    Map<String, BookReadingMeta> existingBookMetas =
        const <String, BookReadingMeta>{},
    YohakuExportSettings? existingSettings,
    required YohakuExportPayload incoming,
    YohakuConflictPolicy policy = YohakuConflictPolicy.preferNewer,
    bool importSettings = false,
    DateTime? statisticsReferenceDate,
  }) {
    if (incoming.schemaVersion > currentSchemaVersion) {
      throw YohakuUnsupportedSchemaException(
        foundVersion: incoming.schemaVersion,
        supportedVersion: currentSchemaVersion,
      );
    }

    final snapshot = YohakuImportSnapshot(
      books: List<YohakuExportBook>.unmodifiable(existingBooks),
      sessions: List<ReadingSession>.unmodifiable(existingSessions),
      bookmarks: List<YohakuExportBookmark>.unmodifiable(existingBookmarks),
      bookMetas: Map<String, BookReadingMeta>.unmodifiable(existingBookMetas),
      settings: existingSettings,
    );

    final bookMerge = mergeBooks(
      snapshot.books,
      incoming.books,
      policy: policy,
    );
    final sessionMerge = mergeSessions(
      snapshot.sessions,
      incoming.sessions,
      policy: policy,
      bookIdRemap: bookMerge.bookIdRemap,
    );
    final bookmarkMerge = mergeBookmarks(
      snapshot.bookmarks,
      incoming.bookmarks,
      policy: policy,
      bookIdRemap: bookMerge.bookIdRemap,
    );
    final incomingMetas = incoming.bookMetas.isNotEmpty
        ? incoming.bookMetas
        : incoming.books.map((b) => b.toBookReadingMeta());
    final mergedMetas = mergeBookMetas(
      snapshot.bookMetas,
      incomingMetas,
      policy: policy,
      bookIdRemap: bookMerge.bookIdRemap,
    );

    final mergedSettings = importSettings && incoming.settings != null
        ? incoming.settings
        : snapshot.settings;

    final statistics = YohakuStatisticsSnapshot.compute(
      books: bookMerge.books,
      sessions: sessionMerge.sessions,
      referenceDate: statisticsReferenceDate,
    );

    return YohakuImportResult(
      books: bookMerge.books,
      sessions: sessionMerge.sessions,
      bookmarks: bookmarkMerge.bookmarks,
      bookMetas: mergedMetas,
      settings: mergedSettings,
      statistics: statistics,
      addedBooks: bookMerge.addedCount,
      updatedBooks: bookMerge.updatedCount,
      skippedDuplicateBooks: bookMerge.skippedDuplicateCount,
      addedSessions: sessionMerge.addedCount,
      updatedSessions: sessionMerge.updatedCount,
      skippedDuplicateSessions: sessionMerge.skippedDuplicateCount,
      addedBookmarks: bookmarkMerge.addedCount,
      updatedBookmarks: bookmarkMerge.updatedCount,
      skippedDuplicateBookmarks: bookmarkMerge.skippedDuplicateCount,
      bookIdRemap: bookMerge.bookIdRemap,
      snapshot: snapshot,
    );
  }

  /// Formats a numeric timezone offset in minutes as `+HH:MM` or `-HH:MM`.
  static String formatTimezoneOffset(int offsetMinutes) {
    final sign = offsetMinutes >= 0 ? '+' : '-';
    final absMin = offsetMinutes.abs();
    final hh = (absMin ~/ 60).toString().padLeft(2, '0');
    final mm = (absMin % 60).toString().padLeft(2, '0');
    return '$sign$hh:$mm';
  }

  // ---------------------------------------------------------------------------
  // Internal Helpers
  // ---------------------------------------------------------------------------

  static ({
    int schemaVersion,
    String format,
    String appVersion,
    DateTime exportedAt,
    String timezone,
    String mode,
  })
  _validateHeader(Map<Object?, Object?> raw, {String defaultMode = 'records'}) {
    final format = raw['format']?.toString().trim();
    if (format == blogFormatId) {
      throw const FormatException(
        '该文件是公开博客数据导出（yohaku-blog-export），不包含完整恢复记录，无法作为备份导入 '
        '(Blog export files cannot be imported as reader backups).',
      );
    }
    if (format != formatId) {
      throw FormatException(
        '不受支持的备份格式：$format（期望 $formatId）'
        ' (Unsupported format: $format; expected $formatId).',
      );
    }

    final versionRaw = raw['schema_version'];
    if (versionRaw is! int || versionRaw < 1) {
      throw const FormatException(
        '备份缺少有效的 schema_version 字段 (Missing or invalid schema_version).',
      );
    }
    if (versionRaw > currentSchemaVersion) {
      throw YohakuUnsupportedSchemaException(
        foundVersion: versionRaw,
        supportedVersion: currentSchemaVersion,
      );
    }

    DateTime exportedAt = DateTime.now();
    int offsetMinutes = exportedAt.timeZoneOffset.inMinutes;
    if (raw['exported_at'] is String &&
        (raw['exported_at'] as String).trim().isNotEmpty) {
      try {
        final parsed = parseIso8601WithOffset(raw['exported_at'] as String);
        exportedAt = parsed.dateTime;
        offsetMinutes = parsed.offsetMinutes;
      } catch (_) {
        throw const FormatException(
          '备份 exported_at 时间戳格式无效 (Invalid exported_at timestamp).',
        );
      }
    }

    final timezone =
        _nullIfEmpty(raw['timezone']?.toString()) ??
        formatTimezoneOffset(offsetMinutes);
    final appVersion =
        _nullIfEmpty(raw['app_version']?.toString()) ?? 'unknown';
    final mode = _nullIfEmpty(raw['mode']?.toString()) ?? defaultMode;

    return (
      schemaVersion: versionRaw,
      format: format!,
      appVersion: appVersion,
      exportedAt: exportedAt,
      timezone: timezone,
      mode: mode,
    );
  }

  static YohakuImportPreview _buildPreview({
    required YohakuExportPayload payload,
    required int fileCount,
    required int coverCount,
    required List<YohakuExportBook> existingBooks,
    required List<ReadingSession> existingSessions,
  }) {
    final existingBookIds = <String>{for (final b in existingBooks) b.id};
    final existingShas = <String>{
      for (final b in existingBooks)
        if (b.normalizedSha256 != null) b.normalizedSha256!,
    };
    var dupBooks = 0;
    for (final b in payload.books) {
      final sha = b.normalizedSha256;
      if (existingBookIds.contains(b.id) ||
          (sha != null && existingShas.contains(sha))) {
        dupBooks++;
      }
    }

    final existingSessionIds = <String>{for (final s in existingSessions) s.id};
    var dupSessions = 0;
    for (final s in payload.sessions) {
      if (existingSessionIds.contains(s.id)) dupSessions++;
    }

    return YohakuImportPreview(
      schemaVersion: payload.schemaVersion,
      format: payload.format,
      appVersion: payload.appVersion,
      exportedAt: payload.exportedAt,
      timezone: payload.timezone,
      mode: payload.mode,
      bookCount: payload.books.length,
      sessionCount: payload.sessions.length,
      bookmarkCount: payload.bookmarks.length,
      hasFiles: fileCount > 0,
      fileCount: fileCount,
      coverCount: coverCount,
      duplicateSessionCount: dupSessions,
      duplicateBookCount: dupBooks,
    );
  }

  static List<YohakuExportBook> _applyBookMetas(
    List<YohakuExportBook> books,
    List<BookReadingMeta> bookMetas,
  ) {
    if (bookMetas.isEmpty) return List<YohakuExportBook>.unmodifiable(books);
    final metaById = <String, BookReadingMeta>{
      for (final m in bookMetas) m.bookId: m,
    };
    return List<YohakuExportBook>.unmodifiable(<YohakuExportBook>[
      for (final book in books)
        if (metaById[book.id] case final meta?) book.applyMeta(meta) else book,
    ]);
  }

  static Map<String, Object?> _serializeSession(ReadingSession session) {
    final map = session.toJson();
    map['note'] = _nullIfEmpty(session.note);
    return map;
  }

  static List<YohakuExportBook> _parseBookList(
    Object? raw,
    List<String> warnings,
  ) {
    if (raw == null) return const <YohakuExportBook>[];
    if (raw is! List) {
      warnings.add('Expected books to be a JSON array.');
      return const <YohakuExportBook>[];
    }
    final out = <YohakuExportBook>[];
    for (var i = 0; i < raw.length; i++) {
      final book = YohakuExportBook.tryFromJson(raw[i]);
      if (book == null) {
        warnings.add('Skipped invalid book entry at index $i.');
        continue;
      }
      out.add(book);
    }
    return List<YohakuExportBook>.unmodifiable(out);
  }

  static List<ReadingSession> _parseSessionList(
    Object? raw,
    List<String> warnings,
  ) {
    if (raw == null) return const <ReadingSession>[];
    if (raw is! List) {
      warnings.add('Expected sessions to be a JSON array.');
      return const <ReadingSession>[];
    }
    final out = <ReadingSession>[];
    for (var i = 0; i < raw.length; i++) {
      final session = ReadingSession.tryFromJson(raw[i]);
      if (session == null) {
        warnings.add('Skipped invalid session entry at index $i.');
        continue;
      }
      out.add(session);
    }
    return List<ReadingSession>.unmodifiable(out);
  }

  static List<YohakuExportBookmark> _parseBookmarkList(
    Object? raw,
    List<String> warnings,
  ) {
    if (raw == null) return const <YohakuExportBookmark>[];
    if (raw is! List) {
      warnings.add('Expected bookmarks to be a JSON array.');
      return const <YohakuExportBookmark>[];
    }
    final out = <YohakuExportBookmark>[];
    for (var i = 0; i < raw.length; i++) {
      final mark = YohakuExportBookmark.tryFromJson(raw[i]);
      if (mark == null) {
        warnings.add('Skipped invalid bookmark entry at index $i.');
        continue;
      }
      out.add(mark);
    }
    return List<YohakuExportBookmark>.unmodifiable(out);
  }

  static bool _looksLikeZip(Uint8List bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
          (bytes[2] == 0x05 && bytes[3] == 0x06) ||
          (bytes[2] == 0x07 && bytes[3] == 0x08));

  static Uint8List _readArchiveEntryBytes(ArchiveFile file) {
    final output = OutputMemoryStream();
    file.writeContent(output);
    return output.getBytes();
  }

  static String _encodeJson(Object? value, {bool pretty = true}) => pretty
      ? const JsonEncoder.withIndent('  ').convert(value)
      : jsonEncode(value);
}

// -----------------------------------------------------------------------------
// Top-level private helpers
// -----------------------------------------------------------------------------

String _stripUtf8Bom(String text) =>
    text.startsWith('\uFEFF') ? text.substring(1) : text;

String? _nullIfEmpty(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}

String _normalizeFormat(String raw) {
  final cleaned = raw.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
  return cleaned.isEmpty ? 'epub' : cleaned;
}

String? _normalizeOptionalSha256(String? raw) {
  final value = raw?.trim().toLowerCase();
  if (value == null || value.isEmpty) return null;
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) return null;
  return value;
}

String? _normalizeCivilDate(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return value;
  if (value.length >= 10 &&
      RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(value.substring(0, 10))) {
    return value.substring(0, 10);
  }
  return null;
}

double _roundProgress(double value) =>
    (value.clamp(0.0, 1.0).toDouble() * 10000).round() / 10000;

DateTime? _latestDateTime(DateTime? a, DateTime? b) {
  if (a == null) return b;
  if (b == null) return a;
  return b.isAfter(a) ? b : a;
}

bool _isStrictlyNewer(DateTime? candidate, DateTime? current) {
  if (candidate == null) return false;
  if (current == null) return true;
  return candidate.isAfter(current);
}

bool _nullableDateTimeEquals(DateTime? a, DateTime? b) {
  if (a == null && b == null) return true;
  if (a == null || b == null) return false;
  return a.year == b.year &&
      a.month == b.month &&
      a.day == b.day &&
      a.hour == b.hour &&
      a.minute == b.minute &&
      a.second == b.second;
}

bool _stringListEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _sessionContentEquals(ReadingSession a, ReadingSession b) =>
    a.id == b.id &&
    a.bookId == b.bookId &&
    _nullableDateTimeEquals(a.startedAt, b.startedAt) &&
    _nullableDateTimeEquals(a.endedAt, b.endedAt) &&
    a.durationSeconds == b.durationSeconds &&
    a.progressBefore == b.progressBefore &&
    a.progressAfter == b.progressAfter &&
    a.source == b.source &&
    _nullableDateTimeEquals(a.createdAt, b.createdAt) &&
    _nullableDateTimeEquals(a.updatedAt, b.updatedAt) &&
    _nullIfEmpty(a.note) == _nullIfEmpty(b.note);

String? _sanitizePathSegment(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed == '.' ||
      trimmed == '..' ||
      trimmed.contains('/') ||
      trimmed.contains('\\') ||
      RegExp(r'[\x00-\x1f]').hasMatch(trimmed)) {
    return null;
  }
  return trimmed;
}

String? _sanitizeFileName(String? raw) {
  if (raw == null) return null;
  final base = raw.replaceAll('\\', '/').split('/').last.trim();
  if (base.isEmpty ||
      base == '.' ||
      base == '..' ||
      RegExp(r'[\x00-\x1f]').hasMatch(base)) {
    return null;
  }
  return base;
}

String? _sanitizeRelativeArchivePath(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim().replaceAll('\\', '/');
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('/') ||
      RegExp(r'^[A-Za-z]:/').hasMatch(trimmed) ||
      trimmed.contains('://') ||
      RegExp(r'[\x00-\x1f]').hasMatch(trimmed)) {
    return null;
  }
  final segments = trimmed.split('/');
  if (segments.any((s) => s.isEmpty || s == '.' || s == '..')) return null;
  return segments.join('/');
}

String? _normalizeArchiveEntryName(String raw) {
  var cleaned = raw.replaceAll('\\', '/').trim();
  while (cleaned.startsWith('./')) {
    cleaned = cleaned.substring(2);
  }
  if (cleaned.isEmpty ||
      cleaned.startsWith('/') ||
      RegExp(r'^[A-Za-z]:/').hasMatch(cleaned) ||
      RegExp(r'[\x00-\x1f]').hasMatch(cleaned)) {
    return null;
  }
  final segments = cleaned.split('/');
  if (segments.any((s) => s.isEmpty || s == '.' || s == '..')) return null;
  return segments.join('/');
}

String _baseName(String path) => path.replaceAll('\\', '/').split('/').last;

String _extensionOfFileName(String path) {
  final name = _baseName(path);
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1);
}

String _normalizeExtension(String raw, {required String fallback}) {
  final cleaned = raw.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
  if (!RegExp(r'^[a-z0-9]{1,8}$').hasMatch(cleaned)) return fallback;
  return cleaned;
}

({int current, int longest}) _computeStreaks(
  List<String> sortedCivilDays, {
  required DateTime referenceDate,
}) {
  if (sortedCivilDays.isEmpty) return (current: 0, longest: 0);

  DateTime? parseCivilUtc(String day) {
    final parts = day.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime.utc(y, m, d);
  }

  final utcDays = <DateTime>[];
  for (final key in sortedCivilDays) {
    final dt = parseCivilUtc(key);
    if (dt != null) utcDays.add(dt);
  }
  if (utcDays.isEmpty) return (current: 0, longest: 0);

  // Longest streak using UTC civil calendar days (DST-safe).
  var longest = 1;
  var run = 1;
  for (var i = 1; i < utcDays.length; i++) {
    final diff = utcDays[i].difference(utcDays[i - 1]).inDays;
    if (diff == 1) {
      run++;
      if (run > longest) longest = run;
    } else if (diff > 1) {
      run = 1;
    }
  }

  // Current streak: active today or yesterday relative to referenceDate.
  final daySet = sortedCivilDays.toSet();
  final todayUtc = DateTime.utc(
    referenceDate.year,
    referenceDate.month,
    referenceDate.day,
  );
  final todayKey = formatCivilDate(todayUtc);
  final yesterdayUtc = todayUtc.subtract(const Duration(days: 1));
  final yesterdayKey = formatCivilDate(yesterdayUtc);

  DateTime? cursor;
  if (daySet.contains(todayKey)) {
    cursor = todayUtc;
  } else if (daySet.contains(yesterdayKey)) {
    cursor = yesterdayUtc;
  }

  var current = 0;
  while (cursor != null && daySet.contains(formatCivilDate(cursor))) {
    current++;
    cursor = cursor.subtract(const Duration(days: 1));
  }

  return (current: current, longest: longest);
}
