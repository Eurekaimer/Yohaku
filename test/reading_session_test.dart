import 'package:flutter_test/flutter_test.dart';
import 'package:yohaku/features/statistics/reading_session.dart';
import 'package:yohaku/features/statistics/reading_session_store.dart';
import 'package:yohaku/features/statistics/yohaku_heatmap.dart';

ReadingSession _makeSession({
  required String id,
  String bookId = 'book-1',
  required DateTime startedAt,
  required DateTime endedAt,
  required int durationSeconds,
  ReadingSessionSource source = ReadingSessionSource.automatic,
  DateTime? createdAt,
  DateTime? updatedAt,
  int? timezoneOffsetMinutes,
  double? progressBefore,
  double? progressAfter,
  String? note,
}) {
  return ReadingSession(
    id: id,
    bookId: bookId,
    startedAt: startedAt,
    endedAt: endedAt,
    durationSeconds: durationSeconds,
    progressBefore: progressBefore,
    progressAfter: progressAfter,
    source: source,
    createdAt: createdAt ?? startedAt,
    updatedAt: updatedAt ?? endedAt,
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    note: note,
  );
}

void main() {
  group('ISO-8601 offset formatting & parsing', () {
    test(
      'round-trips explicit positive (+08:00) and negative (-05:00) offsets',
      () {
        const plusRaw = '2026-12-15T20:30:45+08:00';
        final plusParsed = parseIso8601WithOffset(plusRaw);
        expect(plusParsed.offsetMinutes, 480);
        expect(plusParsed.dateTime, DateTime(2026, 12, 15, 20, 30, 45));
        expect(
          formatIso8601WithOffset(
            plusParsed.dateTime,
            offsetMinutes: plusParsed.offsetMinutes,
          ),
          plusRaw,
        );

        const minusRaw = '2026-07-04T06:05:09-05:00';
        final minusParsed = parseIso8601WithOffset(minusRaw);
        expect(minusParsed.offsetMinutes, -300);
        expect(minusParsed.dateTime, DateTime(2026, 7, 4, 6, 5, 9));
        expect(
          formatIso8601WithOffset(
            minusParsed.dateTime,
            offsetMinutes: minusParsed.offsetMinutes,
          ),
          minusRaw,
        );
      },
    );

    test('preserves civil date near midnight across non-UTC offsets', () {
      const earlyPlus = '2026-06-01T00:15:00+08:00';
      final earlyParsed = parseIso8601WithOffset(earlyPlus);
      expect(earlyParsed.offsetMinutes, 480);
      expect(formatCivilDate(earlyParsed.dateTime), '2026-06-01');
      expect(
        formatIso8601WithOffset(
          earlyParsed.dateTime,
          offsetMinutes: earlyParsed.offsetMinutes,
        ),
        earlyPlus,
      );

      const lateMinus = '2026-06-01T23:45:00-05:00';
      final lateParsed = parseIso8601WithOffset(lateMinus);
      expect(lateParsed.offsetMinutes, -300);
      expect(formatCivilDate(lateParsed.dateTime), '2026-06-01');
      expect(
        formatIso8601WithOffset(
          lateParsed.dateTime,
          offsetMinutes: lateParsed.offsetMinutes,
        ),
        lateMinus,
      );
    });

    test('ReadingSession JSON round-trip preserves explicit offset', () {
      final start = parseIso8601WithOffset('2026-05-20T22:10:00-05:00');
      final end = parseIso8601WithOffset('2026-05-20T22:40:00-05:00');
      final session = _makeSession(
        id: 'rs-tz-1',
        startedAt: start.dateTime,
        endedAt: end.dateTime,
        durationSeconds: 1800,
        timezoneOffsetMinutes: start.offsetMinutes,
        progressBefore: 0.1,
        progressAfter: 0.25,
        source: ReadingSessionSource.manual,
        note: 'quiet evening',
      );

      final json = session.toJson();
      expect(json['started_at'], '2026-05-20T22:10:00-05:00');
      expect(json['ended_at'], '2026-05-20T22:40:00-05:00');

      final restored = ReadingSession.tryFromJson(json);
      expect(restored, isNotNull);
      expect(restored!.timezoneOffsetMinutes, -300);
      expect(restored.startedAt, DateTime(2026, 5, 20, 22, 10, 0));
      expect(restored.endedAt, DateTime(2026, 5, 20, 22, 40, 0));
      expect(restored.durationSeconds, 1800);
      expect(restored.source, ReadingSessionSource.manual);
      expect(restored.note, 'quiet evening');
    });
  });

  group('ReadingSession.splitDurationByCivilDay', () {
    test('attributes same-day session to a single civil date', () {
      final session = _makeSession(
        id: 'same-day',
        startedAt: DateTime(2026, 3, 14, 14, 0, 0),
        endedAt: DateTime(2026, 3, 14, 14, 45, 0),
        durationSeconds: 2700,
      );

      expect(session.splitDurationByCivilDay(), <String, int>{
        '2026-03-14': 2700,
      });
    });

    test('returns empty map for zero-duration session', () {
      final session = _makeSession(
        id: 'zero',
        startedAt: DateTime(2026, 3, 14, 14, 0, 0),
        endedAt: DateTime(2026, 3, 14, 14, 0, 0),
        durationSeconds: 0,
      );

      expect(session.splitDurationByCivilDay(), isEmpty);
    });

    test('splits midnight-crossing session 50/50 across two days', () {
      final session = _makeSession(
        id: 'midnight',
        startedAt: DateTime(2026, 3, 14, 23, 30, 0),
        endedAt: DateTime(2026, 3, 15, 0, 30, 0),
        durationSeconds: 3600,
      );

      final split = session.splitDurationByCivilDay();
      expect(split, <String, int>{'2026-03-14': 1800, '2026-03-15': 1800});
    });

    test(
      'splits uneven midnight-crossing session proportionally with exact total',
      () {
        final session = _makeSession(
          id: 'midnight-uneven',
          startedAt: DateTime(2026, 3, 14, 23, 45, 0),
          endedAt: DateTime(2026, 3, 15, 0, 45, 0),
          durationSeconds: 2000,
        );

        final split = session.splitDurationByCivilDay();
        expect(split, <String, int>{'2026-03-14': 500, '2026-03-15': 1500});
        expect(split.values.fold<int>(0, (a, b) => a + b), 2000);
      },
    );

    test('splits cross-year session accurately across Dec 31 and Jan 1', () {
      final start = parseIso8601WithOffset('2025-12-31T23:40:00+08:00');
      final end = parseIso8601WithOffset('2026-01-01T00:20:00+08:00');
      final session = _makeSession(
        id: 'cross-year',
        startedAt: start.dateTime,
        endedAt: end.dateTime,
        durationSeconds: 2400,
        timezoneOffsetMinutes: start.offsetMinutes,
      );

      expect(session.splitDurationByCivilDay(), <String, int>{
        '2025-12-31': 1200,
        '2026-01-01': 1200,
      });
    });

    test('handles leap-year Feb 28 -> Feb 29 crossing and Feb 29 full day', () {
      final crossing = _makeSession(
        id: 'leap-cross',
        startedAt: DateTime(2024, 2, 28, 23, 30, 0),
        endedAt: DateTime(2024, 2, 29, 0, 30, 0),
        durationSeconds: 3600,
      );
      expect(crossing.splitDurationByCivilDay(), <String, int>{
        '2024-02-28': 1800,
        '2024-02-29': 1800,
      });

      final fullLeapDay = _makeSession(
        id: 'leap-full',
        startedAt: DateTime(2024, 2, 29, 0, 0, 0),
        endedAt: DateTime(2024, 2, 29, 23, 59, 59),
        durationSeconds: 5400,
      );
      expect(fullLeapDay.splitDurationByCivilDay(), <String, int>{
        '2024-02-29': 5400,
      });

      final leapToMarch = _makeSession(
        id: 'leap-march',
        startedAt: DateTime(2024, 2, 29, 23, 45, 0),
        endedAt: DateTime(2024, 3, 1, 0, 15, 0),
        durationSeconds: 1800,
      );
      expect(leapToMarch.splitDurationByCivilDay(), <String, int>{
        '2024-02-29': 900,
        '2024-03-01': 900,
      });
    });
  });

  group('ReadingSessionStore.inMemory', () {
    test(
      'add, update, and delete immediately update all aggregate statistics',
      () async {
        // 2026-06-10 is Wednesday; Monday of that week is 2026-06-08.
        final now = DateTime(2026, 6, 10, 18, 0, 0);
        expect(now.weekday, DateTime.wednesday);

        final store = ReadingSessionStore.inMemory();
        var notifications = 0;
        store.addListener(() => notifications++);

        // Historical 4-day streak in May 2026 (outside June, inside 2026).
        for (final day in [1, 2, 3, 4]) {
          await store.addSession(
            _makeSession(
              id: 'may-$day',
              bookId: 'book-a',
              startedAt: DateTime(2026, 5, day, 20, 0),
              endedAt: DateTime(2026, 5, day, 20, 10),
              durationSeconds: 600,
            ),
          );
        }

        // Previous year session (outside 2026, inside totalSeconds).
        await store.addSession(
          _makeSession(
            id: 'prev-year',
            bookId: 'book-old',
            startedAt: DateTime(2025, 12, 20, 21, 0),
            endedAt: DateTime(2025, 12, 20, 21, 20),
            durationSeconds: 1200,
          ),
        );

        // Earlier in June (same month, previous week).
        await store.addSession(
          _makeSession(
            id: 'june-prev-week',
            bookId: 'book-a',
            startedAt: DateTime(2026, 6, 5, 19, 0),
            endedAt: DateTime(2026, 6, 5, 19, 15),
            durationSeconds: 900,
          ),
        );

        // Current week & current 3-day streak: Mon Jun 8, Tue Jun 9, Wed Jun 10.
        await store.addSession(
          _makeSession(
            id: 'jun-8',
            bookId: 'book-b',
            startedAt: DateTime(2026, 6, 8, 9, 0),
            endedAt: DateTime(2026, 6, 8, 9, 20),
            durationSeconds: 1200,
          ),
        );
        await store.addSession(
          _makeSession(
            id: 'jun-9',
            bookId: 'book-b',
            startedAt: DateTime(2026, 6, 9, 9, 0),
            endedAt: DateTime(2026, 6, 9, 9, 30),
            durationSeconds: 1800,
          ),
        );
        final todaySession = _makeSession(
          id: 'jun-10',
          bookId: 'book-b',
          startedAt: DateTime(2026, 6, 10, 10, 0),
          endedAt: DateTime(2026, 6, 10, 10, 15),
          durationSeconds: 900,
        );
        await store.addSession(todaySession);

        expect(notifications, 9);
        expect(store.todaySeconds(now: now), 900);
        expect(store.weekSeconds(now: now), 1200 + 1800 + 900); // 3900
        expect(store.monthSeconds(now: now), 900 + 3900); // 4800
        expect(store.yearSeconds(now: now), 4 * 600 + 4800); // 7200
        expect(store.totalSeconds, 1200 + 7200); // 8400
        expect(store.readingDaysCount, 9);
        expect(store.currentStreak(now: now), 3);
        expect(store.longestStreak(), 4);
        expect(store.dailySeconds(year: 2026)['2026-06-10'], 900);
        expect(store.dailySeconds(year: 2025), <String, int>{
          '2025-12-20': 1200,
        });

        // Update today's session duration from 900s -> 2100s (+1200s).
        await store.updateSession(
          todaySession.copyWith(
            endedAt: DateTime(2026, 6, 10, 10, 35),
            durationSeconds: 2100,
          ),
        );

        expect(store.todaySeconds(now: now), 2100);
        expect(store.weekSeconds(now: now), 5100);
        expect(store.monthSeconds(now: now), 6000);
        expect(store.yearSeconds(now: now), 8400);
        expect(store.totalSeconds, 9600);
        expect(store.dailySeconds()['2026-06-10'], 2100);

        // Delete today's session -> currentStreak still counts up to yesterday (2 days).
        await store.deleteSession('jun-10');
        expect(store.todaySeconds(now: now), 0);
        expect(store.weekSeconds(now: now), 3000);
        expect(store.monthSeconds(now: now), 3900);
        expect(store.yearSeconds(now: now), 6300);
        expect(store.totalSeconds, 7500);
        expect(store.readingDaysCount, 8);
        expect(store.currentStreak(now: now), 2);
        expect(store.longestStreak(), 4);
        expect(store.dailySeconds().containsKey('2026-06-10'), isFalse);

        // Delete yesterday's session as well -> currentStreak breaks to 0.
        await store.deleteSession('jun-9');
        expect(store.currentStreak(now: now), 0);
        expect(store.readingDaysCount, 7);
      },
    );

    test(
      'mergeImported is 100% idempotent and never double-counts duration',
      () async {
        final store = ReadingSessionStore.inMemory();
        final batch = <ReadingSession>[
          _makeSession(
            id: 'imp-1',
            bookId: 'book-1',
            startedAt: DateTime(2026, 4, 1, 20, 0),
            endedAt: DateTime(2026, 4, 1, 20, 30),
            durationSeconds: 1800,
            source: ReadingSessionSource.imported,
          ),
          _makeSession(
            id: 'imp-2',
            bookId: 'book-2',
            startedAt: DateTime(2026, 4, 2, 21, 0),
            endedAt: DateTime(2026, 4, 2, 21, 45),
            durationSeconds: 2700,
            source: ReadingSessionSource.imported,
          ),
        ];

        final firstChanges = await store.mergeImported(sessions: batch);
        expect(firstChanges, 2);
        expect(store.sessions.length, 2);
        expect(store.totalSeconds, 4500);

        final secondChanges = await store.mergeImported(sessions: batch);
        expect(secondChanges, 0);
        expect(store.sessions.length, 2);
        expect(store.totalSeconds, 4500);
        expect(store.dailySeconds(), <String, int>{
          '2026-04-01': 1800,
          '2026-04-02': 2700,
        });

        // Even with overwriteOlder: true, identical timestamps must not mutate or double-count.
        final thirdChanges = await store.mergeImported(
          sessions: batch,
          overwriteOlder: true,
        );
        expect(thirdChanges, 0);
        expect(store.totalSeconds, 4500);
      },
    );

    test(
      'legacyUnattributedSeconds reports honest remainder without fabricating sessions or heatmap days',
      () async {
        final store = ReadingSessionStore.inMemory();
        expect(store.legacyUnattributedSeconds(7200), 7200);
        expect(store.sessions, isEmpty);
        expect(store.dailySeconds(), isEmpty);
        expect(store.readingDaysCount, 0);

        await store.addSession(
          _makeSession(
            id: 'real-1',
            startedAt: DateTime(2026, 5, 1, 10, 0),
            endedAt: DateTime(2026, 5, 1, 10, 30),
            durationSeconds: 1800,
          ),
        );

        expect(store.legacyUnattributedSeconds(7200), 5400);
        expect(store.sessions.length, 1);
        expect(store.dailySeconds(), <String, int>{'2026-05-01': 1800});
        // Clamps to 0 when tracked sessions exceed legacy total.
        expect(store.legacyUnattributedSeconds(1000), 0);
      },
    );

    test(
      'BookReadingMeta persists started/completed dates, reread count, and blog public flag',
      () async {
        final store = ReadingSessionStore.inMemory();

        // Default meta for unknown book is public with 0 rereads.
        final initial = store.metaFor('book-42');
        expect(initial.bookId, 'book-42');
        expect(initial.isPublicForBlog, isTrue);
        expect(initial.rereadCount, 0);
        expect(initial.startedDate, isNull);
        expect(initial.completedDate, isNull);

        final updatedAt = DateTime(2026, 6, 12, 14, 30, 0);
        final meta = BookReadingMeta(
          bookId: 'book-42',
          statusOverride: BookReadingStatus.completed,
          startedDate: '2026-05-01',
          completedDate: '2026-06-12',
          rereadCount: 2,
          isPublicForBlog: false,
          volume: 3,
          tags: const <String>['文学', '重读'],
          updatedAt: updatedAt,
        );
        await store.updateBookMeta(meta);

        final loaded = store.metaFor('book-42');
        expect(loaded.statusOverride, BookReadingStatus.completed);
        expect(loaded.startedDate, '2026-05-01');
        expect(loaded.completedDate, '2026-06-12');
        expect(loaded.rereadCount, 2);
        expect(loaded.isPublicForBlog, isFalse);
        expect(loaded.volume, 3);
        expect(loaded.tags, <String>['文学', '重读']);

        // JSON round-trip preserves all fields.
        final roundTripped = BookReadingMeta.tryFromJson(loaded.toJson());
        expect(roundTripped, isNotNull);
        expect(roundTripped!.startedDate, '2026-05-01');
        expect(roundTripped.completedDate, '2026-06-12');
        expect(roundTripped.rereadCount, 2);
        expect(roundTripped.isPublicForBlog, isFalse);
        expect(roundTripped.statusOverride, BookReadingStatus.completed);
      },
    );
  });

  group('ReadingTimerController', () {
    test(
      'discard below minimum unless checkpointed; keep exact threshold',
      () async {
        final store = ReadingSessionStore.inMemory();
        var mono = Duration.zero;
        final timer = ReadingTimerController(
          store: store,
          now: () => DateTime(2026, 1, 1).add(mono),
          monotonicClock: () => mono,
        );
        addTearDown(timer.dispose);
        timer.start('a');
        mono += const Duration(seconds: 9);
        expect(await timer.finish(), isNull);
        expect(store.sessions, isEmpty);
        timer.start('a');
        mono += const Duration(seconds: 10);
        expect((await timer.finish())!.durationSeconds, 10);
        timer.start('b');
        mono += const Duration(seconds: 4);
        timer.pause();
        expect((await timer.finish())!.durationSeconds, 4);
        expect(store.totalSeconds, 14);
      },
    );

    test(
      'automatic periods merge through five minutes, excluding gap time',
      () async {
        final store = ReadingSessionStore.inMemory();
        final start = DateTime(2026, 3, 4, 9);
        ReadingSession period(String id, int seconds) => _makeSession(
          id: id,
          startedAt: start.add(Duration(seconds: seconds)),
          endedAt: start.add(Duration(seconds: seconds + 60)),
          durationSeconds: 60,
        );
        await store.recordAutoSession(
          period('a', 0).copyWith(progressBefore: .1),
        );
        await store.recordAutoSession(period('b', 180));
        final merged = await store.recordAutoSession(
          period('c', 540).copyWith(progressAfter: .7),
        );
        expect(merged.id, 'a');
        expect(merged.durationSeconds, 180);
        expect(merged.endedAt, DateTime(2026, 3, 4, 9, 10));
        expect(merged.progressBefore, .1);
        expect(merged.progressAfter, .7);
        await store.recordAutoSession(period('d', 901));
        expect(store.sessions.map((s) => s.id), ['d', 'a']);
        await store.recordAutoSession(period('e', 962).copyWith(note: '保留'));
        await store.recordAutoSession(
          period('f', 1023).copyWith(source: ReadingSessionSource.manual),
        );
        await store.recordAutoSession(
          period('g', 1084).copyWith(bookId: 'other'),
        );
        expect(store.sessions, hasLength(5));
        await store.recordAutoSession(period('late', 53930));
        await store.recordAutoSession(period('next', 54000));
        expect(store.sessions, hasLength(7));
      },
    );

    test(
      'coalesced checkpoints and finish do not add elapsed seconds twice',
      () async {
        final store = ReadingSessionStore.inMemory();
        var mono = Duration.zero;
        final timer = ReadingTimerController(
          store: store,
          minSessionSeconds: 2,
          coalesceGap: const Duration(seconds: 20),
          now: () => DateTime(2026, 3, 4, 9).add(mono),
          monotonicClock: () => mono,
        );
        addTearDown(timer.dispose);
        timer.start('a');
        mono += const Duration(seconds: 3);
        final initial = await timer.finish();
        mono += const Duration(seconds: 15);
        timer.start('a');
        mono += const Duration(seconds: 4);
        timer.pause();
        timer.resume();
        mono += const Duration(seconds: 7);
        timer.pause();
        final saved = await timer.finish(.6);
        expect(saved!.id, initial!.id);
        expect(store.sessions.single.durationSeconds, 14);
        expect(store.sessions.single.progressAfter, .6);
        mono += const Duration(seconds: 21);
        timer.start('a');
        mono += const Duration(seconds: 4);
        await timer.finish();
        expect(store.sessions, hasLength(2));
      },
    );

    test(
      'start -> pause -> resume -> finish saves ONE session with exact monotonic elapsed seconds',
      () async {
        final store = ReadingSessionStore.inMemory(idleTimeoutMinutes: 0);
        var mono = Duration.zero;
        var wall = DateTime(2026, 6, 10, 20, 0, 0);

        final checkpoints = <ReadingSession>[];
        final controller = ReadingTimerController(
          store: store,
          checkpointInterval: Duration.zero,
          onCheckpoint: checkpoints.add,
          now: () => wall,
          monotonicClock: () => mono,
        );
        addTearDown(controller.dispose);

        controller.start('book-timer', 0.10);
        expect(controller.hasActiveSession, isTrue);
        expect(controller.isRunning, isTrue);
        expect(controller.activeBookId, 'book-timer');

        // Active segment 1: 120 seconds.
        mono += const Duration(seconds: 120);
        wall = wall.add(const Duration(seconds: 120));
        expect(controller.elapsed, const Duration(seconds: 120));

        // Pause checkpoints the session without starting a duplicate.
        controller.pause();
        await Future<void>.delayed(Duration.zero);
        expect(controller.isRunning, isFalse);
        expect(controller.isPaused, isTrue);
        expect(store.sessions.length, 1);
        expect(store.totalSeconds, 120);

        // Time passing while paused must NOT count toward reading duration.
        mono += const Duration(minutes: 10);
        wall = wall.add(const Duration(minutes: 10));
        expect(controller.elapsed, const Duration(seconds: 120));

        // Resume and read active segment 2: 185 seconds.
        controller.resume();
        expect(controller.isRunning, isTrue);
        mono += const Duration(seconds: 185);
        wall = wall.add(const Duration(seconds: 185));
        expect(controller.elapsed, const Duration(seconds: 305));

        final finished = await controller.finish(0.45);
        expect(finished, isNotNull);
        expect(controller.hasActiveSession, isFalse);
        expect(controller.isRunning, isFalse);

        // Exactly ONE session stored, with exact active seconds (120 + 185 = 305).
        expect(store.sessions.length, 1);
        expect(store.totalSeconds, 305);
        expect(finished!.durationSeconds, 305);
        expect(finished.bookId, 'book-timer');
        expect(finished.progressBefore, closeTo(0.10, 1e-6));
        expect(finished.progressAfter, closeTo(0.45, 1e-6));
        expect(checkpoints.length, 2);
        expect(checkpoints.first.id, checkpoints.last.id);
      },
    );

    test(
      'idle timeout pauses recording and recordUserActivity() resumes cleanly',
      () async {
        final store = ReadingSessionStore.inMemory(idleTimeoutMinutes: 5);
        var mono = Duration.zero;
        var wall = DateTime(2026, 6, 10, 21, 0, 0);

        final controller = ReadingTimerController(
          store: store,
          checkpointInterval: const Duration(milliseconds: 10),
          now: () => wall,
          monotonicClock: () => mono,
        );
        addTearDown(controller.dispose);

        controller.start('book-idle', 0.20);

        // User reads actively for 1 minute and interacts.
        mono += const Duration(minutes: 1);
        wall = wall.add(const Duration(minutes: 1));
        controller.recordUserActivity(progress: 0.25);
        expect(controller.isRunning, isTrue);
        expect(controller.isIdlePaused, isFalse);

        // User goes idle for 7 minutes (exceeding the 5-minute timeout).
        mono += const Duration(minutes: 7);
        wall = wall.add(const Duration(minutes: 7));

        // Wait for periodic checkpoint tick to detect idle elapsed >= 5 minutes.
        await Future<void>.delayed(const Duration(milliseconds: 35));

        expect(controller.isRunning, isFalse);
        expect(controller.isPaused, isTrue);
        expect(controller.isIdlePaused, isTrue);
        // Capped at lastActivity + idleTimeout (1m + 5m = 360s), NOT 8m (480s).
        expect(controller.elapsed, const Duration(seconds: 360));
        expect(store.sessions.length, 1);
        expect(store.totalSeconds, 360);

        // Further idle time does not accumulate.
        mono += const Duration(minutes: 10);
        wall = wall.add(const Duration(minutes: 10));
        expect(controller.elapsed, const Duration(seconds: 360));

        // User interaction automatically resumes the same session cleanly.
        controller.recordUserActivity(progress: 0.30);
        expect(controller.isIdlePaused, isFalse);
        expect(controller.isRunning, isTrue);

        mono += const Duration(seconds: 90);
        wall = wall.add(const Duration(seconds: 90));

        final finished = await controller.finish(0.40);
        expect(finished, isNotNull);
        expect(store.sessions.length, 1);
        expect(finished!.durationSeconds, 450); // 360 + 90
        expect(store.totalSeconds, 450);
        expect(finished.progressAfter, closeTo(0.40, 1e-6));
      },
    );
  });

  group('YohakuAnnualHeatmap', () {
    test('levelForSeconds matches exact intensity boundary thresholds', () {
      expect(YohakuAnnualHeatmap.levelForSeconds(-5), 0);
      expect(YohakuAnnualHeatmap.levelForSeconds(0), 0);
      expect(YohakuAnnualHeatmap.levelForSeconds(1), 1);
      expect(YohakuAnnualHeatmap.levelForSeconds(900), 1);
      expect(YohakuAnnualHeatmap.levelForSeconds(901), 2);
      expect(YohakuAnnualHeatmap.levelForSeconds(1800), 2);
      expect(YohakuAnnualHeatmap.levelForSeconds(1801), 3);
      expect(YohakuAnnualHeatmap.levelForSeconds(3600), 3);
      expect(YohakuAnnualHeatmap.levelForSeconds(3601), 4);
      expect(YohakuAnnualHeatmap.levelForSeconds(7200), 4);
      expect(YohakuAnnualHeatmap.levelForSeconds(7201), 5);
    });

    test(
      'calendarDaysForYear handles leap year 2024 (366 days) and regular year 2026 (365 days)',
      () {
        final days2024 = YohakuAnnualHeatmap.calendarDaysForYear(2024);
        expect(days2024.length, 366);
        expect(days2024.first, DateTime(2024, 1, 1));
        expect(days2024.last, DateTime(2024, 12, 31));
        expect(days2024.contains(DateTime(2024, 2, 29)), isTrue);

        final days2026 = YohakuAnnualHeatmap.calendarDaysForYear(2026);
        expect(days2026.length, 365);
        expect(days2026.first, DateTime(2026, 1, 1));
        expect(days2026.last, DateTime(2026, 12, 31));
        expect(days2026.any((d) => d.month == 2 && d.day == 29), isFalse);
      },
    );
  });
}
