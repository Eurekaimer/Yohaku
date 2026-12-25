import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yohaku/catalog.dart';
import 'package:yohaku/core/storage/local_novel_repository.dart';
import 'package:yohaku/core/theme/app_theme.dart';
import 'package:yohaku/features/library/library_page.dart';
import 'package:yohaku/features/settings/settings_page.dart';
import 'package:yohaku/features/shell/yohaku_shell.dart';
import 'package:yohaku/features/statistics/reading_session.dart';
import 'package:yohaku/features/statistics/reading_session_store.dart';
import 'package:yohaku/features/statistics/statistics_page.dart';
import 'package:yohaku/features/statistics/yohaku_heatmap.dart';
import 'package:yohaku/library_state.dart';
import 'package:yohaku/local_books.dart';

Widget _wrapApp(Widget home, {Brightness brightness = Brightness.light}) {
  return MaterialApp(
    theme: buildYohakuTheme(Brightness.light),
    darkTheme: buildYohakuTheme(Brightness.dark),
    themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    home: home,
  );
}

Finder _verticalScrollableFinder() {
  return find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  );
}

Future<Novel> _importSampleTxtBook(
  LocalBookStore store, {
  required String fileName,
  required String title,
  required String author,
  required String bodySeed,
}) async {
  final content =
      '第一章 序幕\n$bodySeed 第一章正文内容。\n\n'
      '第二章 余韵\n$bodySeed 第二章正文内容。\n';
  final imported = await store.import(
    LocalBookInput(fileName, Uint8List.fromList(utf8.encode(content))),
  );
  return store.updateMetadata(
    imported.id,
    title: title,
    author: author,
    summary: '离线测试样本书籍。',
  );
}

class _CounterProbe extends StatefulWidget {
  const _CounterProbe({required this.label});

  final String label;

  @override
  State<_CounterProbe> createState() => _CounterProbeState();
}

class _CounterProbeState extends State<_CounterProbe> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text('${widget.label}: $_count'),
            TextButton(
              onPressed: () => setState(() => _count++),
              child: const Text('Increment'),
            ),
          ],
        ),
      ),
    );
  }
}

void main() {
  late Directory tempDir;
  late LocalBookStore store;
  late LocalNovelRepository repository;
  late LibraryState libraryState;
  late ReadingSessionStore sessionStore;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = Directory.systemTemp.createTempSync('yohaku_widget_test_');
    store = LocalBookStore(tempDir);
    await store.load();
    repository = LocalNovelRepository(store);
    libraryState = await LibraryState.load();
    sessionStore = await ReadingSessionStore.load();
  });

  tearDown(() async {
    store.dispose();
    libraryState.dispose();
    sessionStore.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('YohakuShell', () {
    testWidgets(
      'renders all 3 tabs, switches cleanly, and preserves state via IndexedStack',
      (tester) async {
        final switchedIndices = <int>[];

        await tester.pumpWidget(
          _wrapApp(
            YohakuShell(
              libraryPage: const _CounterProbe(label: 'LibraryCounter'),
              statisticsPage: const Center(child: Text('Statistics Body')),
              settingsPage: const Center(child: Text('Settings Body')),
              onTabChanged: switchedIndices.add,
            ),
          ),
        );

        // Renders all 3 tab labels.
        expect(find.text('Library'), findsOneWidget);
        expect(find.text('Statistics'), findsOneWidget);
        expect(find.text('Settings'), findsOneWidget);

        // Initial tab is Library (index 0) inside an IndexedStack.
        expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 0);
        expect(find.text('LibraryCounter: 0'), findsOneWidget);

        // Mutate state in the Library tab.
        await tester.tap(find.text('Increment'));
        await tester.pump();
        expect(find.text('LibraryCounter: 1'), findsOneWidget);

        // Switch to Statistics tab.
        await tester.tap(find.text('Statistics'));
        await tester.pump();
        expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 1);
        expect(find.text('Statistics Body'), findsOneWidget);

        // Switch to Settings tab.
        await tester.tap(find.text('Settings'));
        await tester.pump();
        expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 2);
        expect(find.text('Settings Body'), findsOneWidget);

        // Switch back to Library tab and confirm counter state was preserved.
        await tester.tap(find.text('Library'));
        await tester.pump();
        expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 0);
        expect(find.text('LibraryCounter: 1'), findsOneWidget);
        expect(switchedIndices, <int>[1, 2, 0]);
      },
    );
  });

  group('YohakuLibraryPage', () {
    testWidgets('empty library shows quiet empty state and import button', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          YohakuLibraryPage(
            repository: repository,
            libraryState: libraryState,
            sessionStore: sessionStore,
            onOpenReader: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Library'), findsOneWidget);
      expect(find.text('书库里还没有书'), findsOneWidget);
      expect(find.text('导入本地书籍'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '导入本地书籍'), findsOneWidget);
    });

    testWidgets(
      'displays books with author and progress, filters by status, and opens reader on tap',
      (tester) async {
        late Novel unreadBook;
        late Novel readingBook;
        late Novel completedBook;

        await tester.runAsync(() async {
          unreadBook = await _importSampleTxtBook(
            store,
            fileName: 'snow_country.txt',
            title: '雪国物语',
            author: '川端康成',
            bodySeed: '穿过县界长长的隧道，便是雪国。',
          );
          readingBook = await _importSampleTxtBook(
            store,
            fileName: 'kokoro.txt',
            title: '夏目之心',
            author: '夏目漱石',
            bodySeed: '我总是称他为先生。',
          );
          completedBook = await _importSampleTxtBook(
            store,
            fileName: 'no_longer_human.txt',
            title: '人间失格',
            author: '太宰治',
            bodySeed: '胆小鬼连幸福都会害怕。',
          );

          // readingBook: 2 chapters, at start of chapter 1 => 50.0% progress.
          await libraryState.savePosition(
            novel: readingBook,
            chapter: 1,
            offset: 0,
            maximum: 100,
            width: 360,
          );
          // completedBook: 2 chapters, end of final chapter => 100.0% completed.
          await libraryState.savePosition(
            novel: completedBook,
            chapter: 1,
            offset: 100,
            maximum: 100,
            width: 360,
          );
        });

        Novel? openedNovel;

        await tester.pumpWidget(
          _wrapApp(
            YohakuLibraryPage(
              repository: repository,
              libraryState: libraryState,
              sessionStore: sessionStore,
              onOpenReader: (novel) => openedNovel = novel,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // All 3 books visible under "全部" with authors and progress %.
        expect(find.text('雪国物语'), findsOneWidget);
        expect(find.text('川端康成'), findsOneWidget);
        expect(find.text('0.0%'), findsOneWidget);

        expect(find.text('夏目之心'), findsOneWidget);
        expect(find.text('夏目漱石'), findsOneWidget);
        expect(find.text('50.0%'), findsOneWidget);

        expect(find.text('人间失格'), findsOneWidget);
        expect(find.text('太宰治'), findsOneWidget);
        expect(find.text('100.0%'), findsOneWidget);

        // Filter: 未读
        await tester.tap(find.text('未读'));
        await tester.pumpAndSettle();
        expect(find.text('雪国物语'), findsOneWidget);
        expect(find.text('夏目之心'), findsNothing);
        expect(find.text('人间失格'), findsNothing);

        // Filter: 阅读中
        await tester.tap(find.text('阅读中'));
        await tester.pumpAndSettle();
        expect(find.text('夏目之心'), findsOneWidget);
        expect(find.text('雪国物语'), findsNothing);
        expect(find.text('人间失格'), findsNothing);

        // Filter: 已读完
        await tester.tap(find.text('已读完'));
        await tester.pumpAndSettle();
        expect(find.text('人间失格'), findsOneWidget);
        expect(find.text('雪国物语'), findsNothing);
        expect(find.text('夏目之心'), findsNothing);

        // Filter back to 全部 and tap a book to open reader.
        await tester.tap(find.text('全部'));
        await tester.pumpAndSettle();
        expect(find.text('雪国物语'), findsOneWidget);
        expect(find.text('夏目之心'), findsOneWidget);
        expect(find.text('人间失格'), findsOneWidget);

        await tester.tap(find.text('夏目之心'));
        await tester.pump();
        expect(openedNovel?.id, readingBook.id);
        expect(openedNovel?.title, '夏目之心');
        expect(unreadBook.id, isNot(readingBook.id));
        expect(completedBook.id, isNot(readingBook.id));
      },
    );

    testWidgets(
      'search bar toggles open and filters books by title and author',
      (tester) async {
        await tester.runAsync(() async {
          await _importSampleTxtBook(
            store,
            fileName: 'norwegian_wood.txt',
            title: '挪威的森林',
            author: '村上春树',
            bodySeed: '三十七岁的我当时正坐在波音747客机的座椅上。',
          );
          await _importSampleTxtBook(
            store,
            fileName: 'rashomon.txt',
            title: '罗生门',
            author: '芥川龙之介',
            bodySeed: '某日傍晚，一个家仆在罗生门下避雨。',
          );
        });

        await tester.pumpWidget(
          _wrapApp(
            YohakuLibraryPage(
              repository: repository,
              libraryState: libraryState,
              sessionStore: sessionStore,
              onOpenReader: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TextField), findsNothing);
        expect(find.text('挪威的森林'), findsOneWidget);
        expect(find.text('罗生门'), findsOneWidget);

        // Toggle search open.
        await tester.tap(find.byTooltip('搜索书库'));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);

        // Filter by title.
        await tester.enterText(find.byType(TextField), '森林');
        await tester.pumpAndSettle();
        expect(find.text('挪威的森林'), findsOneWidget);
        expect(find.text('罗生门'), findsNothing);

        // Filter by author.
        await tester.enterText(find.byType(TextField), '芥川');
        await tester.pumpAndSettle();
        expect(find.text('罗生门'), findsOneWidget);
        expect(find.text('挪威的森林'), findsNothing);

        // Unmatched query shows empty filter feedback.
        await tester.enterText(find.byType(TextField), '不存在的书');
        await tester.pumpAndSettle();
        expect(find.text('没有符合条件的书籍'), findsOneWidget);

        // Closing search resets query and restores full list.
        await tester.tap(find.byTooltip('关闭搜索'));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
        expect(find.text('挪威的森林'), findsOneWidget);
        expect(find.text('罗生门'), findsOneWidget);
      },
    );
  });

  group('YohakuStatisticsPage', () {
    testWidgets(
      'renders Statistics header, summary metrics, year switcher, and annual heatmap',
      (tester) async {
        final refNow = DateTime(2026, 12, 25, 20, 0);
        final book = Novel(
          id: 1001,
          title: '银河铁道之夜',
          author: '宫泽贤治',
          genre: '本地导入',
          summary: '',
          colors: const <Color>[Color(0xFF646464), Color(0xFF303030)],
          chapters: const <NovelChapter>[],
          chapterCount: 4,
          isComplete: true,
        );

        await sessionStore.addSession(
          ReadingSession(
            id: 'rs_2026_12_25',
            bookId: '${book.id}',
            startedAt: DateTime(2026, 12, 25, 19, 0),
            endedAt: DateTime(2026, 12, 25, 19, 45),
            durationSeconds: 2700,
            source: ReadingSessionSource.automatic,
            createdAt: DateTime(2026, 12, 25, 19, 0),
            updatedAt: DateTime(2026, 12, 25, 19, 45),
          ),
        );

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: YohakuStatisticsPage(
                sessionStore: sessionStore,
                books: <Novel>[book],
                bookProgressOf: (_) => 0.4,
                now: refNow,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Statistics'), findsOneWidget);
        expect(find.text('年阅读时长'), findsOneWidget);
        expect(find.text('今日'), findsOneWidget);
        expect(find.text('本周'), findsOneWidget);
        expect(find.text('本月'), findsOneWidget);
        expect(find.text('累计'), findsOneWidget);
        expect(find.text('在读 / 读完'), findsOneWidget);
        expect(find.text('阅读天数'), findsOneWidget);
        expect(find.text('连续 / 最长'), findsOneWidget);

        // Scroll to heatmap and year switcher (`< 2026 >`).
        await tester.scrollUntilVisible(
          find.byType(YohakuAnnualHeatmap),
          200,
          scrollable: _verticalScrollableFinder(),
        );
        await tester.pumpAndSettle();

        expect(find.text('年度热力图'), findsOneWidget);
        expect(find.byType(YohakuAnnualHeatmap), findsOneWidget);
        expect(find.byTooltip('上一年'), findsOneWidget);
        expect(find.byTooltip('下一年'), findsOneWidget);
        expect(find.text('2026'), findsAtLeastNWidgets(1));

        // Switch year backwards (`2026` -> `2025`) and back to `2026`.
        await tester.tap(find.byTooltip('上一年'));
        await tester.pumpAndSettle();
        expect(find.text('2025'), findsAtLeastNWidgets(1));
        expect(
          tester
              .widget<YohakuAnnualHeatmap>(find.byType(YohakuAnnualHeatmap))
              .year,
          2025,
        );

        await tester.tap(find.byTooltip('下一年'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<YohakuAnnualHeatmap>(find.byType(YohakuAnnualHeatmap))
              .year,
          2026,
        );
      },
    );

    testWidgets(
      'displays sessions for selected date and updates live when sessionStore.addSession is called',
      (tester) async {
        final refNow = DateTime(2026, 12, 25, 21, 0);
        final bookA = Novel(
          id: 2001,
          title: '斜阳',
          author: '太宰治',
          genre: '本地导入',
          summary: '',
          colors: const <Color>[Color(0xFF646464), Color(0xFF303030)],
          chapters: const <NovelChapter>[],
          chapterCount: 3,
          isComplete: true,
        );
        final bookB = Novel(
          id: 2002,
          title: '古都',
          author: '川端康成',
          genre: '本地导入',
          summary: '',
          colors: const <Color>[Color(0xFF646464), Color(0xFF303030)],
          chapters: const <NovelChapter>[],
          chapterCount: 5,
          isComplete: true,
        );

        await sessionStore.addSession(
          ReadingSession(
            id: 'rs_initial',
            bookId: '${bookA.id}',
            startedAt: DateTime(2026, 12, 25, 9, 0),
            endedAt: DateTime(2026, 12, 25, 9, 30),
            durationSeconds: 1800,
            source: ReadingSessionSource.automatic,
            createdAt: DateTime(2026, 12, 25, 9, 0),
            updatedAt: DateTime(2026, 12, 25, 9, 30),
            note: '晨读笔记',
          ),
        );

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: YohakuStatisticsPage(
                sessionStore: sessionStore,
                books: <Novel>[bookA, bookB],
                bookProgressOf: (_) => 0.25,
                now: refNow,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('斜阳'),
          250,
          scrollable: _verticalScrollableFinder(),
        );
        await tester.pumpAndSettle();

        expect(find.text('2026-12-25'), findsOneWidget);
        expect(find.text('斜阳'), findsOneWidget);
        expect(find.text('晨读笔记'), findsOneWidget);
        expect(find.text('古都'), findsNothing);

        // Add a new session for the same day and verify live update.
        await sessionStore.addSession(
          ReadingSession(
            id: 'rs_live_added',
            bookId: '${bookB.id}',
            startedAt: DateTime(2026, 12, 25, 20, 0),
            endedAt: DateTime(2026, 12, 25, 20, 40),
            durationSeconds: 2400,
            source: ReadingSessionSource.manual,
            createdAt: DateTime(2026, 12, 25, 20, 0),
            updatedAt: DateTime(2026, 12, 25, 20, 40),
            note: '夜间补录',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('古都'), findsOneWidget);
        expect(find.text('夜间补录'), findsOneWidget);
        expect(find.text('斜阳'), findsOneWidget);
      },
    );

    testWidgets(
      'shows unattributed legacy footnote only when legacyTotalSeconds exceeds sessionStore.totalSeconds',
      (tester) async {
        final refNow = DateTime(2026, 12, 25, 18, 0);

        await sessionStore.addSession(
          ReadingSession(
            id: 'rs_current',
            bookId: '3001',
            startedAt: DateTime(2026, 12, 25, 10, 0),
            endedAt: DateTime(2026, 12, 25, 10, 30),
            durationSeconds: 1800, // 30m
            source: ReadingSessionSource.automatic,
            createdAt: DateTime(2026, 12, 25, 10, 0),
            updatedAt: DateTime(2026, 12, 25, 10, 30),
          ),
        );

        // legacyTotalSeconds (5400s = 1h 30m) > sessionStore.totalSeconds (1800s = 30m)
        // => unattributed delta is 3600s = 1h.
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: YohakuStatisticsPage(
                sessionStore: sessionStore,
                books: const <Novel>[],
                bookProgressOf: (_) => 0,
                legacyTotalSeconds: 5400,
                now: refNow,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('另含旧版累计阅读 1h（无分日明细，未折算至热力图）'),
          findsOneWidget,
        );

        // When legacyTotalSeconds <= sessionStore.totalSeconds, footnote is absent.
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: YohakuStatisticsPage(
                sessionStore: sessionStore,
                books: const <Novel>[],
                bookProgressOf: (_) => 0,
                legacyTotalSeconds: 1800,
                now: refNow,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('另含旧版累计阅读'), findsNothing);
      },
    );
  });

  group('YohakuSettingsPage', () {
    testWidgets('renders Settings header and all 5 grouped sections', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          YohakuSettingsPage(
            repository: repository,
            libraryState: libraryState,
            sessionStore: sessionStore,
            onLibraryChanged: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Reading'), findsOneWidget);

      for (final section in const <String>['Library', 'Data', 'About']) {
        await tester.scrollUntilVisible(
          find.text(section),
          250,
          scrollable: _verticalScrollableFinder(),
        );
        await tester.pumpAndSettle();
        expect(find.text(section), findsOneWidget);
      }
    });

    testWidgets('switching Appearance theme updates libraryState.theme', (
      tester,
    ) async {
      expect(libraryState.theme, ThemeMode.system);

      await tester.pumpWidget(
        _wrapApp(
          YohakuSettingsPage(
            repository: repository,
            libraryState: libraryState,
            sessionStore: sessionStore,
            onLibraryChanged: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to light theme.
      await tester.tap(find.textContaining('浅色'));
      await tester.pumpAndSettle();
      expect(libraryState.theme, ThemeMode.light);

      // Switch to dark theme.
      await tester.tap(find.textContaining('深色'));
      await tester.pumpAndSettle();
      expect(libraryState.theme, ThemeMode.dark);

      // Switch back to system theme.
      await tester.tap(find.text('跟随系统'));
      await tester.pumpAndSettle();
      expect(libraryState.theme, ThemeMode.system);
    });

    testWidgets(
      'Data section lists all 5 export/import/backup actions and contains no Astro or blog export UI',
      (tester) async {
        await tester.pumpWidget(
          _wrapApp(
            YohakuSettingsPage(
              repository: repository,
              libraryState: libraryState,
              sessionStore: sessionStore,
              onLibraryChanged: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        const expectedDataItems = <String>[
          '导出阅读记录 (JSON)',
          '导入 / 合并阅读记录',
          '完整备份 (ZIP，含原文件)',
          '恢复完整备份 (ZIP / JSON)',
          '分享阅读记录 (JSON)',
        ];

        for (final label in expectedDataItems) {
          await tester.scrollUntilVisible(
            find.text(label),
            250,
            scrollable: _verticalScrollableFinder(),
          );
          await tester.pumpAndSettle();
          expect(find.text(label), findsOneWidget);
        }

        // Sweep through the entire page from top to bottom to ensure no Astro
        // or blog-export UI appears anywhere in Settings.
        final scrollable = tester.state<ScrollableState>(
          _verticalScrollableFinder(),
        );
        final maxExtent = scrollable.position.maxScrollExtent;
        for (double offset = 0; offset <= maxExtent + 1; offset += 250) {
          scrollable.position.jumpTo(offset.clamp(0.0, maxExtent));
          await tester.pump();
          expect(find.textContaining('Astro'), findsNothing);
          expect(find.textContaining('astro'), findsNothing);
          expect(find.textContaining('博客'), findsNothing);
          expect(find.textContaining('Blog'), findsNothing);
          expect(find.textContaining('blog'), findsNothing);
          if (offset >= maxExtent) break;
        }
      },
    );
  });
}
