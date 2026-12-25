import 'dart:math' as math;

/// Source of a reading session record.
enum ReadingSessionSource {
  automatic,
  manual,
  imported,
  legacy;

  static ReadingSessionSource fromWire(String? value) => switch (value) {
    'automatic' => ReadingSessionSource.automatic,
    'manual' => ReadingSessionSource.manual,
    'imported' => ReadingSessionSource.imported,
    'legacy' => ReadingSessionSource.legacy,
    _ => ReadingSessionSource.manual,
  };
}

/// Formats a local [DateTime] into ISO-8601 with explicit numeric timezone offset,
/// e.g. `2026-12-15T20:00:00+08:00`.
String formatIso8601WithOffset(DateTime dt, {int? offsetMinutes}) {
  final local = dt.isUtc ? dt.toLocal() : dt;
  final off = offsetMinutes ?? local.timeZoneOffset.inMinutes;
  final sign = off >= 0 ? '+' : '-';
  final absMin = off.abs();
  final oh = (absMin ~/ 60).toString().padLeft(2, '0');
  final om = (absMin % 60).toString().padLeft(2, '0');
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  final ss = local.second.toString().padLeft(2, '0');
  return '$y-$m-${d}T$hh:$mm:$ss$sign$oh:$om';
}

/// Formats a civil date `YYYY-MM-DD`.
String formatCivilDate(DateTime dt) {
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Parses an ISO-8601 string and preserves its explicit timezone offset in minutes
/// (if present), returning local [DateTime] + offsetMinutes.
({DateTime dateTime, int offsetMinutes}) parseIso8601WithOffset(String raw) {
  final trimmed = raw.trim();
  final match = RegExp(r'([+-])(\d{2}):?(\d{2})$').firstMatch(trimmed);
  final parsed = DateTime.parse(trimmed);
  if (match != null) {
    final sign = match.group(1) == '-' ? -1 : 1;
    final h = int.parse(match.group(2)!);
    final m = int.parse(match.group(3)!);
    final offset = sign * (h * 60 + m);
    // Compute wall-clock components in the recorded offset so civil date stays intact.
    final shifted = parsed.toUtc().add(Duration(minutes: offset));
    final wall = DateTime(
      shifted.year,
      shifted.month,
      shifted.day,
      shifted.hour,
      shifted.minute,
      shifted.second,
      shifted.millisecond,
    );
    return (dateTime: wall, offsetMinutes: offset);
  }
  final local = parsed.isUtc ? parsed.toLocal() : parsed;
  return (dateTime: local, offsetMinutes: local.timeZoneOffset.inMinutes);
}

/// An independent, user-editable reading session record.
class ReadingSession {
  const ReadingSession({
    required this.id,
    required this.bookId,
    required this.startedAt,
    required this.endedAt,
    required this.durationSeconds,
    this.progressBefore,
    this.progressAfter,
    required this.source,
    required this.createdAt,
    required this.updatedAt,
    this.timezoneOffsetMinutes,
    this.note,
  });

  final String id;

  /// Stable string book identifier (e.g. local numeric ID string or UUID).
  final String bookId;
  final DateTime startedAt;
  final DateTime endedAt;
  final int durationSeconds;
  final double? progressBefore;
  final double? progressAfter;
  final ReadingSessionSource source;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int? timezoneOffsetMinutes;
  final String? note;

  int get effectiveOffsetMinutes =>
      timezoneOffsetMinutes ?? startedAt.timeZoneOffset.inMinutes;

  /// Splits [durationSeconds] proportionally across calendar days spanned by
  /// [startedAt]..[endedAt]. Handles midnight crossings, leap years, and year boundaries.
  Map<String, int> splitDurationByCivilDay() {
    if (durationSeconds <= 0) return const <String, int>{};
    final startDay = DateTime(startedAt.year, startedAt.month, startedAt.day);
    final endDay = DateTime(endedAt.year, endedAt.month, endedAt.day);
    if (!endedAt.isAfter(startedAt) || startDay == endDay) {
      return <String, int>{formatCivilDate(startDay): durationSeconds};
    }

    // Walk day-by-day from startDay to endDay computing raw wall-clock span per day.
    final segments = <(String dayKey, int spanMs)>[];
    var cursor = startedAt;
    var totalSpanMs = 0;
    while (cursor.isBefore(endedAt)) {
      final nextMidnight = DateTime(cursor.year, cursor.month, cursor.day + 1);
      final segmentEnd = nextMidnight.isBefore(endedAt)
          ? nextMidnight
          : endedAt;
      final ms = segmentEnd.difference(cursor).inMilliseconds;
      if (ms > 0) {
        segments.add((formatCivilDate(cursor), ms));
        totalSpanMs += ms;
      }
      cursor = segmentEnd;
      // Guard against malformed multi-year spans (> 14 days).
      if (segments.length >= 14) break;
    }
    if (segments.isEmpty || totalSpanMs <= 0) {
      return <String, int>{formatCivilDate(startDay): durationSeconds};
    }

    final result = <String, int>{};
    var allocated = 0;
    for (var i = 0; i < segments.length; i++) {
      final (dayKey, spanMs) = segments[i];
      final seconds = i == segments.length - 1
          ? math.max(0, durationSeconds - allocated)
          : ((durationSeconds * spanMs) / totalSpanMs).round().clamp(
              0,
              durationSeconds - allocated,
            );
      allocated += seconds;
      if (seconds > 0) {
        result[dayKey] = (result[dayKey] ?? 0) + seconds;
      }
    }
    return result;
  }

  ReadingSession copyWith({
    String? id,
    String? bookId,
    DateTime? startedAt,
    DateTime? endedAt,
    int? durationSeconds,
    double? progressBefore,
    double? progressAfter,
    ReadingSessionSource? source,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? timezoneOffsetMinutes,
    String? note,
  }) => ReadingSession(
    id: id ?? this.id,
    bookId: bookId ?? this.bookId,
    startedAt: startedAt ?? this.startedAt,
    endedAt: endedAt ?? this.endedAt,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    progressBefore: progressBefore ?? this.progressBefore,
    progressAfter: progressAfter ?? this.progressAfter,
    source: source ?? this.source,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    timezoneOffsetMinutes: timezoneOffsetMinutes ?? this.timezoneOffsetMinutes,
    note: note ?? this.note,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'book_id': bookId,
    'started_at': formatIso8601WithOffset(
      startedAt,
      offsetMinutes: effectiveOffsetMinutes,
    ),
    'ended_at': formatIso8601WithOffset(
      endedAt,
      offsetMinutes: effectiveOffsetMinutes,
    ),
    'duration_seconds': durationSeconds,
    'progress_before': progressBefore,
    'progress_after': progressAfter,
    'source': source.name,
    'created_at': formatIso8601WithOffset(
      createdAt,
      offsetMinutes: effectiveOffsetMinutes,
    ),
    'updated_at': formatIso8601WithOffset(
      updatedAt,
      offsetMinutes: effectiveOffsetMinutes,
    ),
    if (note != null && note!.isNotEmpty) 'note': note,
  };

  static ReadingSession? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim();
    final bookId = raw['book_id']?.toString().trim();
    final startedRaw = raw['started_at']?.toString();
    final endedRaw = raw['ended_at']?.toString();
    final duration = raw['duration_seconds'];
    if (id == null ||
        id.isEmpty ||
        bookId == null ||
        bookId.isEmpty ||
        startedRaw == null ||
        endedRaw == null ||
        duration is! num) {
      return null;
    }
    try {
      final start = parseIso8601WithOffset(startedRaw);
      final end = parseIso8601WithOffset(endedRaw);
      final created = raw['created_at'] is String
          ? parseIso8601WithOffset(raw['created_at'] as String).dateTime
          : start.dateTime;
      final updated = raw['updated_at'] is String
          ? parseIso8601WithOffset(raw['updated_at'] as String).dateTime
          : end.dateTime;
      return ReadingSession(
        id: id,
        bookId: bookId,
        startedAt: start.dateTime,
        endedAt: end.dateTime,
        durationSeconds: math.max(0, duration.round()),
        progressBefore: (raw['progress_before'] as num?)?.toDouble().clamp(
          0.0,
          1.0,
        ),
        progressAfter: (raw['progress_after'] as num?)?.toDouble().clamp(
          0.0,
          1.0,
        ),
        source: ReadingSessionSource.fromWire(raw['source']?.toString()),
        createdAt: created,
        updatedAt: updated,
        timezoneOffsetMinutes: start.offsetMinutes,
        note: raw['note']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Per-book editable reading lifecycle dates, reading status override, re-reads, and public blog toggle.
enum BookReadingStatus {
  unread,
  reading,
  completed;

  static BookReadingStatus fromWire(String? value) => switch (value) {
    'unread' => BookReadingStatus.unread,
    'reading' => BookReadingStatus.reading,
    'completed' => BookReadingStatus.completed,
    _ => BookReadingStatus.unread,
  };
}

class BookReadingMeta {
  const BookReadingMeta({
    required this.bookId,
    this.statusOverride,
    this.startedDate,
    this.completedDate,
    this.rereadCount = 0,
    this.isPublicForBlog = true,
    this.volume,
    this.tags = const <String>[],
    this.updatedAt,
  });

  final String bookId;
  final BookReadingStatus? statusOverride;

  /// Civil date `YYYY-MM-DD`.
  final String? startedDate;

  /// Civil date `YYYY-MM-DD`.
  final String? completedDate;
  final int rereadCount;
  final bool isPublicForBlog;
  final int? volume;
  final List<String> tags;
  final DateTime? updatedAt;

  BookReadingMeta copyWith({
    BookReadingStatus? statusOverride,
    bool clearStatusOverride = false,
    String? startedDate,
    bool clearStartedDate = false,
    String? completedDate,
    bool clearCompletedDate = false,
    int? rereadCount,
    bool? isPublicForBlog,
    int? volume,
    bool clearVolume = false,
    List<String>? tags,
    DateTime? updatedAt,
  }) => BookReadingMeta(
    bookId: bookId,
    statusOverride: clearStatusOverride
        ? null
        : (statusOverride ?? this.statusOverride),
    startedDate: clearStartedDate ? null : (startedDate ?? this.startedDate),
    completedDate: clearCompletedDate
        ? null
        : (completedDate ?? this.completedDate),
    rereadCount: rereadCount ?? this.rereadCount,
    isPublicForBlog: isPublicForBlog ?? this.isPublicForBlog,
    volume: clearVolume ? null : (volume ?? this.volume),
    tags: tags ?? this.tags,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'book_id': bookId,
    'status': statusOverride?.name,
    'started_at': startedDate,
    'completed_at': completedDate,
    'reread_count': rereadCount,
    'is_public': isPublicForBlog,
    'volume': volume,
    'tags': tags,
    'updated_at': updatedAt == null
        ? null
        : formatIso8601WithOffset(updatedAt!),
  };

  static BookReadingMeta? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final bookId = raw['book_id']?.toString().trim();
    if (bookId == null || bookId.isEmpty) return null;
    DateTime? updated;
    if (raw['updated_at'] is String) {
      try {
        updated = parseIso8601WithOffset(raw['updated_at'] as String).dateTime;
      } catch (_) {}
    }
    return BookReadingMeta(
      bookId: bookId,
      statusOverride: raw['status'] is String
          ? BookReadingStatus.fromWire(raw['status'] as String)
          : null,
      startedDate: raw['started_at']?.toString(),
      completedDate: raw['completed_at']?.toString(),
      rereadCount: (raw['reread_count'] as num?)?.toInt() ?? 0,
      isPublicForBlog: raw['is_public'] is bool
          ? raw['is_public'] as bool
          : true,
      volume: (raw['volume'] as num?)?.toInt(),
      tags: raw['tags'] is List
          ? (raw['tags'] as List)
                .map((e) => e.toString())
                .where((e) => e.isNotEmpty)
                .toList()
          : const <String>[],
      updatedAt: updated,
    );
  }
}
