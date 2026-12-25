import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'engine/app_language.dart';
import 'engine/app_licenses.dart';
import 'engine/app_ui.dart';
import 'engine/app_window_insets.dart';
import 'engine/catalog.dart';
import 'app/storage/local_novel_repository.dart';
import 'app/theme/app_theme.dart';
import 'app/library/book_detail_page.dart';
import 'app/library/library_page.dart';
import 'app/profile/user_profile_store.dart';
import 'app/settings/settings_page.dart';
import 'app/shell/yohaku_shell.dart';
import 'app/statistics/reading_session_store.dart';
import 'app/statistics/statistics_page.dart';
import 'engine/haptic_preferences.dart';
import 'engine/library_state.dart';
import 'engine/pages.dart';
import 'engine/performance_preferences.dart';
import 'engine/touch_sampling.dart';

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

  runApp(
    YohakuApp(
      state: state,
      repository: repository,
      sessionStore: sessionStore,
      profileStore: profileStore,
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
  });

  final LibraryState state;
  final LocalNovelRepository repository;
  final ReadingSessionStore sessionStore;
  final UserProfileStore profileStore;

  @override
  State<YohakuApp> createState() => _YohakuAppState();
}

class _InstantTransitions extends PageTransitionsBuilder {
  const _InstantTransitions();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

final _instantPageTheme = PageTransitionsTheme(
  builders: {
    for (final platform in TargetPlatform.values)
      platform: const _InstantTransitions(),
  },
);

class _YohakuAppState extends State<YohakuApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late Listenable _appListenable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appListenable = Listenable.merge([
      widget.state.applicationChanges,
      widget.state.settingsChanges,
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
        final instant =
            widget.state.reduceMotion ||
            MediaQuery.disableAnimationsOf(context);
        ThemeData theme(Brightness brightness) {
          final base = buildYohakuTheme(brightness);
          return instant
              ? base.copyWith(pageTransitionsTheme: _instantPageTheme)
              : base;
        }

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
                theme: theme(Brightness.light),
                darkTheme: theme(Brightness.dark),
                themeAnimationDuration: instant
                    ? Duration.zero
                    : kThemeAnimationDuration,
                builder: (context, child) {
                  return MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(disableAnimations: instant),
                    child: child!,
                  );
                },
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
                    onOpenReader: _openReader,
                  ),
                  statisticsPage: AnimatedBuilder(
                    animation: widget.repository.local,
                    builder: (context, _) => YohakuStatisticsPage(
                      sessionStore: widget.sessionStore,
                      profileStore: widget.profileStore,
                      books: widget.repository.books,
                      library: (
                        repository: widget.repository,
                        state: widget.state,
                        openReader: _openReader,
                      ),
                      legacyTotalSeconds: widget.state.legacyTotalSeconds,
                      bookLastReadAt: widget.state.lastReadAt,
                      bookProgressOf: (bookId) {
                        final book =
                            widget.repository.localBookOf(bookId) ??
                            widget.state.cachedNovel(bookId);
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
