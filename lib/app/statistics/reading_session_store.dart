import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'reading_session.dart';

/// Persistent, offline-first store for editable reading sessions and book
/// reading lifecycle metadata.
class ReadingSessionStore extends ChangeNotifier {
  ReadingSessionStore._({
    SharedPreferences? prefs,
    Iterable<ReadingSession> sessions = const <ReadingSession>[],
    Map<String, BookReadingMeta> bookMetas = const <String, BookReadingMeta>{},
    int idleTimeoutMinutes = defaultIdleTimeoutMinutes,
  }) : _prefs = prefs,
       _idleTimeoutMinutes = idleTimeoutMinutes < 0 ? 0 : idleTimeoutMinutes {
    for (final session in sessions) {
      _sessionsById[session.id] = session;
    }
    _bookMetas.addAll(bookMetas);
  }

  /// Creates an in-memory store with no [SharedPreferences] persistence.
  /// Intended for unit and widget tests.
  factory ReadingSessionStore.inMemory({
    Iterable<ReadingSession> sessions = const <ReadingSession>[],
    Map<String, BookReadingMeta> bookMetas = const <String, BookReadingMeta>{},
    int idleTimeoutMinutes = defaultIdleTimeoutMinutes,
  }) => ReadingSessionStore._(
    sessions: sessions,
    bookMetas: bookMetas,
    idleTimeoutMinutes: idleTimeoutMinutes,
  );

  static const String sessionsPrefsKey = 'yohaku_reading_sessions_v1';
  static const String bookMetaPrefsKey = 'yohaku_book_meta_v1';
  static const String idleTimeoutPrefsKey = 'yohaku_timer_idle_minutes_v1';
  static const int defaultIdleTimeoutMinutes = 10;

  static final math.Random _random = math.Random.secure();

  final SharedPreferences? _prefs;
  final Map<String, ReadingSession> _sessionsById = <String, ReadingSession>{};
  final Map<String, BookReadingMeta> _bookMetas = <String, BookReadingMeta>{};
  int _idleTimeoutMinutes;

  List<ReadingSession>? _sortedSessionsCache;
  Map<String, int>? _dailySecondsCache;

  /// Generates a unique, URL- and JSON-safe session identifier.
  static String generateSessionId() {
    final micros = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final rand = List<String>.generate(
      8,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'rs_${micros}_$rand';
  }

  /// Loads persisted sessions, book metadata, and timer settings from
  /// [SharedPreferences].
  static Future<ReadingSessionStore> load([SharedPreferences? prefs]) async {
    final storage = prefs ?? await SharedPreferences.getInstance();
    final loadedSessions = <ReadingSession>[];
    final sessionsRaw = storage.getString(sessionsPrefsKey);
    if (sessionsRaw != null && sessionsRaw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(sessionsRaw);
        if (decoded is List) {
          for (final item in decoded) {
            final session = ReadingSession.tryFromJson(item);
            if (session != null) {
              loadedSessions.add(session);
            }
          }
        }
      } catch (_) {
        // Ignore corrupted JSON payloads and start cleanly.
      }
    }

    final loadedMetas = <String, BookReadingMeta>{};
    final metaRaw = storage.getString(bookMetaPrefsKey);
    if (metaRaw != null && metaRaw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(metaRaw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final meta = BookReadingMeta.tryFromJson(entry.value);
            if (meta != null) {
              loadedMetas[meta.bookId] = meta;
            }
          }
        } else if (decoded is List) {
          for (final item in decoded) {
            final meta = BookReadingMeta.tryFromJson(item);
            if (meta != null) {
              loadedMetas[meta.bookId] = meta;
            }
          }
        }
      } catch (_) {
        // Ignore corrupted JSON payloads and start cleanly.
      }
    }

    final idleMinutes =
        storage.getInt(idleTimeoutPrefsKey) ?? defaultIdleTimeoutMinutes;

    return ReadingSessionStore._(
      prefs: storage,
      sessions: loadedSessions,
      bookMetas: loadedMetas,
      idleTimeoutMinutes: idleMinutes < 0 ? 0 : idleMinutes,
    );
  }

  /// All reading sessions sorted by [ReadingSession.startedAt] descending.
  List<ReadingSession> get sessions {
    final cached = _sortedSessionsCache;
    if (cached != null) return cached;
    final list = _sessionsById.values.toList(growable: false)
      ..sort((a, b) {
        final byStart = b.startedAt.compareTo(a.startedAt);
        if (byStart != 0) return byStart;
        final byEnd = b.endedAt.compareTo(a.endedAt);
        if (byEnd != 0) return byEnd;
        return b.id.compareTo(a.id);
      });
    return _sortedSessionsCache = List<ReadingSession>.unmodifiable(list);
  }

  /// All persisted book reading metadata keyed by book ID.
  Map<String, BookReadingMeta> get bookMetas =>
      Map<String, BookReadingMeta>.unmodifiable(_bookMetas);

  /// Idle cutoff in minutes for automatic reading timers (`0` disables cutoff).
  int get idleTimeoutMinutes => _idleTimeoutMinutes;

  Future<void> setIdleTimeoutMinutes(int minutes) async {
    final normalized = minutes < 0 ? 0 : minutes;
    if (_idleTimeoutMinutes == normalized) return;
    _idleTimeoutMinutes = normalized;
    await _prefs?.setInt(idleTimeoutPrefsKey, _idleTimeoutMinutes);
    notifyListeners();
  }

  Future<ReadingSession> recordAutoSession(
    ReadingSession session, {
    Duration coalesceGap = const Duration(minutes: 5),
  }) => addSession(_coalesced(session, coalesceGap));

  ReadingSession _coalesced(ReadingSession session, Duration gap) {
    if (session.source != ReadingSessionSource.automatic ||
        session.note?.trim().isNotEmpty == true ||
        _sessionsById.containsKey(session.id)) {
      return session;
    }
    final start = session.startedAt.toLocal();
    final day = formatCivilDate(start);
    if (formatCivilDate(session.endedAt.toLocal()) != day) return session;
    ReadingSession? previous;
    for (final candidate in _sessionsById.values) {
      if (candidate.bookId != session.bookId ||
          candidate.source != ReadingSessionSource.automatic ||
          candidate.note?.trim().isNotEmpty == true ||
          candidate.startedAt.isAfter(start) ||
          start.difference(candidate.endedAt).abs() > gap ||
          formatCivilDate(candidate.startedAt.toLocal()) != day ||
          formatCivilDate(candidate.endedAt.toLocal()) != day) {
        continue;
      }
      if (previous == null || candidate.endedAt.isAfter(previous.endedAt)) {
        previous = candidate;
      }
    }
    if (previous == null) return session;
    final later = !session.endedAt.isBefore(previous.endedAt);
    return previous.copyWith(
      endedAt: later ? session.endedAt : previous.endedAt,
      durationSeconds: previous.durationSeconds + session.durationSeconds,
      progressAfter: later ? session.progressAfter : previous.progressAfter,
      updatedAt: DateTime.now(),
    );
  }

  /// Adds (or upserts by ID) a reading session.
  Future<ReadingSession> addSession(ReadingSession session) async {
    final normalized = session.id.trim().isEmpty
        ? session.copyWith(id: generateSessionId())
        : session;
    _sessionsById[normalized.id] = normalized;
    _invalidateCaches();
    await _persistSessions();
    notifyListeners();
    return normalized;
  }

  /// Updates an existing reading session by [ReadingSession.id].
  Future<void> updateSession(ReadingSession updated) async {
    _sessionsById[updated.id] = updated;
    _invalidateCaches();
    await _persistSessions();
    notifyListeners();
  }

  /// Deletes a single reading session by [id].
  Future<void> deleteSession(String id) async {
    if (_sessionsById.remove(id) == null) return;
    _invalidateCaches();
    await _persistSessions();
    notifyListeners();
  }

  /// Clear timed and manually dated history together, even without sessions.
  Future<void> deleteBookHistory(
    String bookId, {
    required bool keepMetadata,
  }) async {
    final before = _sessionsById.length;
    _sessionsById.removeWhere((_, session) => session.bookId == bookId);
    final meta = _bookMetas.remove(bookId);
    if (keepMetadata && meta != null) {
      _bookMetas[bookId] = meta.copyWith(
        clearStatusOverride: true,
        clearStartedDate: true,
        clearCompletedDate: true,
        rereadCount: 0,
        updatedAt: DateTime.now(),
      );
    }
    if (_sessionsById.length != before) {
      _invalidateCaches();
      await _persistSessions();
    }
    if (meta != null) await _persistBookMetas();
    // A position-only finish also needs to invalidate open card previews.
    notifyListeners();
  }

  /// Returns the [BookReadingMeta] for [bookId], or a default empty meta.
  BookReadingMeta metaFor(String bookId) =>
      _bookMetas[bookId] ?? BookReadingMeta(bookId: bookId);

  /// Saves updated metadata for a book.
  Future<void> updateBookMeta(BookReadingMeta meta) async {
    _bookMetas[meta.bookId] = meta;
    await _persistBookMetas();
    notifyListeners();
  }

  /// Idempotently merges imported sessions and optional book metadata.
  ///
  /// Sessions are deduplicated by [ReadingSession.id]. When an ID already
  /// exists, it is replaced only if [overwriteOlder] is `true` and the incoming
  /// `updatedAt` is strictly newer than the stored session's `updatedAt`.
  ///
  /// Returns the number of added or updated sessions.
  Future<int> mergeImported({
    required List<ReadingSession> sessions,
    Map<String, BookReadingMeta>? metas,
    bool overwriteOlder = false,
  }) async {
    var sessionChanges = 0;
    for (final incoming in sessions) {
      if (incoming.id.trim().isEmpty) continue;
      final existing = _sessionsById[incoming.id];
      if (existing == null) {
        _sessionsById[incoming.id] = incoming;
        sessionChanges++;
      } else if (overwriteOlder &&
          incoming.updatedAt.isAfter(existing.updatedAt)) {
        _sessionsById[incoming.id] = incoming;
        sessionChanges++;
      }
    }

    var metaChanges = 0;
    if (metas != null) {
      for (final entry in metas.entries) {
        final incoming = entry.value;
        final existing = _bookMetas[incoming.bookId];
        if (existing == null) {
          _bookMetas[incoming.bookId] = incoming;
          metaChanges++;
        } else if (overwriteOlder &&
            incoming.updatedAt != null &&
            (existing.updatedAt == null ||
                incoming.updatedAt!.isAfter(existing.updatedAt!))) {
          _bookMetas[incoming.bookId] = incoming;
          metaChanges++;
        }
      }
    }

    if (sessionChanges > 0) {
      _invalidateCaches();
      await _persistSessions();
    }
    if (metaChanges > 0) {
      await _persistBookMetas();
    }
    if (sessionChanges > 0 || metaChanges > 0) {
      notifyListeners();
    }
    return sessionChanges;
  }

  /// Replaces all stored sessions and book metadata atomically.
  Future<void> replaceAll({
    required List<ReadingSession> sessions,
    required Map<String, BookReadingMeta> metas,
  }) async {
    _sessionsById
      ..clear()
      ..addEntries(
        sessions
            .where((s) => s.id.trim().isNotEmpty)
            .map((s) => MapEntry<String, ReadingSession>(s.id, s)),
      );
    _bookMetas
      ..clear()
      ..addAll(metas);
    _invalidateCaches();
    await _persistSessions();
    await _persistBookMetas();
    notifyListeners();
  }

  /// Aggregated reading seconds keyed by civil date `YYYY-MM-DD`.
  ///
  /// Uses [ReadingSession.splitDurationByCivilDay] so midnight crossings,
  /// leap years, and year boundaries are attributed accurately.
  Map<String, int> dailySeconds({int? year}) {
    final all = _allDailySeconds();
    if (year == null) return all;
    final prefix = '${year.toString().padLeft(4, '0')}-';
    final filtered = <String, int>{};
    for (final entry in all.entries) {
      if (entry.key.startsWith(prefix)) {
        filtered[entry.key] = entry.value;
      }
    }
    return Map<String, int>.unmodifiable(filtered);
  }

  /// Returns all sessions contributing to [civilDate] (`YYYY-MM-DD`),
  /// sorted by [ReadingSession.startedAt] descending.
  List<ReadingSession> sessionsForDay(String civilDate) {
    final matches = <ReadingSession>[];
    for (final session in sessions) {
      final split = session.splitDurationByCivilDay();
      if (split.containsKey(civilDate) ||
          (session.durationSeconds == 0 &&
              formatCivilDate(session.startedAt) == civilDate)) {
        matches.add(session);
      }
    }
    return List<ReadingSession>.unmodifiable(matches);
  }

  /// Total reading seconds recorded on the civil date of [now].
  int todaySeconds({DateTime? now}) {
    final ref = _civilReference(now);
    return _allDailySeconds()[formatCivilDate(ref)] ?? 0;
  }

  /// Total reading seconds in the Monday-based current week containing [now].
  int weekSeconds({DateTime? now}) {
    final ref = _civilReference(now);
    final all = _allDailySeconds();
    final monday = DateTime(ref.year, ref.month, ref.day - (ref.weekday - 1));
    var total = 0;
    for (var offset = 0; offset < 7; offset++) {
      final day = DateTime(monday.year, monday.month, monday.day + offset);
      total += all[formatCivilDate(day)] ?? 0;
    }
    return total;
  }

  /// Total reading seconds in the calendar month of [now].
  int monthSeconds({DateTime? now}) {
    final ref = _civilReference(now);
    final prefix =
        '${ref.year.toString().padLeft(4, '0')}-'
        '${ref.month.toString().padLeft(2, '0')}-';
    var total = 0;
    for (final entry in _allDailySeconds().entries) {
      if (entry.key.startsWith(prefix)) {
        total += entry.value;
      }
    }
    return total;
  }

  /// Total reading seconds in the calendar year of [now].
  int yearSeconds({DateTime? now}) {
    final ref = _civilReference(now);
    var total = 0;
    for (final seconds in dailySeconds(year: ref.year).values) {
      total += seconds;
    }
    return total;
  }

  /// Total reading seconds across all sessions.
  int get totalSeconds {
    var total = 0;
    for (final session in _sessionsById.values) {
      if (session.durationSeconds > 0) {
        total += session.durationSeconds;
      }
    }
    return total;
  }

  /// Total reading seconds recorded for [bookId].
  int totalSecondsForBook(String bookId) {
    var total = 0;
    for (final session in _sessionsById.values) {
      if (session.bookId == bookId && session.durationSeconds > 0) {
        total += session.durationSeconds;
      }
    }
    return total;
  }

  /// Distinct civil days with strictly positive reading duration.
  int get readingDaysCount => _allDailySeconds().length;

  /// Consecutive reading days ending on today or yesterday (relative to [now]).
  int currentStreak({DateTime? now}) {
    final ref = _civilReference(now);
    final all = _allDailySeconds();
    final today = DateTime(ref.year, ref.month, ref.day);
    final yesterday = DateTime(ref.year, ref.month, ref.day - 1);

    DateTime cursor;
    if ((all[formatCivilDate(today)] ?? 0) > 0) {
      cursor = today;
    } else if ((all[formatCivilDate(yesterday)] ?? 0) > 0) {
      cursor = yesterday;
    } else {
      return 0;
    }

    var streak = 0;
    while ((all[formatCivilDate(cursor)] ?? 0) > 0) {
      streak++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    return streak;
  }

  /// Longest historical run of consecutive civil days with reading activity.
  int longestStreak() {
    final all = _allDailySeconds();
    if (all.isEmpty) return 0;
    final utcDays = <DateTime>[];
    for (final key in all.keys) {
      final parsed = _parseCivilDateUtc(key);
      if (parsed != null) {
        utcDays.add(parsed);
      }
    }
    if (utcDays.isEmpty) return 0;
    utcDays.sort();

    var best = 1;
    var current = 1;
    for (var i = 1; i < utcDays.length; i++) {
      final diff = utcDays[i].difference(utcDays[i - 1]).inDays;
      if (diff == 1) {
        current++;
        if (current > best) best = current;
      } else if (diff > 1) {
        current = 1;
      }
    }
    return best;
  }

  /// Set of book IDs that have at least one positive-duration reading session.
  Set<String> get readBookIds => Set<String>.unmodifiable(<String>{
    for (final session in _sessionsById.values)
      if (session.durationSeconds > 0) session.bookId,
  });

  /// Years with reading activity plus the current year, sorted descending.
  List<int> availableYears({DateTime? now}) {
    final ref = _civilReference(now);
    final years = <int>{ref.year};
    for (final key in _allDailySeconds().keys) {
      if (key.length >= 4) {
        final year = int.tryParse(key.substring(0, 4));
        if (year != null) {
          years.add(year);
        }
      }
    }
    final sorted = years.toList()..sort((a, b) => b.compareTo(a));
    return List<int>.unmodifiable(sorted);
  }

  /// Returns unattributed legacy seconds without fabricating calendar dates.
  int legacyUnattributedSeconds(int legacyTotalSeconds) =>
      math.max(0, legacyTotalSeconds - totalSeconds);

  Map<String, int> _allDailySeconds() {
    final cached = _dailySecondsCache;
    if (cached != null) return cached;
    final totals = <String, int>{};
    for (final session in _sessionsById.values) {
      if (session.durationSeconds <= 0) continue;
      final split = session.splitDurationByCivilDay();
      for (final entry in split.entries) {
        if (entry.value <= 0) continue;
        totals[entry.key] = (totals[entry.key] ?? 0) + entry.value;
      }
    }
    return _dailySecondsCache = Map<String, int>.unmodifiable(totals);
  }

  void _invalidateCaches() {
    _sortedSessionsCache = null;
    _dailySecondsCache = null;
  }

  Future<void> _persistSessions() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final payload = sessions.map((s) => s.toJson()).toList(growable: false);
    await prefs.setString(sessionsPrefsKey, jsonEncode(payload));
  }

  Future<void> _persistBookMetas() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final payload = <String, Object?>{
      for (final entry in _bookMetas.entries) entry.key: entry.value.toJson(),
    };
    await prefs.setString(bookMetaPrefsKey, jsonEncode(payload));
  }

  static DateTime _civilReference(DateTime? now) {
    if (now == null) return DateTime.now();
    return now.isUtc ? now.toLocal() : now;
  }

  static DateTime? _parseCivilDateUtc(String key) {
    final parts = key.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime.utc(y, m, d);
  }
}

/// Monotonic reading-time tracker with periodic 30-second checkpoints and
/// configurable idle timeout.
///
/// A single active reading session maintains one stable session ID across
/// checkpoints and pause/resume cycles so saving updates the same record
/// without double-counting.
class ReadingTimerController {
  ReadingTimerController({
    required this.store,
    this.checkpointInterval = const Duration(seconds: 30),
    this.minSessionSeconds = 10,
    this.coalesceGap = const Duration(minutes: 5),
    this.onCheckpoint,
    DateTime Function()? now,
    Duration Function()? monotonicClock,
  }) : _now = now ?? DateTime.now,
       _customMonotonicClock = monotonicClock;

  final ReadingSessionStore store;
  final Duration checkpointInterval;
  final int minSessionSeconds;
  final Duration coalesceGap;
  final void Function(ReadingSession session)? onCheckpoint;
  final DateTime Function() _now;
  final Duration Function()? _customMonotonicClock;

  final Stopwatch _stopwatch = Stopwatch();
  Timer? _checkpointTimer;
  Timer? _idleTimer;

  String? _sessionId;
  String? _bookId;
  DateTime? _startedAt;
  DateTime? _createdAt;
  double? _progressBefore;
  double? _progressAfter;

  bool _running = false;
  bool _idlePaused = false;
  ReadingSession? _firstCheckpoint;
  int _checkpointElapsed = 0;
  bool _disposed = false;

  Duration _accumulatedActive = Duration.zero;
  Duration? _segmentStartMono;
  Duration? _lastActivityMono;

  /// Whether a session is currently open (running or paused).
  bool get hasActiveSession => _sessionId != null;

  /// Whether the monotonic timer is actively accumulating reading time.
  bool get isRunning => _running;

  /// Whether a session is open and paused (manually or due to idle timeout).
  bool get isPaused => hasActiveSession && !_running;

  /// Whether the session was automatically paused due to idle timeout.
  bool get isIdlePaused => _idlePaused;

  /// Book ID of the open reading session, if any.
  String? get activeBookId => _bookId;

  /// Total monotonic active duration accumulated in the current session.
  Duration get elapsed {
    if (!hasActiveSession) return Duration.zero;
    if (_running && _segmentStartMono != null) {
      final delta = _readMonotonic() - _segmentStartMono!;
      return _accumulatedActive + (delta.isNegative ? Duration.zero : delta);
    }
    return _accumulatedActive;
  }

  /// Starts tracking a reading session for [bookId].
  ///
  /// If another session is already open, it is settled before starting the new
  /// one.
  void start(String bookId, [double? progress]) {
    if (_disposed) return;
    if (hasActiveSession) {
      unawaited(finish(_progressAfter));
    }
    if (_customMonotonicClock == null && !_stopwatch.isRunning) {
      _stopwatch.start();
    }

    final startTime = _now();
    final monoNow = _readMonotonic();
    _sessionId = ReadingSessionStore.generateSessionId();
    _bookId = bookId;
    _startedAt = startTime;
    _createdAt = startTime;
    _progressBefore = progress?.clamp(0.0, 1.0);
    _progressAfter = _progressBefore;
    _accumulatedActive = Duration.zero;
    _segmentStartMono = monoNow;
    _lastActivityMono = monoNow;
    _running = true;
    _idlePaused = false;

    _scheduleCheckpointTimer();
    _resetIdleTimer();
  }

  /// Pauses active timing and checkpoints accumulated progress to [store].
  void pause() {
    if (_disposed || !hasActiveSession || !_running) return;
    _freezeCurrentSegment();
    _idlePaused = false;
    _cancelTimers();
    unawaited(_saveSnapshot());
  }

  /// Resumes a paused session without starting a duplicate record.
  void resume() {
    if (_disposed || !hasActiveSession || _running) return;
    if (_customMonotonicClock == null && !_stopwatch.isRunning) {
      _stopwatch.start();
    }
    final monoNow = _readMonotonic();
    _segmentStartMono = monoNow;
    _lastActivityMono = monoNow;
    _running = true;
    _idlePaused = false;
    _scheduleCheckpointTimer();
    _resetIdleTimer();
  }

  /// Records user interaction (page turn, scroll, tap) to reset the idle
  /// timeout clock. Automatically resumes if paused due to idle timeout.
  void recordUserActivity({double? progress}) {
    if (_disposed || !hasActiveSession) return;
    if (progress != null) {
      _progressAfter = progress.clamp(0.0, 1.0);
    }
    if (_idlePaused) {
      resume();
      return;
    }
    if (!_running) return;
    _lastActivityMono = _readMonotonic();
    _resetIdleTimer();
  }

  /// Finishes the current reading session, persists the final [ReadingSession]
  /// if long enough or already checkpointed, and resets timer state.
  Future<ReadingSession?> finish([double? progress]) async {
    if (!hasActiveSession) return null;
    if (progress != null) {
      _progressAfter = progress.clamp(0.0, 1.0);
    }
    if (_running) {
      _freezeCurrentSegment();
    }
    _cancelTimers();

    final session = _buildSessionSnapshot();
    final checkpointed = _firstCheckpoint != null;
    _clearSessionState();
    if (session == null ||
        (!checkpointed && session.durationSeconds < minSessionSeconds)) {
      return null;
    }
    final saved = checkpointed
        ? await store.addSession(session)
        : await store.recordAutoSession(session, coalesceGap: coalesceGap);
    onCheckpoint?.call(saved);
    return saved;
  }

  /// Releases timers and settles any open session once.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (hasActiveSession) {
      unawaited(finish(_progressAfter));
    } else {
      _cancelTimers();
    }
    _stopwatch.stop();
  }

  Duration _readMonotonic() {
    final custom = _customMonotonicClock;
    if (custom != null) return custom();
    return _stopwatch.elapsed;
  }

  void _freezeCurrentSegment({Duration? atMono}) {
    if (!_running) return;
    final endMono = atMono ?? _readMonotonic();
    final startMono = _segmentStartMono;
    if (startMono != null) {
      final delta = endMono - startMono;
      if (!delta.isNegative) {
        _accumulatedActive += delta;
      }
    }
    _segmentStartMono = null;
    _running = false;
  }

  void _scheduleCheckpointTimer() {
    _checkpointTimer?.cancel();
    if (checkpointInterval <= Duration.zero) return;
    _checkpointTimer = Timer.periodic(checkpointInterval, (_) {
      _onCheckpointTick();
    });
  }

  void _resetIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
    final timeoutMinutes = store.idleTimeoutMinutes;
    if (timeoutMinutes <= 0 || !_running) return;
    _idleTimer = Timer(Duration(minutes: timeoutMinutes), _onIdleTimeout);
  }

  void _onCheckpointTick() {
    if (_disposed || !hasActiveSession || !_running) return;
    final timeoutMinutes = store.idleTimeoutMinutes;
    if (timeoutMinutes > 0 && _lastActivityMono != null) {
      final idleElapsed = _readMonotonic() - _lastActivityMono!;
      if (idleElapsed >= Duration(minutes: timeoutMinutes)) {
        _onIdleTimeout();
        return;
      }
    }
    unawaited(_saveSnapshot());
  }

  void _onIdleTimeout() {
    if (_disposed || !hasActiveSession || !_running) return;
    final timeoutMinutes = store.idleTimeoutMinutes;
    if (timeoutMinutes <= 0) return;

    // Cap the final active segment at the idle cutoff so elapsed idle time is
    // not over-counted if a timer fired slightly late.
    Duration? cutoffMono;
    if (_lastActivityMono != null && _segmentStartMono != null) {
      final candidate = _lastActivityMono! + Duration(minutes: timeoutMinutes);
      final nowMono = _readMonotonic();
      cutoffMono = candidate < nowMono ? candidate : nowMono;
      if (cutoffMono < _segmentStartMono!) {
        cutoffMono = _segmentStartMono;
      }
    }
    _freezeCurrentSegment(atMono: cutoffMono);
    _idlePaused = true;
    _cancelTimers();
    unawaited(_saveSnapshot());
  }

  ReadingSession? _buildSessionSnapshot() {
    final id = _sessionId;
    final bookId = _bookId;
    final startedAt = _startedAt;
    final createdAt = _createdAt;
    if (id == null ||
        bookId == null ||
        startedAt == null ||
        createdAt == null) {
      return null;
    }
    final durationSeconds = elapsed.inSeconds;
    final now = _now();
    final safeEndedAt = now.isBefore(startedAt)
        ? startedAt.add(Duration(seconds: durationSeconds))
        : now;
    final first = _firstCheckpoint;
    if (first != null) {
      // A snapshot contains cumulative elapsed time, not a new reading period.
      return first.copyWith(
        endedAt: safeEndedAt.isAfter(first.endedAt)
            ? safeEndedAt
            : first.endedAt,
        durationSeconds:
            first.durationSeconds + durationSeconds - _checkpointElapsed,
        progressAfter: _progressAfter,
        updatedAt: now,
      );
    }
    return ReadingSession(
      id: id,
      bookId: bookId,
      startedAt: startedAt,
      endedAt: safeEndedAt,
      durationSeconds: durationSeconds,
      progressBefore: _progressBefore,
      progressAfter: _progressAfter,
      source: ReadingSessionSource.automatic,
      createdAt: createdAt,
      updatedAt: now,
      timezoneOffsetMinutes: startedAt.timeZoneOffset.inMinutes,
    );
  }

  Future<void> _saveSnapshot() async {
    final session = _buildSessionSnapshot();
    if (session == null || session.durationSeconds <= 0) return;
    // Bind the persisted ID before awaiting I/O: pause and finish can race.
    final saved = _firstCheckpoint == null
        ? store._coalesced(session, coalesceGap)
        : session;
    if (_firstCheckpoint == null) {
      _firstCheckpoint = saved;
      _checkpointElapsed = session.durationSeconds;
    }
    await store.addSession(saved);
    onCheckpoint?.call(saved);
  }

  void _cancelTimers() {
    _checkpointTimer?.cancel();
    _checkpointTimer = null;
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  void _clearSessionState() {
    _sessionId = null;
    _bookId = null;
    _startedAt = null;
    _createdAt = null;
    _progressBefore = null;
    _progressAfter = null;
    _accumulatedActive = Duration.zero;
    _segmentStartMono = null;
    _lastActivityMono = null;
    _running = false;
    _idlePaused = false;
    _firstCheckpoint = null;
    _checkpointElapsed = 0;
  }
}
