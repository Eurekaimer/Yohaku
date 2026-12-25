import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_language.dart';
import 'app_licenses.dart';
import 'app_ui.dart';
import 'app_window_insets.dart';
import 'catalog.dart';
import 'core/storage/local_novel_repository.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/app_typography.dart';
import 'features/library/book_detail_page.dart';
import 'features/library/library_page.dart';
import 'features/profile/user_profile_store.dart';
import 'features/settings/settings_page.dart';
import 'features/shell/yohaku_shell.dart';
import 'features/statistics/reading_session_store.dart';
import 'features/statistics/statistics_page.dart';
import 'haptic_preferences.dart';
import 'library_state.dart';
import 'pages.dart';
import 'performance_preferences.dart';
import 'touch_sampling.dart';

const String _defaultSortPrefKey = 'yohaku_library_sort_v1';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  registerAppLicenses();
  TouchSamplingPolicy(binding);
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));

  // Parallel offline-only startup: zero network calls, zero shader warmup.
  final prefs = await SharedPreferences.getInstance();
  final results = await Future.wait<Object>([
    LibraryState.load(),
    LocalNovelRepository.open(),
    ReadingSessionStore.load(prefs),
    UserProfileStore.load(prefs),
  ]);
  final state = results[0] as LibraryState;
  final repository = results[1] as LocalNovelRepository;
  final sessionStore = results[2] as ReadingSessionStore;
  final profileStore = results[3] as UserProfileStore;

  if (chineseLocale(
        state.language.locale ?? binding.platformDispatcher.locale,
      ).countryCode !=
      'CN') {
    unawaited(ChineseText.prepare());
  }
  unawaited(state.loadFonts());

  final brightness = switch (state.theme) {
    ThemeMode.light => Brightness.light,
    ThemeMode.dark => Brightness.dark,
    ThemeMode.system => binding.platformDispatcher.platformBrightness,
  };
  SystemChrome.setSystemUIOverlayStyle(yohakuSystemUiStyle(brightness));

  final savedSortName = prefs.getString(_defaultSortPrefKey);
  final initialSort = YohakuLibrarySort.values
      .where((s) => s.name == savedSortName)
      .firstOrNull ??
      YohakuLibrarySort.recentRead;

  runApp(
    YohakuApp(
      state: state,
      repository: repository,
      sessionStore: sessionStore,
      profileStore: profileStore,
      prefs: prefs,
      initialSort: initialSort,
    ),
  );
}

class YohakuApp extends StatefulWidget {
  const YohakuApp({
    super.key,
    required this.state,
    required this.repository,
    required this.sessionStore,
    required this.profileStore,
    required this.prefs,
    this.initialSort = YohakuLibrarySort.recentRead,
  });

  final LibraryState state;
  final LocalNovelRepository repository;
  final ReadingSessionStore sessionStore;
  final UserProfileStore profileStore;
  final SharedPreferences prefs;
  final YohakuLibrarySort initialSort;

  @override
  State<YohakuApp> createState() => _YohakuAppState();
}

class _YohakuAppState extends State<YohakuApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late YohakuLibrarySort _librarySort = widget.initialSort;
  late Listenable _appListenable;
  late Listenable _statsListenable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appListenable = Listenable.merge([
      widget.state.applicationChanges,
      widget.state.settingsChanges,
    ]);
    _statsListenable = Listenable.merge([
      widget.repository.local,
      widget.state.readingActivity,
    ]);
    widget.state.applicationChanges.addListener(_syncSystemUi);
  }

  @override
  void didChangePlatformBrightness() {
    _syncSystemUi();
  }

  void _syncSystemUi() {
    if (!mounted) return;
    final brightness = switch (widget.state.theme) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness,
    };
    SystemChrome.setSystemUIOverlayStyle(yohakuSystemUiStyle(brightness));
    setState(() {});
  }

  void _handleLibraryChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _setLibrarySort(YohakuLibrarySort sort) async {
    if (_librarySort == sort) return;
    setState(() => _librarySort = sort);
    await widget.prefs.setString(_defaultSortPrefKey, sort.name);
  }

  String _sortLabel(YohakuLibrarySort sort) => switch (sort) {
    YohakuLibrarySort.recentRead => '最近阅读',
    YohakuLibrarySort.recentImported => '最近导入',
    YohakuLibrarySort.title => '书名',
    YohakuLibrarySort.author => '作者',
    YohakuLibrarySort.progress => '阅读进度',
  };

  Future<void> _pickDefaultSort() async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null) return;
    final colors = YohakuColors.of(navContext);
    final chosen = await showModalBottomSheet<YohakuLibrarySort>(
      context: navContext,
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Text(
                  '默认书库排序',
                  style: YohakuTypography.bookTitle(colors.primaryText),
                ),
              ),
              for (final sort in YohakuLibrarySort.values)
                ListTile(
                  title: Text(
                    _sortLabel(sort),
                    style: YohakuTypography.body(
                      sort == _librarySort ? colors.accent : colors.primaryText,
                    ),
                  ),
                  trailing: sort == _librarySort
                      ? Icon(Icons.check, size: 18, color: colors.accent)
                      : null,
                  onTap: () => Navigator.pop(sheetCtx, sort),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null) await _setLibrarySort(chosen);
  }

  Future<void> _openReader(Novel novel) async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    final detailed = await widget.repository.detail(novel);
    final savedPos = widget.state.positionFor(detailed.id);
    final savedChapter =
        savedPos?.chapter ?? widget.state.chapterForNovel(detailed);
    final safeChapter = detailed.chapters.isEmpty
        ? 0
        : savedChapter.clamp(0, detailed.chapters.length - 1);

    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (readerCtx) => ReaderPage(
          novel: detailed,
          state: widget.state,
          repository: widget.repository,
          initialChapter: safeChapter,
          directEntry: true,
          initialPosition: savedPos,
          sessionStore: widget.sessionStore,
          onOpenBookDetail: () {
            navigator.push<void>(
              MaterialPageRoute<void>(
                builder: (_) => YohakuBookDetailPage(
                  novel: detailed,
                  repository: widget.repository,
                  libraryState: widget.state,
                  sessionStore: widget.sessionStore,
                  onOpenReader: (_) => navigator.pop(),
                ),
              ),
            );
          },
        ),
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.state.applicationChanges.removeListener(_syncSystemUi);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _appListenable,
      builder: (context, _) {
        final lightTheme = buildYohakuTheme(Brightness.light);
        final darkTheme = buildYohakuTheme(Brightness.dark);
        return AppWindowInsets(
          child: HapticScope(
            preferences: widget.state.haptics,
            child: PerformanceScope(
              preferences: const PerformancePreferences(enabled: true),
              child: MaterialApp(
                navigatorKey: _navigatorKey,
                title: 'Yohaku',
                debugShowCheckedModeBanner: false,
                themeMode: widget.state.theme,
                theme: lightTheme,
                darkTheme: darkTheme,
                locale: widget.state.language.locale,
                supportedLocales: const [
                  Locale('zh', 'CN'),
                  Locale('zh', 'TW'),
                  Locale('zh', 'HK'),
                  Locale('en'),
                ],
                localizationsDelegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                home: YohakuShell(
                  libraryPage: YohakuLibraryPage(
                    repository: widget.repository,
                    libraryState: widget.state,
                    sessionStore: widget.sessionStore,
                    initialSort: _librarySort,
                    onSortChanged: _setLibrarySort,
                    onOpenReader: _openReader,
                  ),
                  statisticsPage: AnimatedBuilder(
                    animation: _statsListenable,
                    builder: (context, _) => YohakuStatisticsPage(
                      sessionStore: widget.sessionStore,
                      profileStore: widget.profileStore,
                      books: widget.repository.books,
                      legacyTotalSeconds:
                          widget.state.readingActivity.totalSeconds,
                      bookProgressOf: (bookId) {
                        final book = widget.repository.localBookOf(bookId);
                        if (book == null) return 0;
                        return yohakuBookProgress(
                          book,
                          widget.state,
                          widget.sessionStore,
                        );
                      },
                    ),
                  ),
                  settingsPage: YohakuSettingsPage(
                    repository: widget.repository,
                    libraryState: widget.state,
                    sessionStore: widget.sessionStore,
                    profileStore: widget.profileStore,
                    currentLibrarySortLabel: _sortLabel(_librarySort),
                    onSelectDefaultSort: _pickDefaultSort,
                    onLibraryChanged: _handleLibraryChanged,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
