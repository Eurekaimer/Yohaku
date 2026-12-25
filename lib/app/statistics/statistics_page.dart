import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../engine/catalog.dart';
import '../library/cover_grid.dart';
import 'reading_books.dart';
import 'reading_book_tile.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../profile/user_profile_store.dart';
import 'reading_session.dart';
import 'reading_session_store.dart';
import 'reading_summary_card.dart';
import 'yohaku_heatmap.dart';

/// Yohaku Reading Statistics & Annual Heatmap page.
///
/// Designed with a quiet Japanese stationery aesthetic: typography, generous
/// whitespace, and crisp 0.75px hairlines without stacked cards.
class YohakuStatisticsPage extends StatefulWidget {
  const YohakuStatisticsPage({
    super.key,
    required this.sessionStore,
    required this.books,
    required this.bookProgressOf,
    this.library,
    this.bookLastReadAt,
    this.profileStore,
    this.legacyTotalSeconds = 0,
    this.now,
  });

  final ReadingSessionStore sessionStore;
  final ReadingLibrary? library;
  final UserProfileStore? profileStore;
  final List<Novel> books;
  final int legacyTotalSeconds;
  final double Function(int bookId) bookProgressOf;
  final int Function(int bookId)? bookLastReadAt;
  final DateTime? now;

  @override
  State<YohakuStatisticsPage> createState() => _YohakuStatisticsPageState();
}

class _YohakuStatisticsPageState extends State<YohakuStatisticsPage> {
  static const String _customBookPrefix = 'custom:';

  late int _selectedYear;
  late String _selectedDate;

  DateTime get _referenceNow {
    final raw = widget.now ?? DateTime.now();
    return raw.isUtc ? raw.toLocal() : raw;
  }

  @override
  void initState() {
    super.initState();
    final today = _referenceNow;
    _selectedYear = today.year;
    _selectedDate = formatCivilDate(today);
    widget.sessionStore.addListener(_onStoreChanged);
  }

  @override
  void didUpdateWidget(covariant YohakuStatisticsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionStore != widget.sessionStore) {
      oldWidget.sessionStore.removeListener(_onStoreChanged);
      widget.sessionStore.addListener(_onStoreChanged);
    }
  }

  UserProfileStore? _fallbackProfileStore;
  UserProfileStore get _effectiveProfileStore =>
      widget.profileStore ??
      (_fallbackProfileStore ??= UserProfileStore.inMemory());

  @override
  void dispose() {
    widget.sessionStore.removeListener(_onStoreChanged);
    _fallbackProfileStore?.dispose();
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  void _switchYear(int year) {
    if (year == _selectedYear) return;
    final today = _referenceNow;
    String nextDate;
    if (year == today.year) {
      nextDate = formatCivilDate(today);
    } else {
      final yearDaily = widget.sessionStore.dailySeconds(year: year);
      if (yearDaily.isNotEmpty) {
        final keys = yearDaily.keys.toList()..sort();
        nextDate = keys.last;
      } else {
        nextDate = formatCivilDate(DateTime(year, 12, 31));
      }
    }
    setState(() {
      _selectedYear = year;
      _selectedDate = nextDate;
    });
  }

  String _resolveBookTitle(String bookId) {
    for (final book in widget.books) {
      if (book.id.toString() == bookId) return book.title;
    }
    final id = int.tryParse(bookId);
    if (id != null) {
      final cached = widget.library?.state.cachedNovel(id);
      if (cached != null) return cached.title;
    }
    if (bookId.startsWith(_customBookPrefix)) {
      final title = bookId.substring(_customBookPrefix.length).trim();
      if (title.isNotEmpty) return title;
    }
    return '书籍 #$bookId';
  }

  Future<void> _openSessionEditor({
    ReadingSession? existing,
    String? initialDateKey,
  }) async {
    final result = await showModalBottomSheet<ReadingSession>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _SessionEditorSheet(
        books: widget.books,
        existing: existing,
        initialDateKey: initialDateKey ?? _selectedDate,
        referenceNow: _referenceNow,
        customBookPrefix: _customBookPrefix,
      ),
    );
    if (result == null) return;

    if (existing == null) {
      await widget.sessionStore.addSession(result);
    } else {
      await widget.sessionStore.updateSession(result);
    }

    if (!mounted) return;
    setState(() {
      _selectedYear = result.startedAt.year;
      _selectedDate = formatCivilDate(result.startedAt);
    });
  }

  Future<void> _confirmDeleteSession(ReadingSession session) async {
    final colors = YohakuColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          '删除这条阅读记录？',
          style: YohakuTypography.body(colors.primaryText, size: 16),
        ),
        content: Text(
          '${_resolveBookTitle(session.bookId)} · ${_formatDuration(session.durationSeconds)}',
          style: YohakuTypography.caption(colors.secondaryText),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(foregroundColor: colors.danger),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.sessionStore.deleteSession(session.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    final store = widget.sessionStore;
    final refNow = _referenceNow;

    final yearDaily = store.dailySeconds(year: _selectedYear);
    final selectedYearSeconds = yearDaily.values.fold<int>(
      0,
      (sum, seconds) => sum + seconds,
    );
    final todaySec = store.todaySeconds(now: refNow);
    final weekSec = store.weekSeconds(now: refNow);
    final monthSec = store.monthSeconds(now: refNow);
    final totalSec = store.totalSeconds;
    final readingDays = store.readingDaysCount;
    final curStreak = store.currentStreak(now: refNow);
    final maxStreak = store.longestStreak();
    final books = readingBooks(
      books: widget.books,
      store: store,
      history: widget.library?.state,
      progressOf: widget.bookProgressOf,
      lastReadAt: widget.bookLastReadAt,
    );
    final readingCount = books.values
        .where((b) => b.status == BookReadingStatus.reading)
        .length;
    final completedCount = books.values
        .where((b) => b.status == BookReadingStatus.completed)
        .length;
    final completed = booksForPeriod(
      books,
      formatCivilDate(refNow).substring(0, 8),
      includeReading: false,
    ).completed;
    final unattributedLegacy = store.legacyUnattributedSeconds(
      widget.legacyTotalSeconds,
    );

    final years = store.availableYears(now: refNow);
    final maxYear = years.first > refNow.year ? years.first : refNow.year;
    final minYear = years.last < _selectedYear ? years.last : _selectedYear;
    final canGoNextYear = _selectedYear < maxYear;
    final canGoPrevYear = _selectedYear > minYear || _selectedYear > 2000;

    final byBook = <String, List<ReadingSession>>{};
    final latest = <String, DateTime>{};
    for (final session in store.sessionsForDay(_selectedDate).reversed) {
      final book = session.bookId;
      (byBook[book] ??= []).add(session);
      final end = latest[book];
      if (end == null || session.endedAt.isAfter(end)) {
        latest[book] = session.endedAt;
      }
    }
    final groups = byBook.values.toList()
      ..sort(
        (a, b) => latest[b.first.bookId]!.compareTo(latest[a.first.bookId]!),
      );
    final selectedDaySeconds = yearDaily[_selectedDate] ?? 0;

    return ColoredBox(
      color: colors.background,
      child: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            YohakuSpacing.pageHorizontal,
            YohakuSpacing.lg,
            YohakuSpacing.pageHorizontal,
            YohakuSpacing.xxl * 2,
          ),
          children: <Widget>[
            // Top bar: Kalam handwritten title + quiet `+ 记录` action.
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Statistics',
                    style: YohakuTypography.pageTitleEn(colors.primaryText),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    final parsedMonth = int.tryParse(
                      _selectedDate.length >= 7
                          ? _selectedDate.substring(5, 7)
                          : '',
                    );
                    showYohakuReadingCardExportSheet(
                      context: context,
                      sessionStore: widget.sessionStore,
                      profileStore: _effectiveProfileStore,
                      library: widget.library,
                      books: widget.books,
                      bookProgressOf: widget.bookProgressOf,
                      bookLastReadAt: widget.bookLastReadAt,
                      now: widget.now,
                      initialYear: _selectedYear,
                      initialMonth: parsedMonth ?? _referenceNow.month,
                    );
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: colors.secondaryText,
                    padding: const EdgeInsets.symmetric(
                      horizontal: YohakuSpacing.sm,
                      vertical: YohakuSpacing.xs,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    '导出卡片',
                    style: YohakuTypography.body(
                      colors.secondaryText,
                      size: 14,
                    ),
                  ),
                ),
                const SizedBox(width: YohakuSpacing.xs),
                TextButton(
                  onPressed: () =>
                      _openSessionEditor(initialDateKey: _selectedDate),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.accent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: YohakuSpacing.sm,
                      vertical: YohakuSpacing.xs,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    '+ 记录',
                    style: YohakuTypography.body(colors.accent, size: 14.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.xl),

            // Primary summary figure (no card).
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Text(
                  '$_selectedYear',
                  style: YohakuTypography.monoSmall(
                    colors.secondaryText,
                    size: 12.5,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '年阅读时长',
                  style: YohakuTypography.caption(colors.secondaryText),
                ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Text(
                  _formatDuration(selectedYearSeconds),
                  style: YohakuTypography.statNumber(
                    colors.primaryText,
                    size: 32,
                  ),
                ),
                const SizedBox(width: YohakuSpacing.md),
                Text('累计 ', style: YohakuTypography.caption(colors.mutedText)),
                Text(
                  _formatDuration(totalSec),
                  style: YohakuTypography.monoSmall(
                    colors.secondaryText,
                    size: 13,
                  ),
                ),
              ],
            ),

            const SizedBox(height: YohakuSpacing.xl),
            Divider(
              height: YohakuSpacing.hairline,
              thickness: YohakuSpacing.hairline,
              color: colors.divider,
            ),
            const SizedBox(height: YohakuSpacing.lg),

            // Typographic metric grid — Row 1: 今日 / 本周 / 本月 / 累计.
            Row(
              children: <Widget>[
                Expanded(
                  child: _MetricCell(
                    label: '今日',
                    value: _formatDuration(todaySec),
                    colors: colors,
                  ),
                ),
                Expanded(
                  child: _MetricCell(
                    label: '本周',
                    value: _formatDuration(weekSec),
                    colors: colors,
                  ),
                ),
                Expanded(
                  child: _MetricCell(
                    label: '本月',
                    value: _formatDuration(monthSec),
                    colors: colors,
                  ),
                ),
                Expanded(
                  child: _MetricCell(
                    label: '累计',
                    value: _formatDuration(totalSec),
                    colors: colors,
                  ),
                ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.lg),

            // Typographic metric grid — Row 2: 书籍 / 天数 / 连续.
            Row(
              children: <Widget>[
                Expanded(
                  child: _MetricCell(
                    label: '在读 / 读完',
                    value: '$readingCount / $completedCount',
                    colors: colors,
                  ),
                ),
                Expanded(
                  child: _MetricCell(
                    label: '阅读天数',
                    value: '$readingDays',
                    unit: '天',
                    colors: colors,
                  ),
                ),
                Expanded(
                  child: _MetricCell(
                    label: '连续 / 最长',
                    value: '$curStreak / $maxStreak',
                    unit: '天',
                    colors: colors,
                  ),
                ),
              ],
            ),

            if (unattributedLegacy > 0) ...<Widget>[
              const SizedBox(height: YohakuSpacing.md),
              Text.rich(
                TextSpan(
                  style: YohakuTypography.caption(colors.mutedText),
                  children: <InlineSpan>[
                    const TextSpan(text: '另含旧版累计阅读 '),
                    TextSpan(
                      text: _formatDuration(unattributedLegacy),
                      style: YohakuTypography.monoSmall(
                        colors.secondaryText,
                        size: 12,
                      ),
                    ),
                    const TextSpan(text: '（无分日明细，未折算至热力图）'),
                  ],
                ),
              ),
            ],

            const SizedBox(height: YohakuSpacing.xl),
            Divider(
              height: YohakuSpacing.hairline,
              thickness: YohakuSpacing.hairline,
              color: colors.divider,
            ),
            const SizedBox(height: YohakuSpacing.lg),

            Row(
              children: [
                Text(
                  '本月读完',
                  style: YohakuTypography.caption(colors.secondaryText),
                ),
                const Spacer(),
                Text(
                  '${completed.length} 本',
                  style: YohakuTypography.monoSmall(colors.accent),
                ),
              ],
            ),
            if (completed.isNotEmpty) ...[
              const SizedBox(height: YohakuSpacing.md),
              YohakuCoverGrid(
                itemCount: completed.length,
                itemBuilder: (context, index) {
                  final book = completed[index];
                  return ReadingBookTile(
                    book: book,
                    store: store,
                    library: widget.library,
                    colors: colors,
                    caption: book.completedDate!
                        .substring(5)
                        .replaceAll('-', '.'),
                  );
                },
              ),
            ],
            const SizedBox(height: YohakuSpacing.xl),
            Divider(height: YohakuSpacing.hairline, color: colors.divider),
            const SizedBox(height: YohakuSpacing.lg),

            // Heatmap header with year switcher (`< 2026 >`).
            Row(
              children: <Widget>[
                Text(
                  '年度热力图',
                  style: YohakuTypography.caption(colors.secondaryText),
                ),
                const Spacer(),
                _YearSwitcher(
                  year: _selectedYear,
                  canGoPrev: canGoPrevYear,
                  canGoNext: canGoNextYear,
                  onPrev: () => _switchYear(_selectedYear - 1),
                  onNext: () => _switchYear(_selectedYear + 1),
                  colors: colors,
                ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.md),

            // Annual heatmap.
            YohakuAnnualHeatmap(
              year: _selectedYear,
              dailySeconds: yearDaily,
              selectedDate: _selectedDate,
              today: refNow,
              onSelectDate: (dateKey) {
                setState(() {
                  _selectedDate = dateKey;
                });
              },
            ),

            const SizedBox(height: YohakuSpacing.xl),
            Divider(
              height: YohakuSpacing.hairline,
              thickness: YohakuSpacing.hairline,
              color: colors.divider,
            ),
            const SizedBox(height: YohakuSpacing.lg),

            // Selected day header.
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: <Widget>[
                      Text(
                        _selectedDate,
                        style: YohakuTypography.monoSmall(
                          colors.primaryText,
                          size: 15,
                        ).copyWith(fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(width: YohakuSpacing.sm),
                      Text(
                        _weekdayLabelForKey(_selectedDate),
                        style: YohakuTypography.caption(colors.mutedText),
                      ),
                      const SizedBox(width: YohakuSpacing.md),
                      Text(
                        _formatDuration(selectedDaySeconds),
                        style: YohakuTypography.monoSmall(
                          colors.accent,
                          size: 13.5,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      _openSessionEditor(initialDateKey: _selectedDate),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.accent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: YohakuSpacing.xs,
                      vertical: YohakuSpacing.xs,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    '+ 在此日补录',
                    style: YohakuTypography.caption(colors.accent),
                  ),
                ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.md),

            // Selected day session list.
            if (groups.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: YohakuSpacing.xl),
                child: Text(
                  '这一天还没有阅读记录',
                  style: YohakuTypography.body(colors.mutedText, size: 14),
                ),
              )
            else
              for (final (i, periods) in groups.indexed) ...<Widget>[
                if (i > 0)
                  Divider(
                    height: YohakuSpacing.hairline,
                    thickness: YohakuSpacing.hairline,
                    color: colors.divider,
                  ),
                _BookPeriods(
                  key: ValueKey((_selectedDate, periods.first.bookId)),
                  periods: periods,
                  day: _selectedDate,
                  title: _resolveBookTitle(periods.first.bookId),
                  colors: colors,
                  edit: (session) => _openSessionEditor(existing: session),
                  delete: _confirmDeleteSession,
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _MetricCell extends StatelessWidget {
  const _MetricCell({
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
        Text(label, style: YohakuTypography.caption(colors.secondaryText)),
        const SizedBox(height: 4),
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
                  size: 18,
                ),
              ),
            ),
            if (unit != null) ...<Widget>[
              const SizedBox(width: 3),
              Text(unit!, style: YohakuTypography.caption(colors.mutedText)),
            ],
          ],
        ),
      ],
    );
  }
}

class _YearSwitcher extends StatelessWidget {
  const _YearSwitcher({
    required this.year,
    required this.canGoPrev,
    required this.canGoNext,
    required this.onPrev,
    required this.onNext,
    required this.colors,
  });

  final int year;
  final bool canGoPrev;
  final bool canGoNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          onPressed: canGoPrev ? onPrev : null,
          icon: const Icon(Icons.chevron_left, size: 18),
          tooltip: '上一年',
          color: colors.primaryText,
          disabledColor: colors.divider,
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            '$year',
            style: YohakuTypography.monoSmall(
              colors.primaryText,
              size: 14,
            ).copyWith(fontWeight: FontWeight.w500),
          ),
        ),
        IconButton(
          onPressed: canGoNext ? onNext : null,
          icon: const Icon(Icons.chevron_right, size: 18),
          tooltip: '下一年',
          color: colors.primaryText,
          disabledColor: colors.divider,
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        ),
      ],
    );
  }
}

class _BookPeriods extends StatefulWidget {
  const _BookPeriods({
    super.key,
    required this.periods,
    required this.day,
    required this.title,
    required this.colors,
    required this.edit,
    required this.delete,
  });

  final List<ReadingSession> periods;
  final String day;
  final String title;
  final YohakuColors colors;
  final ValueChanged<ReadingSession> edit;
  final ValueChanged<ReadingSession> delete;

  @override
  State<_BookPeriods> createState() => _BookPeriodsState();
}

class _BookPeriodsState extends State<_BookPeriods> {
  bool expanded = false;

  Widget periodRow(ReadingSession session, {String? title}) => _SessionRow(
    session: session,
    selectedDateKey: widget.day,
    bookTitle: title,
    colors: widget.colors,
    onEdit: () => widget.edit(session),
    onDelete: () => widget.delete(session),
  );

  @override
  Widget build(BuildContext context) {
    final periods = widget.periods;
    if (periods.length == 1) {
      return periodRow(periods.single, title: widget.title);
    }
    final colors = widget.colors;
    final total = periods.fold<int>(
      0,
      (sum, period) =>
          sum + (period.splitDurationByCivilDay()[widget.day] ?? 0),
    );
    final ranges = periods
        .map((s) => _formatTimeRange(s.startedAt, s.endedAt, widget.day))
        .join(' · ');
    return Column(
      children: [
        Semantics(
          expanded: expanded,
          child: InkWell(
            onTap: () => setState(() => expanded = !expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: YohakuSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: YohakuTypography.body(
                            colors.primaryText,
                            size: 15,
                          ),
                        ),
                      ),
                      _PeriodBadge(
                        label: '${periods.length} 个时段',
                        colors: colors,
                      ),
                      const SizedBox(width: YohakuSpacing.sm),
                      Text(
                        _formatDuration(total),
                        style: YohakuTypography.monoSmall(
                          colors.primaryText,
                          size: 13,
                        ),
                      ),
                      Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                        color: colors.secondaryText,
                        size: 20,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    ranges,
                    style: YohakuTypography.monoSmall(
                      colors.secondaryText,
                      size: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (expanded)
          for (final period in periods) ...[
            Divider(height: YohakuSpacing.hairline, color: colors.divider),
            periodRow(period),
          ],
      ],
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({
    required this.session,
    required this.selectedDateKey,
    required this.bookTitle,
    required this.colors,
    required this.onEdit,
    required this.onDelete,
  });

  final ReadingSession session;
  final String selectedDateKey;
  final String? bookTitle;
  final YohakuColors colors;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final split = session.splitDurationByCivilDay();
    final spansMultipleDays = split.length > 1;
    final dayPortionSeconds = split[selectedDateKey] ?? session.durationSeconds;

    final timeRange = _formatTimeRange(
      session.startedAt,
      session.endedAt,
      selectedDateKey,
    );
    final durationLabel = spansMultipleDays
        ? '${_formatDuration(dayPortionSeconds)} / 共 ${_formatDuration(session.durationSeconds)}'
        : _formatDuration(session.durationSeconds);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: YohakuSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    if (bookTitle case final title?)
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: YohakuTypography.body(
                            colors.primaryText,
                            size: 15,
                          ).copyWith(fontWeight: FontWeight.w500),
                        ),
                      ),
                    if (bookTitle != null)
                      const SizedBox(width: YohakuSpacing.sm),
                    _PeriodBadge(
                      label: switch (session.source) {
                        ReadingSessionSource.automatic => '自动',
                        ReadingSessionSource.manual => '手动',
                        ReadingSessionSource.imported => '导入',
                        ReadingSessionSource.legacy => '旧版',
                      },
                      colors: colors,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: YohakuSpacing.md,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      timeRange,
                      style: YohakuTypography.monoSmall(
                        colors.secondaryText,
                        size: 12,
                      ),
                    ),
                    Text(
                      durationLabel,
                      style: YohakuTypography.monoSmall(
                        colors.primaryText,
                        size: 12,
                      ),
                    ),
                    if (session.progressBefore != null ||
                        session.progressAfter != null)
                      Text(
                        _formatProgressSpan(
                          session.progressBefore,
                          session.progressAfter,
                        ),
                        style: YohakuTypography.monoSmall(
                          colors.mutedText,
                          size: 11.5,
                        ),
                      ),
                  ],
                ),
                if (session.note != null &&
                    session.note!.trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    session.note!.trim(),
                    style: YohakuTypography.caption(colors.secondaryText),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: YohakuSpacing.sm),
          IconButton(
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 17),
            tooltip: '编辑',
            color: colors.secondaryText,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
          IconButton(
            onPressed: onDelete,
            icon: const Icon(Icons.delete_outline, size: 17),
            tooltip: '删除',
            color: colors.mutedText,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
        ],
      ),
    );
  }
}

class _PeriodBadge extends StatelessWidget {
  const _PeriodBadge({required this.label, required this.colors});

  final String label;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(
          color: colors.divider,
          width: YohakuSpacing.hairline,
        ),
        borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
      ),
      child: Text(
        label,
        style: YohakuTypography.caption(
          colors.mutedText,
        ).copyWith(fontSize: 10.5, height: 1.2),
      ),
    );
  }
}

class _SessionEditorSheet extends StatefulWidget {
  const _SessionEditorSheet({
    required this.books,
    required this.initialDateKey,
    required this.referenceNow,
    required this.customBookPrefix,
    this.existing,
  });

  final List<Novel> books;
  final ReadingSession? existing;
  final String initialDateKey;
  final DateTime referenceNow;
  final String customBookPrefix;

  @override
  State<_SessionEditorSheet> createState() => _SessionEditorSheetState();
}

class _SessionEditorSheetState extends State<_SessionEditorSheet> {
  static const List<int> _quickDurationsMinutes = <int>[15, 30, 45, 60, 90];

  late bool _useCustomBook;
  String? _selectedBookId;
  late TextEditingController _customBookController;
  late DateTime _date;
  late TimeOfDay _startTime;
  late TextEditingController _hoursController;
  late TextEditingController _minutesController;
  late TextEditingController _progressBeforeController;
  late TextEditingController _progressAfterController;
  late TextEditingController _noteController;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final bookIds = <String>{for (final b in widget.books) b.id.toString()};

    if (existing != null) {
      if (bookIds.contains(existing.bookId)) {
        _useCustomBook = false;
        _selectedBookId = existing.bookId;
        _customBookController = TextEditingController();
      } else {
        _useCustomBook = true;
        _selectedBookId = widget.books.isNotEmpty
            ? widget.books.first.id.toString()
            : null;
        final display = existing.bookId.startsWith(widget.customBookPrefix)
            ? existing.bookId.substring(widget.customBookPrefix.length)
            : existing.bookId;
        _customBookController = TextEditingController(text: display);
      }

      _date = DateTime(
        existing.startedAt.year,
        existing.startedAt.month,
        existing.startedAt.day,
      );
      _startTime = TimeOfDay(
        hour: existing.startedAt.hour,
        minute: existing.startedAt.minute,
      );
      final totalMinutes = (existing.durationSeconds / 60).round().clamp(
        1,
        1440,
      );
      _hoursController = TextEditingController(text: '${totalMinutes ~/ 60}');
      _minutesController = TextEditingController(text: '${totalMinutes % 60}');
      _progressBeforeController = TextEditingController(
        text: existing.progressBefore == null
            ? ''
            : (existing.progressBefore! * 100).round().toString(),
      );
      _progressAfterController = TextEditingController(
        text: existing.progressAfter == null
            ? ''
            : (existing.progressAfter! * 100).round().toString(),
      );
      _noteController = TextEditingController(text: existing.note ?? '');
    } else {
      _useCustomBook = widget.books.isEmpty;
      _selectedBookId = widget.books.isNotEmpty
          ? widget.books.first.id.toString()
          : null;
      _customBookController = TextEditingController();
      _date = _parseCivilDateOrFallback(
        widget.initialDateKey,
        widget.referenceNow,
      );
      final now = widget.referenceNow;
      _startTime = TimeOfDay(hour: now.hour, minute: now.minute);
      _hoursController = TextEditingController(text: '0');
      _minutesController = TextEditingController(text: '30');
      _progressBeforeController = TextEditingController();
      _progressAfterController = TextEditingController();
      _noteController = TextEditingController();
    }
  }

  @override
  void dispose() {
    _customBookController.dispose();
    _hoursController.dispose();
    _minutesController.dispose();
    _progressBeforeController.dispose();
    _progressAfterController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  int get _durationMinutes {
    final h = int.tryParse(_hoursController.text.trim()) ?? 0;
    final m = int.tryParse(_minutesController.text.trim()) ?? 0;
    return h * 60 + m;
  }

  DateTime get _computedStart => DateTime(
    _date.year,
    _date.month,
    _date.day,
    _startTime.hour,
    _startTime.minute,
  );

  DateTime get _computedEnd =>
      _computedStart.add(Duration(minutes: _durationMinutes.clamp(0, 1440)));

  void _applyQuickMinutes(int minutes) {
    setState(() {
      _hoursController.text = '${minutes ~/ 60}';
      _minutesController.text = '${minutes % 60}';
      _validationError = null;
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000, 1, 1),
      lastDate: DateTime(widget.referenceNow.year + 1, 12, 31),
    );
    if (picked != null) {
      setState(() {
        _date = DateTime(picked.year, picked.month, picked.day);
      });
    }
  }

  Future<void> _pickStartTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _startTime,
    );
    if (picked != null) {
      setState(() {
        _startTime = picked;
      });
    }
  }

  void _save() {
    final String bookId;
    if (_useCustomBook) {
      final raw = _customBookController.text.trim();
      if (raw.isEmpty) {
        setState(() => _validationError = '请输入书名或书籍标识');
        return;
      }
      bookId = raw.startsWith(widget.customBookPrefix)
          ? raw
          : '${widget.customBookPrefix}$raw';
    } else {
      final selected = _selectedBookId;
      if (selected == null || selected.isEmpty) {
        setState(() => _validationError = '请选择一本书籍');
        return;
      }
      bookId = selected;
    }

    final totalMinutes = _durationMinutes;
    if (totalMinutes <= 0 || totalMinutes > 1440) {
      setState(() => _validationError = '阅读时长需在 1 分钟至 24 小时之间');
      return;
    }

    final beforeText = _progressBeforeController.text.trim();
    final afterText = _progressAfterController.text.trim();
    double? progressBefore;
    double? progressAfter;
    if (beforeText.isNotEmpty) {
      final parsed = double.tryParse(beforeText);
      if (parsed == null || parsed < 0 || parsed > 100) {
        setState(() => _validationError = '起始进度需为 0–100 之间的数字');
        return;
      }
      progressBefore = (parsed / 100).clamp(0.0, 1.0);
    }
    if (afterText.isNotEmpty) {
      final parsed = double.tryParse(afterText);
      if (parsed == null || parsed < 0 || parsed > 100) {
        setState(() => _validationError = '结束进度需为 0–100 之间的数字');
        return;
      }
      progressAfter = (parsed / 100).clamp(0.0, 1.0);
    }

    final startedAt = _computedStart;
    final endedAt = startedAt.add(Duration(minutes: totalMinutes));
    final now = DateTime.now();
    final noteText = _noteController.text.trim();
    final existing = widget.existing;

    final session = ReadingSession(
      id: existing?.id ?? ReadingSessionStore.generateSessionId(),
      bookId: bookId,
      startedAt: startedAt,
      endedAt: endedAt,
      durationSeconds: totalMinutes * 60,
      progressBefore: progressBefore,
      progressAfter: progressAfter,
      source: existing?.source ?? ReadingSessionSource.manual,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
      timezoneOffsetMinutes: startedAt.timeZoneOffset.inMinutes,
      note: noteText.isEmpty ? null : noteText,
    );

    Navigator.of(context).pop(session);
  }

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final isEdit = widget.existing != null;
    final start = _computedStart;
    final end = _computedEnd;
    final crossesMidnight =
        formatCivilDate(start) != formatCivilDate(end) && _durationMinutes > 0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        YohakuSpacing.pageHorizontal,
        YohakuSpacing.md,
        YohakuSpacing.pageHorizontal,
        bottomInset + YohakuSpacing.xl,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 32,
                height: 3,
                decoration: BoxDecoration(
                  color: colors.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: YohakuSpacing.lg),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    isEdit ? '编辑阅读记录' : '手动记录阅读',
                    style: YohakuTypography.body(
                      colors.primaryText,
                      size: 17,
                    ).copyWith(fontWeight: FontWeight.w500),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    '取消',
                    style: YohakuTypography.caption(colors.secondaryText),
                  ),
                ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.lg),

            // Book selection: library book or custom title.
            Row(
              children: <Widget>[
                Text(
                  '书籍',
                  style: YohakuTypography.caption(colors.secondaryText),
                ),
                const Spacer(),
                if (widget.books.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _useCustomBook = !_useCustomBook;
                        _validationError = null;
                      });
                    },
                    child: Text(
                      _useCustomBook ? '从书架选择' : '输入自定义书名',
                      style: YohakuTypography.caption(colors.accent),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.xs),
            if (_useCustomBook)
              TextField(
                controller: _customBookController,
                style: YohakuTypography.body(colors.primaryText, size: 15),
                decoration: const InputDecoration(hintText: '例如：雪国 / 纸质书名'),
                onChanged: (_) {
                  if (_validationError != null) {
                    setState(() => _validationError = null);
                  }
                },
              )
            else
              DropdownButtonFormField<String>(
                initialValue: _selectedBookId,
                isExpanded: true,
                decoration: const InputDecoration(),
                style: YohakuTypography.body(colors.primaryText, size: 15),
                dropdownColor: colors.surface,
                items: <DropdownMenuItem<String>>[
                  for (final book in widget.books)
                    DropdownMenuItem<String>(
                      value: book.id.toString(),
                      child: Text(
                        book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  setState(() {
                    _selectedBookId = value;
                    _validationError = null;
                  });
                },
              ),

            const SizedBox(height: YohakuSpacing.lg),

            // Date and start time pickers.
            Row(
              children: <Widget>[
                Expanded(
                  child: _PickerField(
                    label: '日期',
                    value: formatCivilDate(_date),
                    onTap: _pickDate,
                    colors: colors,
                  ),
                ),
                const SizedBox(width: YohakuSpacing.lg),
                Expanded(
                  child: _PickerField(
                    label: '开始时间',
                    value: _formatHm(_startTime.hour, _startTime.minute),
                    onTap: _pickStartTime,
                    colors: colors,
                  ),
                ),
              ],
            ),

            const SizedBox(height: YohakuSpacing.lg),

            // Duration presets & hours/minutes inputs.
            Text('阅读时长', style: YohakuTypography.caption(colors.secondaryText)),
            const SizedBox(height: YohakuSpacing.sm),
            Wrap(
              spacing: YohakuSpacing.sm,
              runSpacing: YohakuSpacing.xs,
              children: <Widget>[
                for (final preset in _quickDurationsMinutes)
                  _DurationChip(
                    label: '${preset}m',
                    selected: _durationMinutes == preset,
                    onTap: () => _applyQuickMinutes(preset),
                    colors: colors,
                  ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.md),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _hoursController,
                    keyboardType: TextInputType.number,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(2),
                    ],
                    style: YohakuTypography.monoSmall(
                      colors.primaryText,
                      size: 15,
                    ),
                    decoration: InputDecoration(
                      suffixText: '小时',
                      suffixStyle: YohakuTypography.caption(colors.mutedText),
                    ),
                    onChanged: (_) => setState(() => _validationError = null),
                  ),
                ),
                const SizedBox(width: YohakuSpacing.lg),
                Expanded(
                  child: TextField(
                    controller: _minutesController,
                    keyboardType: TextInputType.number,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    style: YohakuTypography.monoSmall(
                      colors.primaryText,
                      size: 15,
                    ),
                    decoration: InputDecoration(
                      suffixText: '分钟',
                      suffixStyle: YohakuTypography.caption(colors.mutedText),
                    ),
                    onChanged: (_) => setState(() => _validationError = null),
                  ),
                ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.sm),
            Text(
              _durationMinutes > 0
                  ? '结束时间：${crossesMidnight ? '次日 ' : ''}${_formatHm(end.hour, end.minute)}'
                  : '请输入有效时长',
              style: YohakuTypography.monoSmall(
                crossesMidnight ? colors.accent : colors.mutedText,
                size: 12,
              ),
            ),

            const SizedBox(height: YohakuSpacing.lg),

            // Optional reading progress before / after.
            Text(
              '阅读进度（可选，%）',
              style: YohakuTypography.caption(colors.secondaryText),
            ),
            const SizedBox(height: YohakuSpacing.xs),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _progressBeforeController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: YohakuTypography.monoSmall(
                      colors.primaryText,
                      size: 14,
                    ),
                    decoration: const InputDecoration(hintText: '起始 %'),
                    onChanged: (_) {
                      if (_validationError != null) {
                        setState(() => _validationError = null);
                      }
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: YohakuSpacing.md,
                  ),
                  child: Text(
                    '→',
                    style: YohakuTypography.monoSmall(
                      colors.mutedText,
                      size: 14,
                    ),
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _progressAfterController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: YohakuTypography.monoSmall(
                      colors.primaryText,
                      size: 14,
                    ),
                    decoration: const InputDecoration(hintText: '结束 %'),
                    onChanged: (_) {
                      if (_validationError != null) {
                        setState(() => _validationError = null);
                      }
                    },
                  ),
                ),
              ],
            ),

            const SizedBox(height: YohakuSpacing.lg),

            // Optional note.
            Text(
              '备注（可选）',
              style: YohakuTypography.caption(colors.secondaryText),
            ),
            const SizedBox(height: YohakuSpacing.xs),
            TextField(
              controller: _noteController,
              maxLines: 2,
              minLines: 1,
              style: YohakuTypography.body(colors.primaryText, size: 14.5),
              decoration: const InputDecoration(hintText: '随记一句话或阅读场景'),
            ),

            if (_validationError != null) ...<Widget>[
              const SizedBox(height: YohakuSpacing.md),
              Text(
                _validationError!,
                style: YohakuTypography.caption(colors.danger),
              ),
            ],

            const SizedBox(height: YohakuSpacing.xl),
            FilledButton(
              onPressed: _save,
              child: Text(isEdit ? '保存修改' : '保存记录'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PickerField extends StatelessWidget {
  const _PickerField({
    required this.label,
    required this.value,
    required this.onTap,
    required this.colors,
  });

  final String label;
  final String value;
  final VoidCallback onTap;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.divider, width: 1)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(label, style: YohakuTypography.caption(colors.secondaryText)),
            const SizedBox(height: 6),
            Text(
              value,
              style: YohakuTypography.monoSmall(colors.primaryText, size: 15),
            ),
          ],
        ),
      ),
    );
  }
}

class _DurationChip extends StatelessWidget {
  const _DurationChip({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.colors,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : Colors.transparent,
          border: Border.all(
            color: selected ? colors.accent : colors.divider,
            width: YohakuSpacing.hairline,
          ),
          borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
        ),
        child: Text(
          label,
          style: YohakuTypography.monoSmall(
            selected ? colors.accent : colors.secondaryText,
            size: 12,
          ),
        ),
      ),
    );
  }
}

String _formatDuration(int totalSeconds) {
  if (totalSeconds <= 0) return '0m';
  if (totalSeconds < 60) return '${totalSeconds}s';
  final totalMinutes = totalSeconds ~/ 60;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours == 0) return '${minutes}m';
  if (minutes == 0) return '${hours}h';
  return '${hours}h ${minutes}m';
}

String _formatHm(int hour, int minute) =>
    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

String _formatTimeRange(
  DateTime startedAt,
  DateTime endedAt,
  String selectedDateKey,
) {
  final startKey = formatCivilDate(startedAt);
  final endKey = formatCivilDate(endedAt);
  final startHm = _formatHm(startedAt.hour, startedAt.minute);
  final endHm = _formatHm(endedAt.hour, endedAt.minute);
  final start = startKey == selectedDateKey ? startHm : '00:00';
  final end = endKey == selectedDateKey ? endHm : '24:00';
  return '$start–$end';
}

String _formatProgressSpan(double? before, double? after) {
  String pct(double v) => '${(v * 100).round()}%';
  if (before != null && after != null) {
    return '${pct(before)}→${pct(after)}';
  }
  if (after != null) return '至 ${pct(after)}';
  return '自 ${pct(before!)}';
}

String _weekdayLabelForKey(String civilDate) {
  final parsed = _parseCivilDateOrFallback(civilDate, DateTime.now());
  const labels = <String>['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return labels[parsed.weekday - 1];
}

DateTime _parseCivilDateOrFallback(String key, DateTime fallback) {
  final parts = key.split('-');
  if (parts.length == 3) {
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y != null && m != null && d != null) {
      return DateTime(y, m, d);
    }
  }
  return DateTime(fallback.year, fallback.month, fallback.day);
}
