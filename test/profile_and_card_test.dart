import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yohaku/engine/catalog.dart';
import 'package:yohaku/app/theme/app_theme.dart';
import 'package:yohaku/app/library/book_detail_page.dart';
import 'package:yohaku/app/statistics/statistics_page.dart';
import 'package:yohaku/app/profile/user_profile_store.dart';
import 'package:yohaku/app/statistics/reading_session.dart';
import 'package:yohaku/app/statistics/reading_session_store.dart';
import 'package:yohaku/app/statistics/reading_summary_card.dart';

void main() {
  group('UserProfileStore', () {
    test(
      'persists displayName, bio, and managed local avatar file copy',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final tempDir = await Directory.systemTemp.createTemp(
          'yohaku_profile_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final store = await UserProfileStore.load(prefs, tempDir);
        expect(store.profile.effectiveName, 'Yohaku Reader');
        expect(store.profile.avatarPath, isNull);

        await store.updateProfile(
          displayName: 'Eurekaimer',
          bio: 'Quiet reader',
        );
        expect(store.profile.effectiveName, 'Eurekaimer');
        expect(store.profile.bio, 'Quiet reader');

        // Simulate selecting a local avatar file and verify managed copy + cleanup.
        final src1 = File('${tempDir.path}/src1.png');
        await src1.writeAsBytes(<int>[
          137,
          80,
          78,
          71,
          13,
          10,
          26,
          10,
          1,
          2,
          3,
        ]);
        await store.setAvatarFromFile(src1.path);
        final firstManagedPath = store.profile.avatarPath;
        expect(firstManagedPath, isNotNull);
        expect(firstManagedPath, isNot(src1.path));
        expect(await File(firstManagedPath!).exists(), isTrue);

        // Reload from SharedPreferences to verify persistence.
        final reloaded = await UserProfileStore.load(prefs, tempDir);
        expect(reloaded.profile.displayName, 'Eurekaimer');
        expect(reloaded.profile.bio, 'Quiet reader');
        expect(reloaded.profile.avatarPath, firstManagedPath);

        // Clear avatar removes managed file cleanly.
        await reloaded.clearAvatar();
        expect(reloaded.profile.avatarPath, isNull);
        expect(await File(firstManagedPath).exists(), isFalse);
      },
    );
  });

  group('YohakuReadingCardExportSheet', () {
    testWidgets(
      'deleting from a previous month updates the whole year and daily history',
      (tester) async {
        final now = DateTime(2026, 3, 20);
        final store = ReadingSessionStore.inMemory(
          bookMetas: const {
            '77': BookReadingMeta(bookId: '77', completedDate: '2026-03-10'),
            'custom:手记': BookReadingMeta(
              bookId: 'custom:手记',
              completedDate: '2026-03-11',
            ),
          },
          sessions: [
            for (final (id, book, start) in [
              ('first', '77', DateTime(2026, 2, 28, 23, 55)),
              ('second', '77', DateTime(2026, 3, 10)),
              ('other', 'custom:手记', DateTime(2026, 3, 11)),
            ])
              ReadingSession(
                id: id,
                bookId: book,
                startedAt: start,
                endedAt: start.add(const Duration(minutes: 10)),
                durationSeconds: 600,
                source: ReadingSessionSource.manual,
                createdAt: start,
                updatedAt: start,
              ),
          ],
        );
        addTearDown(store.dispose);
        await tester.binding.setSurfaceSize(const Size(390, 820));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildYohakuTheme(Brightness.light),
            home: Scaffold(
              body: YohakuStatisticsPage(
                sessionStore: store,
                books: const [],
                bookProgressOf: (_) => 0,
                now: now,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> tap(String label) async {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }

        await tap('导出卡片');
        final card = find.byType(YohakuReadingCardExportSheet);
        final covers = find.descendant(
          of: card,
          matching: find.byType(YohakuBookCover),
        );
        Future<void> pressCover() async {
          await tester.ensureVisible(covers.first);
          await tester.pumpAndSettle();
          await tester.longPress(covers.first);
          await tester.pumpAndSettle();
          expect(find.text('阅读'), findsNothing);
          expect(find.text('编辑书籍信息'), findsNothing);
          await tap('删除阅读记录');
        }

        await pressCover();
        await tap('取消');
        expect(store.totalSeconds, 1800);
        await tester.ensureVisible(find.text('年度卡片'));
        await tester.pumpAndSettle();
        await tap('年度卡片');
        expect(covers, findsNWidgets(3));
        expect(find.text('2 月'), findsOneWidget);
        await pressCover();
        await tap('删除');
        expect(find.text('2 月'), findsNothing);
        expect(covers, findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text('书籍 #77')),
          findsNothing,
        );
        expect(store.bookMetas.containsKey('77'), isFalse);
        expect(store.dailySeconds(), {'2026-03-11': 600});
        expect(store.sessions.single.id, 'other');
        Navigator.pop(tester.element(card));
        await tester.pumpAndSettle();
        expect(find.text('1 本'), findsOneWidget);
        expect(find.text('03.10'), findsNothing);
        expect(find.text('03.11'), findsOneWidget);
        await tester.longPress(find.byType(YohakuBookCover));
        await tester.pumpAndSettle();
        await tap('删除阅读记录');
        await tap('删除');
        expect(store.totalSeconds, 0);
        expect(store.bookMetas, isEmpty);
        expect(find.text('0 本'), findsOneWidget);
        await store.updateBookMeta(
          const BookReadingMeta(
            bookId: 'custom:补录',
            completedDate: '2026-03-18',
          ),
        );
        await tester.pumpAndSettle();
        await tester.longPress(find.byType(YohakuBookCover));
        await tester.pumpAndSettle();
        await tap('删除阅读记录');
        await tap('删除');
        expect(store.bookMetas, isEmpty);
        expect(find.byType(YohakuBookCover), findsNothing);
      },
    );

    testWidgets(
      'manual dates, cross-month progress and configurable rankings',
      (tester) async {
        final now = DateTime(2026, 3, 20);
        final store = ReadingSessionStore.inMemory(
          bookMetas: const {
            'custom:手动读完': BookReadingMeta(
              bookId: 'custom:手动读完',
              completedDate: '2026-03-07',
            ),
            'custom:往年读完': BookReadingMeta(
              bookId: 'custom:往年读完',
              completedDate: '2025-03-09',
            ),
          },
          sessions: [
            for (final (name, start, minutes, progress) in [
              ('跨月读完', DateTime(2026, 2, 28, 23, 55), 15, 1.0),
              ('漫长纪行', DateTime(2026, 3, 5), 40, 0.3),
              ('短篇故事', DateTime(2026, 3, 6), 5, 0.1),
              ('山间夜话', DateTime(2026, 3, 7), 2, 0.2),
            ])
              ReadingSession(
                id: name,
                bookId: 'custom:$name',
                startedAt: start,
                endedAt: start.add(Duration(minutes: minutes)),
                durationSeconds: minutes * 60,
                progressAfter: progress,
                source: ReadingSessionSource.manual,
                createdAt: start,
                updatedAt: start,
              ),
          ],
        );
        addTearDown(store.dispose);
        final profile = UserProfileStore.inMemory();
        addTearDown(profile.dispose);
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildYohakuTheme(Brightness.light),
            home: Scaffold(
              body: YohakuStatisticsPage(
                sessionStore: store,
                profileStore: profile,
                books: const [],
                bookProgressOf: (_) => 0,
                now: now,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final covers = find.byType(YohakuBookCover);
        expect(covers, findsNWidgets(2));
        expect(find.text('03.01'), findsOneWidget);
        expect(find.text('03.07'), findsOneWidget);
        expect(
          tester.getBottomLeft(covers.first).dy,
          lessThan(tester.getTopLeft(find.text('年度热力图')).dy),
        );
        expect(tester.getSize(covers.first), tester.getSize(covers.last));

        Future<void> tap(Finder target) async {
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await tap(find.text('导出卡片'));
        final card = find.byType(YohakuReadingCardExportSheet);
        Finder inside(Finder finder) =>
            find.descendant(of: card, matching: finder);
        expect(inside(covers), findsNWidgets(5));
        expect(inside(find.text('往年读完')), findsNothing);
        expect(inside(find.text('TOP 3')), findsOneWidget);
        expect(inside(find.text('10m')), findsOneWidget);
        expect(
          tester.getSize(inside(covers).first),
          tester.getSize(inside(covers).last),
        );
        expect(
          tester.getTopLeft(inside(covers).last).dy,
          greaterThan(tester.getTopLeft(inside(covers).first).dy),
        );
        await tap(find.text('在读封面'));
        expect(inside(covers), findsNWidgets(2));
        await tap(find.text('读完封面'));
        expect(inside(covers), findsNothing);
        await tap(find.byTooltip('增加书目'));
        expect(inside(find.text('山间夜话')), findsOneWidget);
        for (var i = 0; i < 3; i++) {
          await tap(find.byTooltip('减少书目'));
        }
        expect(inside(find.text('TOP 1')), findsOneWidget);
        expect(inside(find.text('漫长纪行')), findsOneWidget);
        expect(inside(find.text('跨月读完')), findsNothing);
        await tap(find.text('年度卡片'));
        await tap(find.text('读完封面'));
        expect(inside(find.text('3 月')), findsOneWidget);
        expect(inside(find.text('2 月')), findsNothing);
        await tap(find.text('在读封面'));
        expect(inside(find.text('2 月')), findsOneWidget);
        expect(inside(find.text('跨月读完')), findsNWidgets(2));
        await tap(find.text('按月分组'));
        expect(inside(find.text('跨月读完')), findsOneWidget);
        expect(inside(find.text('2 月')), findsNothing);
        await tap(find.byTooltip('减少书目'));
        expect(inside(find.text('TOP 1')), findsNothing);
        expect(inside(find.text('Yohaku')), findsOneWidget);
        expect(inside(find.text('余白阅读')), findsNothing);
      },
    );

    testWidgets('renders monthly and yearly cards with custom user profile', (
      tester,
    ) async {
      final sessionStore = ReadingSessionStore.inMemory();
      await sessionStore.addSession(
        ReadingSession(
          id: 'sess-card-1',
          bookId: '101',
          startedAt: DateTime(2026, 12, 15, 20, 0),
          endedAt: DateTime(2026, 12, 15, 21, 30),
          durationSeconds: 5400,
          source: ReadingSessionSource.manual,
          createdAt: DateTime(2026, 12, 15, 21, 30),
          updatedAt: DateTime(2026, 12, 15, 21, 30),
        ),
      );
      final profileStore = UserProfileStore.inMemory(
        const UserProfile(displayName: 'Eurekaimer', bio: '慢慢读书'),
      );
      const books = <Novel>[
        Novel(
          id: 101,
          title: '一周一次买下同班同学的那些事',
          author: '羽田宇佐',
          genre: '轻小说',
          summary: '',
          colors: <Color>[Color(0xFF526B89)],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildYohakuTheme(Brightness.light),
          home: Scaffold(
            body: YohakuReadingCardExportSheet(
              sessionStore: sessionStore,
              profileStore: profileStore,
              books: books,
              initialYear: 2026,
              initialMonth: 12,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Custom profile info and book title appear on the monthly card.
      expect(find.text('Eurekaimer'), findsOneWidget);
      expect(find.text('慢慢读书'), findsOneWidget);
      expect(find.text('一周一次买下同班同学的那些事'), findsNWidgets(2));
      expect(find.text('在读'), findsOneWidget);
      expect(find.text('余白阅读'), findsNothing);
      expect(find.text('Yohaku'), findsOneWidget);
      expect(find.text('分享卡片'), findsOneWidget);
      expect(find.text('保存到相册'), findsOneWidget);

      // Switch to yearly card mode.
      await tester.tap(find.text('年度卡片'));
      await tester.pumpAndSettle();
      expect(find.text('2026'), findsAtLeastNWidgets(1));
      expect(find.text('Eurekaimer'), findsOneWidget);

      sessionStore.dispose();
      profileStore.dispose();
    });
  });
}
