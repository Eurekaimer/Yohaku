import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../catalog.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../local_platform.dart';
import '../profile/user_profile_store.dart';
import 'reading_session.dart';
import 'reading_session_store.dart';
import 'yohaku_heatmap.dart';

/// Time granularity rendered on a Yohaku reading summary card.
enum ReadingCardPeriod { monthly, yearly }

/// Opens the Yohaku reading summary card preview and export bottom sheet.
Future<void> showYohakuReadingCardExportSheet({
  required BuildContext context,
  required ReadingSessionStore sessionStore,
  required UserProfileStore profileStore,
  required List<Novel> books,
  required int initialYear,
  int? initialMonth,
  DateTime? now,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => YohakuReadingCardExportSheet(
      sessionStore: sessionStore,
      profileStore: profileStore,
      books: books,
      initialYear: initialYear,
      initialMonth: initialMonth,
      now: now,
    ),
  );
}

/// Interactive preview and PNG export sheet for Yohaku monthly/yearly
/// Japanese stationery reading cards.
class YohakuReadingCardExportSheet extends StatefulWidget {
  const YohakuReadingCardExportSheet({
    super.key,
    required this.sessionStore,
    required this.profileStore,
    required this.books,
    required this.initialYear,
    this.initialMonth,
    this.now,
  });

  final ReadingSessionStore sessionStore;
  final UserProfileStore profileStore;
  final List<Novel> books;
  final int initialYear;
  final int? initialMonth;
  final DateTime? now;

  @override
  State<YohakuReadingCardExportSheet> createState() =>
      _YohakuReadingCardExportSheetState();
}

class _YohakuReadingCardExportSheetState
    extends State<YohakuReadingCardExportSheet> {
  static const String _customBookPrefix = 'custom:';
  static const int _minYear = 2000;

  final GlobalKey _cardBoundaryKey = GlobalKey();

  late ReadingCardPeriod _period;
  late int _year;
  late int _month;
  bool? _darkCard;
  bool _exporting = false;
  String? _statusMessage;
  bool _statusIsError = false;

  DateTime get _referenceNow {
    final raw = widget.now ?? DateTime.now();
    return raw.isUtc ? raw.toLocal() : raw;
  }

  @override
  void initState() {
    super.initState();
    final ref = _referenceNow;
    _year = widget.initialYear;
    if (widget.initialMonth != null) {
      _period = ReadingCardPeriod.monthly;
      _month = widget.initialMonth!.clamp(1, 12);
    } else {
      _period = ReadingCardPeriod.yearly;
      _month = _year == ref.year ? ref.month : 12;
    }
    widget.sessionStore.addListener(_onStoresChanged);
    widget.profileStore.addListener(_onStoresChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _darkCard ??= Theme.of(context).brightness == Brightness.dark;
  }

  @override
  void didUpdateWidget(covariant YohakuReadingCardExportSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionStore != widget.sessionStore) {
      oldWidget.sessionStore.removeListener(_onStoresChanged);
      widget.sessionStore.addListener(_onStoresChanged);
    }
    if (oldWidget.profileStore != widget.profileStore) {
      oldWidget.profileStore.removeListener(_onStoresChanged);
      widget.profileStore.addListener(_onStoresChanged);
    }
  }

  @override
  void dispose() {
    widget.sessionStore.removeListener(_onStoresChanged);
    widget.profileStore.removeListener(_onStoresChanged);
    super.dispose();
  }

  void _onStoresChanged() {
    if (mounted) setState(() {});
  }

  int get _maxYear {
    final years = widget.sessionStore.availableYears(now: _referenceNow);
    return math.max(_referenceNow.year, years.first);
  }

  bool get _canGoPrev {
    if (_period == ReadingCardPeriod.yearly) {
      return _year > _minYear;
    }
    return _year > _minYear || _month > 1;
  }

  bool get _canGoNext {
    if (_period == ReadingCardPeriod.yearly) {
      return _year < _maxYear;
    }
    final ref = _referenceNow;
    final maxY = _maxYear;
    final maxM = maxY > ref.year ? 12 : ref.month;
    return _year < maxY || (_year == maxY && _month < maxM);
  }

  void _stepPeriod(int delta) {
    setState(() {
      _statusMessage = null;
      if (_period == ReadingCardPeriod.yearly) {
        _year = (_year + delta).clamp(_minYear, _maxYear);
      } else {
        var nextMonth = _month + delta;
        var nextYear = _year;
        while (nextMonth < 1) {
          nextMonth += 12;
          nextYear -= 1;
        }
        while (nextMonth > 12) {
          nextMonth -= 12;
          nextYear += 1;
        }
        if (nextYear < _minYear) {
          nextYear = _minYear;
          nextMonth = 1;
        }
        final ref = _referenceNow;
        final maxY = _maxYear;
        final maxM = maxY > ref.year ? 12 : ref.month;
        if (nextYear > maxY || (nextYear == maxY && nextMonth > maxM)) {
          nextYear = maxY;
          nextMonth = maxM;
        }
        _year = nextYear;
        _month = nextMonth;
      }
    });
  }

  _ReadingCardSummary _computeSummary() {
    final prefix = _period == ReadingCardPeriod.yearly
        ? '${_year.toString().padLeft(4, '0')}-'
        : '${_year.toString().padLeft(4, '0')}-${_month.toString().padLeft(2, '0')}-';

    final dailySeconds = <String, int>{};
    final bookSeconds = <String, int>{};

    for (final session in widget.sessionStore.sessions) {
      if (session.durationSeconds <= 0) continue;
      final split = session.splitDurationByCivilDay();
      var matchedForSession = 0;
      for (final entry in split.entries) {
        if (entry.value <= 0 || !entry.key.startsWith(prefix)) continue;
        dailySeconds[entry.key] = (dailySeconds[entry.key] ?? 0) + entry.value;
        matchedForSession += entry.value;
      }
      if (matchedForSession > 0) {
        bookSeconds[session.bookId] =
            (bookSeconds[session.bookId] ?? 0) + matchedForSession;
      }
    }

    var totalSeconds = 0;
    for (final sec in dailySeconds.values) {
      totalSeconds += sec;
    }

    final activeDays = dailySeconds.length;
    final booksReadCount = bookSeconds.length;
    final longestStreak = _computeLongestStreak(dailySeconds.keys);
    final avgDailySeconds = activeDays > 0 ? totalSeconds ~/ activeDays : 0;

    final sortedBooks = bookSeconds.entries.toList()
      ..sort((a, b) {
        final byTime = b.value.compareTo(a.value);
        if (byTime != 0) return byTime;
        return a.key.compareTo(b.key);
      });

    final topBooks = sortedBooks
        .take(3)
        .map(
          (entry) => _BookDurationEntry(
            title: _resolveBookTitle(entry.key),
            seconds: entry.value,
          ),
        )
        .toList(growable: false);

    return _ReadingCardSummary(
      dailySeconds: dailySeconds,
      totalSeconds: totalSeconds,
      readingDays: activeDays,
      booksCount: booksReadCount,
      longestStreak: longestStreak,
      avgDailySeconds: avgDailySeconds,
      topBooks: topBooks,
    );
  }

  String _resolveBookTitle(String bookId) {
    for (final book in widget.books) {
      if (book.id.toString() == bookId) return book.title;
    }
    if (bookId.startsWith(_customBookPrefix)) {
      final title = bookId.substring(_customBookPrefix.length).trim();
      if (title.isNotEmpty) return title;
    }
    return '书籍 #$bookId';
  }

  static int _computeLongestStreak(Iterable<String> dayKeys) {
    final utcDays = <DateTime>[];
    for (final key in dayKeys) {
      final parts = key.split('-');
      if (parts.length != 3) continue;
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final d = int.tryParse(parts[2]);
      if (y != null && m != null && d != null) {
        utcDays.add(DateTime.utc(y, m, d));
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

  String get _exportFileName {
    final y = _year.toString().padLeft(4, '0');
    if (_period == ReadingCardPeriod.monthly) {
      final m = _month.toString().padLeft(2, '0');
      return 'yohaku_reading_${y}_$m.png';
    }
    return 'yohaku_reading_$y.png';
  }

  Future<Uint8List> _captureCardPng() async {
    await WidgetsBinding.instance.endOfFrame;
    final boundaryObject = _cardBoundaryKey.currentContext?.findRenderObject();
    if (boundaryObject is! RenderRepaintBoundary) {
      throw StateError('无法定位阅读卡片渲染区域');
    }
    final image = await boundaryObject.toImage(pixelRatio: 3.0);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('无法编码阅读卡片 PNG 图像');
      }
      return byteData.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> _shareCard() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final pngBytes = await _captureCardPng();
      await LocalPlatform.shareImage(pngBytes, _exportFileName);
      if (mounted) {
        setState(() {
          _statusMessage = '已调起系统分享';
          _statusIsError = false;
        });
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _statusMessage = error.message ?? '分享卡片失败，请重试';
          _statusIsError = true;
        });
      }
    } on MissingPluginException {
      if (mounted) {
        setState(() {
          _statusMessage = '当前平台暂不支持分享图片';
          _statusIsError = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _statusMessage = '生成或分享卡片失败，请重试';
          _statusIsError = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
      }
    }
  }

  Future<void> _saveToGallery() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final pngBytes = await _captureCardPng();
      await LocalPlatform.saveImageToGallery(pngBytes, _exportFileName);
      if (mounted) {
        setState(() {
          _statusMessage = '已保存到相册';
          _statusIsError = false;
        });
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _statusMessage = error.message ?? '保存到相册失败，请重试';
          _statusIsError = true;
        });
      }
    } on MissingPluginException {
      if (mounted) {
        setState(() {
          _statusMessage = '当前平台暂不支持保存到相册';
          _statusIsError = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _statusMessage = '生成或保存卡片失败，请重试';
          _statusIsError = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sheetColors = YohakuColors.of(context);
    final isDarkCard = _darkCard ?? false;
    final cardColors = isDarkCard ? YohakuColors.dark : YohakuColors.light;
    final summary = _computeSummary();
    final profile = widget.profileStore.profile;
    final refNow = _referenceNow;

    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              YohakuSpacing.pageHorizontal,
              YohakuSpacing.md,
              YohakuSpacing.pageHorizontal,
              YohakuSpacing.sm,
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: 32,
                  height: 3,
                  decoration: BoxDecoration(
                    color: sheetColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: YohakuSpacing.md),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Reading Card',
                            style: YohakuTypography.sectionLabel(
                              sheetColors.mutedText,
                            ),
                          ),
                          Text(
                            '分享阅读卡片',
                            style: YohakuTypography.pageTitleZh(
                              sheetColors.primaryText,
                            ).copyWith(fontSize: 19),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => showYohakuProfileEditorSheet(
                        context: context,
                        profileStore: widget.profileStore,
                      ),
                      child: Text(
                        '编辑个人信息',
                        style: YohakuTypography.caption(sheetColors.accent),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Divider(
            height: YohakuSpacing.hairline,
            thickness: YohakuSpacing.hairline,
            color: sheetColors.divider,
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                YohakuSpacing.pageHorizontal,
                YohakuSpacing.lg,
                YohakuSpacing.pageHorizontal,
                YohakuSpacing.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _FlatSegmentedToggle<ReadingCardPeriod>(
                          colors: sheetColors,
                          value: _period,
                          options: const <(ReadingCardPeriod, String)>[
                            (ReadingCardPeriod.monthly, '月度卡片'),
                            (ReadingCardPeriod.yearly, '年度卡片'),
                          ],
                          onChanged: (value) {
                            setState(() {
                              _period = value;
                              if (value == ReadingCardPeriod.monthly) {
                                final ref = _referenceNow;
                                final maxY = _maxYear;
                                final maxM = maxY > ref.year ? 12 : ref.month;
                                if (_year == maxY && _month > maxM) {
                                  _month = maxM;
                                }
                              }
                              _statusMessage = null;
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: YohakuSpacing.md),
                      Expanded(
                        child: _FlatSegmentedToggle<bool>(
                          colors: sheetColors,
                          value: isDarkCard,
                          options: const <(bool, String)>[
                            (false, '浅色纸张'),
                            (true, '深色墨黑'),
                          ],
                          onChanged: (value) {
                            setState(() {
                              _darkCard = value;
                              _statusMessage = null;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: YohakuSpacing.md),
                  _PeriodStepper(
                    colors: sheetColors,
                    label: _period == ReadingCardPeriod.monthly
                        ? '$_year年$_month月'
                        : '$_year年',
                    canPrev: _canGoPrev,
                    canNext: _canGoNext,
                    onPrev: () => _stepPeriod(-1),
                    onNext: () => _stepPeriod(1),
                  ),
                  const SizedBox(height: YohakuSpacing.lg),
                  RepaintBoundary(
                    key: _cardBoundaryKey,
                    child: _StationeryReadingCard(
                      colors: cardColors,
                      profile: profile,
                      period: _period,
                      year: _year,
                      month: _month,
                      summary: summary,
                      generatedAt: refNow,
                    ),
                  ),
                  if (_statusMessage != null) ...<Widget>[
                    const SizedBox(height: YohakuSpacing.md),
                    Text(
                      _statusMessage!,
                      textAlign: TextAlign.center,
                      style: YohakuTypography.caption(
                        _statusIsError
                            ? sheetColors.danger
                            : sheetColors.accent,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Divider(
            height: YohakuSpacing.hairline,
            thickness: YohakuSpacing.hairline,
            color: sheetColors.divider,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              YohakuSpacing.pageHorizontal,
              YohakuSpacing.md,
              YohakuSpacing.pageHorizontal,
              YohakuSpacing.lg,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: OutlinedButton(
                      onPressed: _exporting ? null : _saveToGallery,
                      child: Text(
                        _exporting ? '处理中…' : '保存到相册',
                        style: YohakuTypography.body(
                          sheetColors.primaryText,
                          size: 14.5,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: YohakuSpacing.md),
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: FilledButton(
                      onPressed: _exporting ? null : _shareCard,
                      child: Text(
                        _exporting ? '生成中…' : '分享卡片',
                        style: YohakuTypography.body(
                          Theme.of(context).colorScheme.onPrimary,
                          size: 14.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReadingCardSummary {
  const _ReadingCardSummary({
    required this.dailySeconds,
    required this.totalSeconds,
    required this.readingDays,
    required this.booksCount,
    required this.longestStreak,
    required this.avgDailySeconds,
    required this.topBooks,
  });

  final Map<String, int> dailySeconds;
  final int totalSeconds;
  final int readingDays;
  final int booksCount;
  final int longestStreak;
  final int avgDailySeconds;
  final List<_BookDurationEntry> topBooks;
}

class _BookDurationEntry {
  const _BookDurationEntry({required this.title, required this.seconds});

  final String title;
  final int seconds;
}

class _StationeryReadingCard extends StatelessWidget {
  const _StationeryReadingCard({
    required this.colors,
    required this.profile,
    required this.period,
    required this.year,
    required this.month,
    required this.summary,
    required this.generatedAt,
  });

  final YohakuColors colors;
  final UserProfile profile;
  final ReadingCardPeriod period;
  final int year;
  final int month;
  final _ReadingCardSummary summary;
  final DateTime generatedAt;

  @override
  Widget build(BuildContext context) {
    final periodBadge = period == ReadingCardPeriod.monthly
        ? '$year · ${month.toString().padLeft(2, '0')}'
        : '$year';
    final dateStamp =
        '${generatedAt.year.toString().padLeft(4, '0')}.'
        '${generatedAt.month.toString().padLeft(2, '0')}.'
        '${generatedAt.day.toString().padLeft(2, '0')}';

    final thirdMetricLabel = period == ReadingCardPeriod.yearly
        ? '最长连续'
        : '日均阅读';
    final thirdMetricValue = period == ReadingCardPeriod.yearly
        ? '${summary.longestStreak}'
        : _formatCardDuration(summary.avgDailySeconds);
    final thirdMetricUnit = period == ReadingCardPeriod.yearly ? '天' : null;

    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        border: Border.all(color: colors.divider, width: 1.0),
      ),
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Header: Avatar + Name/Bio + Period badge
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              YohakuUserAvatar(profile: profile, colors: colors, size: 44),
              const SizedBox(width: YohakuSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      profile.effectiveName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: YohakuTypography.bookTitle(
                        colors.primaryText,
                      ).copyWith(fontSize: 16.5, fontWeight: FontWeight.w600),
                    ),
                    if (profile.bio.trim().isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        profile.bio.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: YohakuTypography.caption(
                          colors.secondaryText,
                        ).copyWith(fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: YohakuSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border.all(
                    color: colors.divider,
                    width: YohakuSpacing.hairline,
                  ),
                  borderRadius: BorderRadius.circular(
                    YohakuSpacing.radiusSubtle,
                  ),
                ),
                child: Text(
                  periodBadge,
                  style: YohakuTypography.monoSmall(
                    colors.accent,
                    size: 12,
                  ).copyWith(fontWeight: FontWeight.w500, letterSpacing: 0.4),
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),
          Container(height: YohakuSpacing.hairline, color: colors.divider),
          const SizedBox(height: 18),

          // Hero Metric
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                period == ReadingCardPeriod.yearly ? '年度阅读时长' : '月度阅读时长',
                style: YohakuTypography.caption(colors.mutedText),
              ),
              const Spacer(),
              Text(
                period == ReadingCardPeriod.yearly
                    ? 'ANNUAL LOG'
                    : 'MONTHLY LOG',
                style: YohakuTypography.monoSmall(
                  colors.mutedText,
                  size: 10,
                ).copyWith(letterSpacing: 0.9),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _formatCardDuration(summary.totalSeconds),
            style: YohakuTypography.statNumber(colors.primaryText, size: 32),
          ),
          const SizedBox(height: 16),

          // 3-column typographic metrics
          Row(
            children: <Widget>[
              Expanded(
                child: _CardMetricColumn(
                  label: '阅读天数',
                  value: '${summary.readingDays}',
                  unit: '天',
                  colors: colors,
                ),
              ),
              Container(
                width: YohakuSpacing.hairline,
                height: 30,
                color: colors.divider,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 14),
                  child: _CardMetricColumn(
                    label: '阅读书目',
                    value: '${summary.booksCount}',
                    unit: '本',
                    colors: colors,
                  ),
                ),
              ),
              Container(
                width: YohakuSpacing.hairline,
                height: 30,
                color: colors.divider,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 14),
                  child: _CardMetricColumn(
                    label: thirdMetricLabel,
                    value: thirdMetricValue,
                    unit: thirdMetricUnit,
                    colors: colors,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),

          // Visual Section
          if (period == ReadingCardPeriod.yearly)
            _CompactYearlyHeatmapSection(
              year: year,
              dailySeconds: summary.dailySeconds,
              colors: colors,
              today: generatedAt,
            )
          else
            _MonthlyCalendarSection(
              year: year,
              month: month,
              dailySeconds: summary.dailySeconds,
              readingDays: summary.readingDays,
              colors: colors,
              today: generatedAt,
            ),

          const SizedBox(height: 20),
          Container(height: YohakuSpacing.hairline, color: colors.divider),
          const SizedBox(height: 14),

          // Top Books Section
          Row(
            children: <Widget>[
              Text('主要阅读书目', style: YohakuTypography.caption(colors.mutedText)),
              const Spacer(),
              if (summary.topBooks.isNotEmpty)
                Text(
                  'TOP ${summary.topBooks.length}',
                  style: YohakuTypography.monoSmall(
                    colors.mutedText,
                    size: 10,
                  ).copyWith(letterSpacing: 0.7),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (summary.topBooks.isEmpty)
            Text(
              period == ReadingCardPeriod.yearly ? '本年暂无阅读记录' : '本月暂无阅读记录',
              style: YohakuTypography.caption(colors.mutedText),
            )
          else
            _TopBooksList(books: summary.topBooks, colors: colors),

          const SizedBox(height: 18),
          Container(height: YohakuSpacing.hairline, color: colors.divider),
          const SizedBox(height: 12),

          // Footer
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                'Yohaku',
                style: TextStyle(
                  fontFamily: YohakuTypography.displayHandwritten,
                  fontFamilyFallback: YohakuTypography.cjkFallback,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                  letterSpacing: 0.3,
                  color: colors.primaryText,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '余白阅读',
                style: YohakuTypography.caption(
                  colors.mutedText,
                ).copyWith(fontSize: 11.5),
              ),
              const Spacer(),
              Text(
                dateStamp,
                style: YohakuTypography.monoSmall(colors.mutedText, size: 11),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CardMetricColumn extends StatelessWidget {
  const _CardMetricColumn({
    required this.label,
    required this.value,
    required this.colors,
    this.unit,
  });

  final String label;
  final String value;
  final String? unit;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: YohakuTypography.caption(
            colors.mutedText,
          ).copyWith(fontSize: 11.5),
        ),
        const SizedBox(height: 3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: YohakuTypography.statNumber(
                  colors.primaryText,
                  size: 17.5,
                ),
              ),
            ),
            if (unit != null) ...<Widget>[
              const SizedBox(width: 2),
              Text(
                unit!,
                style: YohakuTypography.caption(
                  colors.secondaryText,
                ).copyWith(fontSize: 11),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _CompactYearlyHeatmapSection extends StatelessWidget {
  const _CompactYearlyHeatmapSection({
    required this.year,
    required this.dailySeconds,
    required this.colors,
    required this.today,
  });

  final int year;
  final Map<String, int> dailySeconds;
  final YohakuColors colors;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final days = YohakuAnnualHeatmap.calendarDaysForYear(year);
    final jan1Offset = days.first.weekday - 1;
    final totalColumns = (jan1Offset + days.length - 1) ~/ 7 + 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text('年度阅读热力', style: YohakuTypography.caption(colors.mutedText)),
            const Spacer(),
            _CompactLegend(colors: colors),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final pitch = width / totalColumns;
            const monthHeaderHeight = 14.0;
            final gap = (pitch * 0.22).clamp(0.8, 1.8);
            final cellSize = math.max(1.5, pitch - gap);
            final height = monthHeaderHeight + 7 * pitch - gap;

            return SizedBox(
              width: width,
              height: height,
              child: CustomPaint(
                size: Size(width, height),
                painter: _CompactAnnualHeatmapPainter(
                  days: days,
                  jan1Offset: jan1Offset,
                  totalColumns: totalColumns,
                  dailySeconds: dailySeconds,
                  colors: colors,
                  today: DateTime(today.year, today.month, today.day),
                  monthHeaderHeight: monthHeaderHeight,
                  cellSize: cellSize,
                  pitch: pitch,
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _CompactAnnualHeatmapPainter extends CustomPainter {
  const _CompactAnnualHeatmapPainter({
    required this.days,
    required this.jan1Offset,
    required this.totalColumns,
    required this.dailySeconds,
    required this.colors,
    required this.today,
    required this.monthHeaderHeight,
    required this.cellSize,
    required this.pitch,
  });

  final List<DateTime> days;
  final int jan1Offset;
  final int totalColumns;
  final Map<String, int> dailySeconds;
  final YohakuColors colors;
  final DateTime today;
  final double monthHeaderHeight;
  final double cellSize;
  final double pitch;

  @override
  void paint(Canvas canvas, Size size) {
    final labelStyle = YohakuTypography.monoSmall(colors.mutedText, size: 8.5);
    final tp = TextPainter(textDirection: TextDirection.ltr);
    var lastLabelRight = -100.0;

    for (var i = 0; i < days.length; i++) {
      final d = days[i];
      if (d.day != 1) continue;
      final col = (jan1Offset + i) ~/ 7;
      final x = col * pitch;
      if (x < lastLabelRight + 4.0) continue;
      tp.text = TextSpan(text: '${d.month}', style: labelStyle);
      tp.layout();
      if (x + tp.width <= size.width + 2) {
        tp.paint(canvas, Offset(x, 0));
        lastLabelRight = x + tp.width;
      }
    }

    final fillPaint = Paint()..style = PaintingStyle.fill;
    final radius = Radius.circular((cellSize * 0.24).clamp(0.8, 1.8));
    final levels = colors.heatmapLevels;

    for (var i = 0; i < days.length; i++) {
      final slot = jan1Offset + i;
      final col = slot ~/ 7;
      final row = slot % 7;
      final rect = Rect.fromLTWH(
        col * pitch,
        monthHeaderHeight + row * pitch,
        cellSize,
        cellSize,
      );
      final key = formatCivilDate(days[i]);
      final seconds = dailySeconds[key] ?? 0;
      final level = YohakuAnnualHeatmap.levelForSeconds(seconds);
      final baseColor = levels[level.clamp(0, levels.length - 1)];
      final isFuture = days[i].isAfter(today);
      fillPaint.color = isFuture && level == 0
          ? baseColor.withValues(alpha: 0.45)
          : baseColor;
      canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), fillPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _CompactAnnualHeatmapPainter oldDelegate) =>
      oldDelegate.days != days ||
      oldDelegate.dailySeconds != dailySeconds ||
      oldDelegate.colors != colors ||
      oldDelegate.today != today ||
      oldDelegate.cellSize != cellSize ||
      oldDelegate.pitch != pitch;
}

class _MonthlyCalendarSection extends StatelessWidget {
  const _MonthlyCalendarSection({
    required this.year,
    required this.month,
    required this.dailySeconds,
    required this.readingDays,
    required this.colors,
    required this.today,
  });

  final int year;
  final int month;
  final Map<String, int> dailySeconds;
  final int readingDays;
  final YohakuColors colors;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final firstWeekdayOffset = DateTime(year, month, 1).weekday - 1;
    final rowCount = (firstWeekdayOffset + daysInMonth - 1) ~/ 7 + 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text('每日阅读分布', style: YohakuTypography.caption(colors.mutedText)),
            const Spacer(),
            Text(
              '$readingDays / $daysInMonth 天',
              style: YohakuTypography.monoSmall(colors.mutedText, size: 11),
            ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            const gap = 5.0;
            const headerHeight = 18.0;
            final cellWidth = (width - gap * 6) / 7;
            final cellHeight = (cellWidth * 0.72).clamp(24.0, 32.0);
            final height = headerHeight + rowCount * (cellHeight + gap) - gap;

            return SizedBox(
              width: width,
              height: height,
              child: CustomPaint(
                size: Size(width, height),
                painter: _MonthlyCalendarPainter(
                  year: year,
                  month: month,
                  daysInMonth: daysInMonth,
                  firstWeekdayOffset: firstWeekdayOffset,
                  dailySeconds: dailySeconds,
                  colors: colors,
                  today: DateTime(today.year, today.month, today.day),
                  headerHeight: headerHeight,
                  cellWidth: cellWidth,
                  cellHeight: cellHeight,
                  gap: gap,
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: _CompactLegend(colors: colors),
        ),
      ],
    );
  }
}

class _MonthlyCalendarPainter extends CustomPainter {
  const _MonthlyCalendarPainter({
    required this.year,
    required this.month,
    required this.daysInMonth,
    required this.firstWeekdayOffset,
    required this.dailySeconds,
    required this.colors,
    required this.today,
    required this.headerHeight,
    required this.cellWidth,
    required this.cellHeight,
    required this.gap,
  });

  final int year;
  final int month;
  final int daysInMonth;
  final int firstWeekdayOffset;
  final Map<String, int> dailySeconds;
  final YohakuColors colors;
  final DateTime today;
  final double headerHeight;
  final double cellWidth;
  final double cellHeight;
  final double gap;

  static const List<String> _weekdays = <String>[
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '日',
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final tp = TextPainter(textDirection: TextDirection.ltr);
    final weekdayStyle = YohakuTypography.caption(
      colors.mutedText,
    ).copyWith(fontSize: 10.5, height: 1.0);

    for (var col = 0; col < 7; col++) {
      tp.text = TextSpan(text: _weekdays[col], style: weekdayStyle);
      tp.layout();
      final x = col * (cellWidth + gap) + (cellWidth - tp.width) / 2;
      tp.paint(canvas, Offset(x, 1));
    }

    final fillPaint = Paint()..style = PaintingStyle.fill;
    final futureBorderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = colors.heatmapUnobservedBorder;
    final radius = const Radius.circular(3.5);
    final levels = colors.heatmapLevels;

    for (var day = 1; day <= daysInMonth; day++) {
      final date = DateTime(year, month, day);
      final slot = firstWeekdayOffset + (day - 1);
      final col = slot % 7;
      final row = slot ~/ 7;
      final rect = Rect.fromLTWH(
        col * (cellWidth + gap),
        headerHeight + row * (cellHeight + gap),
        cellWidth,
        cellHeight,
      );
      final rrect = RRect.fromRectAndRadius(rect, radius);

      final key = formatCivilDate(date);
      final seconds = dailySeconds[key] ?? 0;
      final level = YohakuAnnualHeatmap.levelForSeconds(seconds);
      final baseColor = levels[level.clamp(0, levels.length - 1)];
      final isFuture = date.isAfter(today);

      fillPaint.color = isFuture && level == 0
          ? baseColor.withValues(alpha: 0.45)
          : baseColor;
      canvas.drawRRect(rrect, fillPaint);

      if (isFuture && level == 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.deflate(0.4), radius),
          futureBorderPaint,
        );
      }

      final Color textColor;
      if (level == 0) {
        textColor = isFuture
            ? colors.mutedText.withValues(alpha: 0.65)
            : colors.mutedText;
      } else {
        textColor = baseColor.computeLuminance() > 0.32
            ? const Color(0xFF171819)
            : const Color(0xFFFAF9F6);
      }

      tp.text = TextSpan(
        text: '$day',
        style: YohakuTypography.monoSmall(
          textColor,
          size: 10.5,
        ).copyWith(fontWeight: level >= 3 ? FontWeight.w500 : FontWeight.w400),
      );
      tp.layout();
      tp.paint(
        canvas,
        Offset(
          rect.left + (rect.width - tp.width) / 2,
          rect.top + (rect.height - tp.height) / 2,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MonthlyCalendarPainter oldDelegate) =>
      oldDelegate.year != year ||
      oldDelegate.month != month ||
      oldDelegate.dailySeconds != dailySeconds ||
      oldDelegate.colors != colors ||
      oldDelegate.today != today ||
      oldDelegate.cellWidth != cellWidth;
}

class _CompactLegend extends StatelessWidget {
  const _CompactLegend({required this.colors});

  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    final style = YohakuTypography.caption(
      colors.mutedText,
    ).copyWith(fontSize: 10.5);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text('少', style: style),
        const SizedBox(width: 5),
        for (var i = 0; i < colors.heatmapLevels.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 2.5),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: colors.heatmapLevels[i],
              borderRadius: BorderRadius.circular(1.5),
            ),
          ),
        ],
        const SizedBox(width: 5),
        Text('多', style: style),
      ],
    );
  }
}

class _TopBooksList extends StatelessWidget {
  const _TopBooksList({required this.books, required this.colors});

  final List<_BookDurationEntry> books;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    final maxSeconds = books.first.seconds;
    return Column(
      children: <Widget>[
        for (var i = 0; i < books.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 9),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  SizedBox(
                    width: 22,
                    child: Text(
                      '0${i + 1}',
                      style: YohakuTypography.monoSmall(
                        colors.mutedText,
                        size: 11,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      books[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: YohakuTypography.body(
                        colors.primaryText,
                        size: 13.5,
                      ).copyWith(height: 1.25),
                    ),
                  ),
                  const SizedBox(width: YohakuSpacing.md),
                  Text(
                    _formatCardDuration(books[i].seconds),
                    style: YohakuTypography.monoSmall(
                      colors.secondaryText,
                      size: 11.5,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 22),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final ratio = maxSeconds > 0
                        ? (books[i].seconds / maxSeconds).clamp(0.06, 1.0)
                        : 0.0;
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        width: constraints.maxWidth * ratio,
                        height: 2,
                        color: i == 0
                            ? colors.accent
                            : colors.accent.withValues(alpha: 0.45),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _FlatSegmentedToggle<T> extends StatelessWidget {
  const _FlatSegmentedToggle({
    required this.colors,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final YohakuColors colors;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(YohakuSpacing.radiusSubtle);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(
          color: colors.divider,
          width: YohakuSpacing.hairline,
        ),
        borderRadius: radius,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Row(
          children: <Widget>[
            for (var i = 0; i < options.length; i++) ...<Widget>[
              if (i > 0)
                Container(
                  width: YohakuSpacing.hairline,
                  height: 32,
                  color: colors.divider,
                ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(options[i].$1),
                  child: Container(
                    height: 32,
                    alignment: Alignment.center,
                    color: options[i].$1 == value
                        ? colors.accentSoft
                        : Colors.transparent,
                    child: Text(
                      options[i].$2,
                      style: YohakuTypography.caption(
                        options[i].$1 == value
                            ? colors.accent
                            : colors.secondaryText,
                      ).copyWith(fontSize: 12.5),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PeriodStepper extends StatelessWidget {
  const _PeriodStepper({
    required this.colors,
    required this.label,
    required this.canPrev,
    required this.canNext,
    required this.onPrev,
    required this.onNext,
  });

  final YohakuColors colors;
  final String label;
  final bool canPrev;
  final bool canNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      decoration: BoxDecoration(
        border: Border.all(
          color: colors.divider,
          width: YohakuSpacing.hairline,
        ),
        borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
      ),
      child: Row(
        children: <Widget>[
          _StepperButton(
            icon: Icons.chevron_left,
            enabled: canPrev,
            colors: colors,
            onTap: onPrev,
          ),
          Expanded(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: YohakuTypography.monoSmall(
                colors.primaryText,
                size: 13.5,
              ).copyWith(fontWeight: FontWeight.w500),
            ),
          ),
          _StepperButton(
            icon: Icons.chevron_right,
            enabled: canNext,
            colors: colors,
            onTap: onNext,
          ),
        ],
      ),
    );
  }
}

class _StepperButton extends StatelessWidget {
  const _StepperButton({
    required this.icon,
    required this.enabled,
    required this.colors,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final YohakuColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: enabled ? onTap : null,
      child: SizedBox(
        width: 40,
        height: 36,
        child: Icon(
          icon,
          size: 18,
          color: enabled
              ? colors.primaryText
              : colors.mutedText.withValues(alpha: 0.4),
        ),
      ),
    );
  }
}

String _formatCardDuration(int totalSeconds) {
  if (totalSeconds <= 0) return '0m';
  if (totalSeconds < 60) return '${totalSeconds}s';
  final totalMinutes = totalSeconds ~/ 60;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours == 0) return '${minutes}m';
  if (minutes == 0) return '${hours}h';
  return '${hours}h ${minutes}m';
}
