import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yohaku/engine/app_haptics.dart';
import 'package:yohaku/engine/book_documents.dart';
import 'package:yohaku/engine/catalog.dart';
import 'package:yohaku/app/storage/book_file_actions.dart';
import 'package:yohaku/app/storage/local_novel_repository.dart';
import 'package:yohaku/app/theme/app_theme.dart';
import 'package:yohaku/app/library/book_detail_page.dart';
import 'package:yohaku/app/library/library_page.dart';
import 'package:yohaku/app/profile/user_profile_store.dart';
import 'package:yohaku/app/settings/settings_page.dart';
import 'package:yohaku/app/shell/yohaku_shell.dart';
import 'package:yohaku/app/statistics/reading_session.dart';
import 'package:yohaku/app/statistics/reading_session_store.dart';
import 'package:yohaku/app/statistics/statistics_page.dart';
import 'package:yohaku/app/statistics/yohaku_heatmap.dart';
import 'package:yohaku/engine/haptic_preferences.dart';
import 'package:yohaku/engine/library_state.dart';
import 'package:yohaku/engine/local_books.dart';
import 'package:yohaku/engine/local_platform.dart';
import 'package:yohaku/main.dart' show YohakuApp;
import 'package:yohaku/engine/reader_preferences.dart';
import 'package:yohaku/engine/reader_tools.dart';
import 'package:yohaku/engine/reading_activity.dart';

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

  test('old reader themes and effects keep the rest of the layout', () {
    for (final paper in ['milk', 'parchment', 'sage', 'night', 'system']) {
      for (final effect in [
        'staggered',
        'fade',
        'cover',
        'paper',
        'slide',
        'none',
      ]) {
        final prefs = ReaderPreferences.fromJson({
          'paper': paper,
          'pageEffect': effect,
          'mode': 'vertical',
          'backgroundImage': 'paper_123.png',
          'margin': 37,
        });
        expect(prefs.mode, ReaderMode.vertical);
        expect(prefs.margin, 37);
        expect(prefs.darkPaper(false), paper == 'night');
        expect(prefs.darkPaper(true), paper == 'night' || paper == 'system');
        expect(
          prefs.pageEffect,
          effect == 'none' ? ReaderPageEffect.none : ReaderPageEffect.slide,
        );
      }
    }
  });

  test(
    'legacy reading time aggregates installations before rounding each day',
    () async {
      const source = '0123456789abcdef0123456789abcdef';
      final record = jsonEncode({
        'version': 1,
        'sourceId': source,
        'startedAt': 1,
        'sources': {
          source: {
            '2025-10-01': {
              'milliseconds': 1800,
              'books': [1],
            },
            '2025-10-02': {
              'milliseconds': 900,
              'books': [2],
            },
          },
          '9876543210abcdef9876543210abcdef': {
            '2025-10-01': {
              'milliseconds': 500,
              'books': [1],
            },
          },
        },
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(legacyReadingActivityKey, record);
      final restored = await LibraryState.load();
      addTearDown(restored.dispose);
      expect(restored.legacyTotalSeconds, 2);
      expect(prefs.getString(legacyReadingActivityKey), record);
      expect(legacyReadingSeconds('invalid'), 0);
    },
  );

  testWidgets(
    'flat reader sheets change paper and vertical page turning directly',
    (tester) async {
      final book = Novel(
        id: 1001,
        title: '示例',
        author: '作者',
        genre: '本地导入',
        summary: '',
        colors: const [Colors.black, Colors.white],
        chapters: const [],
        chapterCount: 1,
        isComplete: true,
      );
      // Keep the preference write queue in the widget test's async zone.
      libraryState.dispose();
      libraryState = await LibraryState.load();
      Future<void> open(ReaderToolsScope scope) async {
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: ReaderTools(
                scope: scope,
                novel: book,
                state: libraryState,
                position: null,
                onAddBookmark: () async => null,
                onFontSize: (v) => libraryState.setFontSize(v),
                onLineHeight: (v) => libraryState.setLineHeight(v),
                onReset: () => libraryState.setReaderPreferences(
                  const ReaderPreferences(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> choose(String key) async {
        final target = find.byKey(ValueKey(key));
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await open(ReaderToolsScope.appearance);
      await choose('reader-paper-night');
      expect(libraryState.readerPreferences.darkPaper(false), isTrue);
      await choose('reader-paper-milk');
      expect(libraryState.readerPreferences.darkPaper(true), isFalse);
      await choose('reader-paper-system');
      expect(libraryState.readerPreferences.darkPaper(true), isTrue);
      await open(ReaderToolsScope.operations);
      await choose('reader-mode-vertical');
      await choose('reader-page-effect-none');
      expect(libraryState.readerPreferences.pageEffect, ReaderPageEffect.none);
      await choose('reader-page-effect-slide');
      expect(libraryState.readerPreferences.pageEffect, ReaderPageEffect.slide);
    },
  );

  testWidgets('reader routes are instant by default and can animate again', (
    tester,
  ) async {
    final profile = UserProfileStore.inMemory();
    addTearDown(profile.dispose);
    await tester.pumpWidget(
      YohakuApp(
        state: libraryState,
        repository: repository,
        sessionStore: sessionStore,
        profileStore: profile,
      ),
    );
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    MaterialPageRoute<void> open() {
      final route = MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('详情')),
      );
      unawaited(navigator.push(route));
      return route;
    }

    final first = open();
    await tester.pump();
    expect(first.animation!.isCompleted, isTrue);
    expect(find.text('详情'), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    await libraryState.setReduceMotion(false);
    await tester.pumpAndSettle();
    final second = open();
    await tester.pump();
    expect(second.animation!.isCompleted, isFalse);
    await tester.pumpAndSettle();
    expect(second.animation!.isCompleted, isTrue);
  });

  testWidgets('legacy enabled preferences cannot trigger platform feedback', (
    tester,
  ) async {
    const channel = MethodChannel('org.mewx.wenku8_flutter/haptics');
    const preferences = HapticPreferences(enabled: true);
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    await tester.pumpWidget(
      const HapticScope(preferences: preferences, child: SizedBox()),
    );
    for (final target in [channel, SystemChannels.platform]) {
      messenger.setMockMethodCallHandler(target, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(target, null));
    }
    final context = tester.element(find.byType(SizedBox));
    for (final cue in HapticCue.values) {
      AppHaptics.play(context, cue);
      AppHaptics.preview(context, cue, preferences: preferences);
    }
    await tester.pump();
    expect(calls, isEmpty);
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

  testWidgets(
    'detail shows exact copyable managed path and retains missing metadata',
    (tester) async {
      late Novel book;
      await tester.runAsync(() async {
        book = await _importSampleTxtBook(
          store,
          fileName: 'sample.txt',
          title: '测试书',
          author: '作者',
          bodySeed: '正文',
        );
      });
      final path = '${tempDir.absolute.path}/${book.id}/original';
      await tester.pumpWidget(
        _wrapApp(
          YohakuBookDetailPage(
            novel: book,
            repository: repository,
            libraryState: libraryState,
            sessionStore: sessionStore,
            onOpenReader: (_) {},
          ),
        ),
      );
      await tester.scrollUntilVisible(
        find.text('原文件信息'),
        250,
        scrollable: _verticalScrollableFinder(),
      );
      for (
        var i = 0;
        i < 50 && find.text('正在读取原文件信息…').evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      await tester.scrollUntilVisible(
        find.text('完整保存路径'),
        100,
        scrollable: _verticalScrollableFinder(),
      );
      expect(find.text('应用内受管副本'), findsOneWidget);
      expect(find.text('sample.txt'), findsOneWidget);
      expect(find.text(path), findsOneWidget);
      final messenger = tester.binding.defaultBinaryMessenger;
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.ensureVisible(find.byTooltip('复制完整保存路径'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('复制完整保存路径'));
      await tester.pumpAndSettle();
      expect(copied, path);
      expect(find.text('已复制完整保存路径'), findsOneWidget);
      await tester.runAsync(() async {
        await File(path).delete();
        final missing = await BookFileActions.inspectStorageLocation(
          store,
          book.id,
        );
        expect(missing.mode, '缺少原文件');
        expect(missing.path, path);
        expect(missing.fileName, 'sample.txt');
        expect(missing.exists, isFalse);
        expect(
          await BookFileActions.inspectOriginalFile(store, book.id),
          isNull,
        );
      });
    },
  );

  testWidgets('linked book retains external reference when access is lost', (
    tester,
  ) async {
    const id = localBookIdStart + 13;
    final directory = Directory('${tempDir.path}/$id')..createSync();
    File('${directory.path}/book.json').writeAsStringSync(
      jsonEncode({
        'source': {
          'name': 'linked.txt',
          'linkedText': {'reference': 'ref', 'size': 200},
        },
      }),
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      BookDocuments.channel,
      (call) async => {'path': 'content://local/linked.txt', 'readable': false},
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(BookDocuments.channel, null),
    );
    final info = await tester.runAsync(
      () => BookFileActions.inspectStorageLocation(store, id),
    );
    expect(info!.mode, '外部文件链接');
    expect(info.path, 'content://local/linked.txt');
    expect(info.exists, isFalse);
    expect(info.sizeBytes, 200);
  });

  group('YohakuLibraryPage', () {
    testWidgets('batch picker shows current file and summarizes all failures', (
      tester,
    ) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final second = Completer<Map<String, String>>();
      messenger.setMockMethodCallHandler(BookDocuments.channel, (call) async {
        if (call.method == 'pickBooks') {
          return [
            {'name': 'one.epub', 'error': '读取失败'},
            {'name': 'two.txt', 'token': 'two'},
          ];
        }
        if (call.method == 'stageImportBook') return second.future;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(BookDocuments.channel, null),
      );
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: YohakuLibraryPage(
              repository: repository,
              libraryState: libraryState,
              sessionStore: sessionStore,
              onOpenReader: (_) {},
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('导入本地书籍'));
      await tester.pump();
      await tester.pump();
      expect(find.text('导入中 (2/2)…'), findsOneWidget);
      second.complete({'name': 'two.txt', 'error': '无法访问'});
      await tester.pumpAndSettle();
      expect(find.textContaining('失败 2 个'), findsOneWidget);
      expect(find.textContaining('one.epub'), findsOneWidget);
      expect(find.textContaining('two.txt'), findsOneWidget);
    });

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

    testWidgets('library sort survives reloading LibraryState', (tester) async {
      libraryState.dispose();
      libraryState = await LibraryState.load();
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
      await tester.tap(find.byType(PopupMenuButton<YohakuLibrarySort>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('作者'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('书库视图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('窗格视图'));
      await tester.pumpAndSettle();
      final restored = await LibraryState.load();
      addTearDown(restored.dispose);
      expect(restored.librarySort, YohakuLibrarySort.author);
      expect(restored.libraryView, YohakuLibraryView.grid);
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

        // Reload persisted positions so subsequent preference writes run in
        // the widget test's clock, not the real file-import zone.
        libraryState.dispose();
        libraryState = await LibraryState.load();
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

        await tester.binding.setSurfaceSize(const Size(360, 740));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpAndSettle();
        Future<void> switchView(String label) async {
          await tester.tap(find.byTooltip('书库视图'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }

        await switchView('窗格视图');
        final covers = find.byType(YohakuBookCover);
        expect(covers, findsNWidgets(3));
        expect(tester.getSize(covers.first), tester.getSize(covers.last));
        expect(
          tester.getTopLeft(covers.first).dy,
          tester.getTopLeft(covers.last).dy,
        );
        expect(tester.getTopRight(covers.last).dx, closeTo(340, 0.01));
        await tester.tap(find.text('雪国物语'));
        expect(openedNovel?.id, unreadBook.id);
        await tester.tap(find.text('阅读中'));
        await tester.pumpAndSettle();
        expect(covers, findsOneWidget);
        final width = tester.getSize(covers).width;
        await tester.binding.setSurfaceSize(const Size(720, 740));
        await tester.pumpAndSettle();
        expect(tester.getSize(covers).width, lessThan(width * 1.25));
        await switchView('列表视图');
        expect(covers, findsNothing);
        expect(find.text('雪国物语'), findsNothing);
        expect(find.text('夏目漱石'), findsOneWidget);
        await tester.tap(find.text('夏目之心'));
        expect(openedNovel?.id, readingBook.id);
        await switchView('图文视图');
        expect(covers, findsOneWidget);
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
    for (final removed in [false, true]) {
      testWidgets(
        'long press clears saved completion after reload (removed: $removed)',
        (tester) async {
          late Novel book;
          await tester.runAsync(() async {
            book = await _importSampleTxtBook(
              store,
              fileName: 'winter.txt',
              title: '冬日记',
              author: '冬',
              bodySeed: '一场雪',
            );
            await libraryState.savePosition(
              novel: book,
              chapter: book.chapters.length - 1,
              offset: 100,
              maximum: 100,
              width: 360,
            );
            if (removed) await store.remove(book.id);
          });
          libraryState.dispose();
          libraryState = await LibraryState.load();
          final id = '${book.id}';
          final now = DateTime.fromMillisecondsSinceEpoch(
            libraryState.lastReadAt(book.id),
          );
          if (!removed) {
            await sessionStore.updateBookMeta(
              BookReadingMeta(
                bookId: id,
                statusOverride: BookReadingStatus.completed,
                completedDate: formatCivilDate(now),
                startedDate: formatCivilDate(now),
                rereadCount: 2,
                tags: const ['冬'],
                volume: 3,
                isPublicForBlog: false,
              ),
            );
          }
          Novel? opened;
          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                body: YohakuStatisticsPage(
                  sessionStore: sessionStore,
                  books: repository.books,
                  now: now,
                  library: (
                    repository: repository,
                    state: libraryState,
                    openReader: (novel) => opened = novel,
                  ),
                  bookProgressOf: (_) =>
                      yohakuBookProgress(book, libraryState, sessionStore),
                  bookLastReadAt: libraryState.lastReadAt,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final cover = find.byType(YohakuBookCover);
          Future<void> menu() async {
            await tester.longPress(cover);
            await tester.pumpAndSettle();
          }

          Future<void> tap(String label) async {
            await tester.tap(find.text(label));
            await tester.pumpAndSettle();
          }

          expect(find.text('冬日记'), findsOneWidget);
          await menu();
          if (removed) {
            expect(find.text('阅读'), findsNothing);
            expect(find.text('编辑书籍信息'), findsNothing);
          } else {
            await tap('阅读');
            expect(opened?.id, book.id);
            await menu();
            await tap('编辑书籍信息');
            expect(find.widgetWithText(TextField, '冬日记'), findsOneWidget);
            await tap('取消');
            await menu();
          }
          await tap('删除阅读记录');
          await tap('取消');
          expect(libraryState.finishedReading(book), isTrue);
          await menu();
          await tap('删除阅读记录');
          await tap('删除');
          expect(cover, findsNothing);
          expect(find.text('0 本'), findsOneWidget);
          final restored = await LibraryState.load();
          addTearDown(restored.dispose);
          expect(restored.hasRead(book.id), isFalse);
          expect(store.contains(book.id), !removed);
          if (!removed) {
            final reloaded = await ReadingSessionStore.load();
            addTearDown(reloaded.dispose);
            final meta = reloaded.metaFor(id);
            expect(meta.completedDate, isNull);
            expect(meta.startedDate, isNull);
            expect(meta.statusOverride, isNull);
            expect(meta.rereadCount, 0);
            expect(meta.tags, ['冬']);
            expect(meta.volume, 3);
            expect(meta.isPublicForBlog, isFalse);
            expect(
              yohakuBookStatus(book, restored, reloaded),
              BookReadingStatus.unread,
            );
          }
        },
      );
    }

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
      'one row per book, chronological ranges, expand and delete a period',
      (tester) async {
        final today = DateTime(2026, 12, 25);
        for (final (id, book, hour, minutes) in [
          ('evening', '甲书', 21, 20),
          ('morning', '甲书', 9, 25),
          ('noon', '乙书', 12, 10),
        ]) {
          final start = today.add(Duration(hours: hour));
          await sessionStore.addSession(
            ReadingSession(
              id: id,
              bookId: 'custom:$book',
              startedAt: start,
              endedAt: start.add(Duration(minutes: minutes)),
              durationSeconds: minutes * 60,
              source: ReadingSessionSource.automatic,
              createdAt: start,
              updatedAt: start,
            ),
          );
        }
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: YohakuStatisticsPage(
                sessionStore: sessionStore,
                books: const [],
                bookProgressOf: (_) => 0,
                now: today,
              ),
            ),
          ),
        );
        await tester.scrollUntilVisible(
          find.text('乙书'),
          250,
          scrollable: _verticalScrollableFinder(),
        );
        await tester.pumpAndSettle();
        expect(find.text('甲书'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('甲书')).dy,
          lessThan(tester.getTopLeft(find.text('乙书')).dy),
        );
        expect(find.text('45m'), findsOneWidget);
        expect(find.text('09:00–09:25 · 21:00–21:20'), findsOneWidget);
        expect(find.byTooltip('编辑'), findsOneWidget);
        await tester.tap(find.text('2 个时段'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('乙书'),
          100,
          scrollable: _verticalScrollableFinder(),
        );
        await tester.pumpAndSettle();
        expect(find.text('甲书'), findsOneWidget);
        expect(find.byTooltip('编辑'), findsNWidgets(3));
        expect(find.byTooltip('删除'), findsNWidgets(3));
        await tester.tap(find.byTooltip('删除').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除'));
        await tester.pumpAndSettle();
        expect(find.text('2 个时段'), findsNothing);
        expect(find.text('21:00–21:20'), findsOneWidget);
        expect(sessionStore.sessions.map((s) => s.id), ['evening', 'noon']);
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
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        LocalPlatform.channel,
        (call) async => call.method == 'getAppVersion'
            ? {'version': '2.3.4', 'buildNumber': 42}
            : null,
      );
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
      await tester.scrollUntilVisible(
        find.text('v2.3.4 (42)'),
        100,
        scrollable: _verticalScrollableFinder(),
      );
      expect(find.text('v2.3.4 (42)'), findsOneWidget);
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

      expect(libraryState.reduceMotion, isTrue);
      final toggle = find.widgetWithText(Row, '关闭启动与页面过渡动画').first;
      await tester.tap(
        find.descendant(of: toggle, matching: find.byType(Switch)).first,
      );
      await tester.pumpAndSettle();
      expect(libraryState.reduceMotion, isFalse);
      final restored = await LibraryState.load();
      expect(restored.reduceMotion, isFalse);
      restored.dispose();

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
