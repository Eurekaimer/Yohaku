import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'reading_session.dart';

/// Quiet, horizontally scrollable annual reading heatmap (Mon–Sun × 52–54 weeks)
/// painted directly on a Canvas without per-cell stagger animations.
class YohakuAnnualHeatmap extends StatefulWidget {
  const YohakuAnnualHeatmap({
    super.key,
    required this.year,
    required this.dailySeconds,
    required this.onSelectDate,
    this.selectedDate,
    this.today,
  });

  final int year;
  final Map<String, int> dailySeconds;
  final String? selectedDate;
  final ValueChanged<String> onSelectDate;
  final DateTime? today;

  /// Maps reading seconds on a single day to one of 6 intensity levels (`0..5`).
  ///
  /// - `0s` -> 0
  /// - `1s..15m` (1..900s) -> 1
  /// - `16..30m` (901..1800s) -> 2
  /// - `31..60m` (1801..3600s) -> 3
  /// - `61..120m` (3601..7200s) -> 4
  /// - `>120m` (>7200s) -> 5
  static int levelForSeconds(int seconds) {
    if (seconds <= 0) return 0;
    if (seconds <= 900) return 1;
    if (seconds <= 1800) return 2;
    if (seconds <= 3600) return 3;
    if (seconds <= 7200) return 4;
    return 5;
  }

  /// Returns all civil dates from Jan 1 through Dec 31 for [year], handling
  /// leap years (366 days) accurately with pure civil-date math.
  static List<DateTime> calendarDaysForYear(int year) {
    final days = <DateTime>[];
    for (var month = 1; month <= 12; month++) {
      final daysInMonth = DateTime(year, month + 1, 0).day;
      for (var day = 1; day <= daysInMonth; day++) {
        days.add(DateTime(year, month, day));
      }
    }
    return List<DateTime>.unmodifiable(days);
  }

  @override
  State<YohakuAnnualHeatmap> createState() => _YohakuAnnualHeatmapState();
}

class _YohakuAnnualHeatmapState extends State<YohakuAnnualHeatmap> {
  static const double _cellSize = 13.0;
  static const double _cellGap = 3.0;
  static const double _cellPitch = _cellSize + _cellGap;
  static const double _cellRadius = 2.5;
  static const double _monthHeaderHeight = 20.0;
  static const double _weekdayLabelWidth = 22.0;

  late final ScrollController _scrollController;
  late List<DateTime> _days;
  late List<String> _dayKeys;
  late int _jan1Offset;
  late int _totalColumns;
  late Map<int, int> _monthStartColumns;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _rebuildCalendarCache(widget.year);
    _scheduleAutoScroll();
  }

  @override
  void didUpdateWidget(covariant YohakuAnnualHeatmap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.year != widget.year) {
      _rebuildCalendarCache(widget.year);
      _scheduleAutoScroll();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  DateTime get _effectiveToday {
    final raw = widget.today ?? DateTime.now();
    final local = raw.isUtc ? raw.toLocal() : raw;
    return DateTime(local.year, local.month, local.day);
  }

  void _rebuildCalendarCache(int year) {
    _days = YohakuAnnualHeatmap.calendarDaysForYear(year);
    _dayKeys = _days.map(formatCivilDate).toList(growable: false);
    _jan1Offset = _days.first.weekday - 1; // 0 = Mon .. 6 = Sun
    _totalColumns = (_jan1Offset + _days.length - 1) ~/ 7 + 1;

    final monthCols = <int, int>{};
    for (var i = 0; i < _days.length; i++) {
      final d = _days[i];
      if (d.day == 1) {
        monthCols[d.month] = (_jan1Offset + i) ~/ 7;
      }
    }
    _monthStartColumns = monthCols;
  }

  void _scheduleAutoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      final maxExtent = position.maxScrollExtent;
      if (maxExtent <= 0) return;

      final today = _effectiveToday;
      double targetOffset;
      if (widget.year == today.year) {
        final todayKey = formatCivilDate(today);
        final todayIndex = _dayKeys.indexOf(todayKey);
        if (todayIndex >= 0) {
          final todayCol = (_jan1Offset + todayIndex) ~/ 7;
          final todayRightX = (todayCol + 2) * _cellPitch;
          targetOffset = todayRightX - position.viewportDimension;
        } else {
          targetOffset = maxExtent;
        }
      } else if (widget.year < today.year) {
        targetOffset = maxExtent;
      } else {
        targetOffset = 0;
      }

      _scrollController.jumpTo(targetOffset.clamp(0.0, maxExtent));
    });
  }

  void _handleTapUp(TapUpDetails details) {
    final local = details.localPosition;
    final gridY = local.dy - _monthHeaderHeight;
    if (gridY < -_cellGap / 2 || local.dx < -_cellGap / 2) return;

    final col = (local.dx / _cellPitch).floor();
    final row = (gridY / _cellPitch).floor();
    if (col < 0 || col >= _totalColumns || row < 0 || row >= 7) return;

    final dayIndex = col * 7 + row - _jan1Offset;
    if (dayIndex < 0 || dayIndex >= _days.length) return;
    widget.onSelectDate(_dayKeys[dayIndex]);
  }

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    final gridWidth = _totalColumns * _cellPitch - _cellGap + 2;
    final gridHeight = _monthHeaderHeight + 7 * _cellPitch - _cellGap + 2;
    final today = _effectiveToday;
    final todayKey = formatCivilDate(today);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: _weekdayLabelWidth,
              height: gridHeight,
              child: CustomPaint(
                painter: _WeekdayLabelPainter(
                  topOffset: _monthHeaderHeight,
                  cellSize: _cellSize,
                  cellPitch: _cellPitch,
                  textStyle: YohakuTypography.caption(
                    colors.mutedText,
                  ).copyWith(fontSize: 10.5, height: 1.0),
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: _handleTapUp,
                  child: SizedBox(
                    width: gridWidth,
                    height: gridHeight,
                    child: CustomPaint(
                      size: Size(gridWidth, gridHeight),
                      painter: _HeatmapGridPainter(
                        days: _days,
                        dayKeys: _dayKeys,
                        jan1Offset: _jan1Offset,
                        monthStartColumns: _monthStartColumns,
                        dailySeconds: widget.dailySeconds,
                        selectedDate: widget.selectedDate,
                        today: today,
                        todayKey: todayKey,
                        colors: colors,
                        cellSize: _cellSize,
                        cellPitch: _cellPitch,
                        cellRadius: _cellRadius,
                        monthHeaderHeight: _monthHeaderHeight,
                        monthLabelStyle: YohakuTypography.monoSmall(
                          colors.mutedText,
                          size: 10.5,
                        ),
                        onSelectDate: widget.onSelectDate,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: YohakuSpacing.md),
        _HeatmapLegend(colors: colors),
      ],
    );
  }
}

class _WeekdayLabelPainter extends CustomPainter {
  const _WeekdayLabelPainter({
    required this.topOffset,
    required this.cellSize,
    required this.cellPitch,
    required this.textStyle,
  });

  final double topOffset;
  final double cellSize;
  final double cellPitch;
  final TextStyle textStyle;

  static const List<(int row, String label)> _labels = <(int, String)>[
    (0, '一'),
    (2, '三'),
    (4, '五'),
    (6, '日'),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (final (row, label) in _labels) {
      tp.text = TextSpan(text: label, style: textStyle);
      tp.layout();
      final y = topOffset + row * cellPitch + (cellSize - tp.height) / 2;
      tp.paint(canvas, Offset(0, y));
    }
  }

  @override
  bool shouldRepaint(covariant _WeekdayLabelPainter oldDelegate) =>
      oldDelegate.topOffset != topOffset ||
      oldDelegate.cellSize != cellSize ||
      oldDelegate.cellPitch != cellPitch ||
      oldDelegate.textStyle != textStyle;
}

class _HeatmapGridPainter extends CustomPainter {
  const _HeatmapGridPainter({
    required this.days,
    required this.dayKeys,
    required this.jan1Offset,
    required this.monthStartColumns,
    required this.dailySeconds,
    required this.selectedDate,
    required this.today,
    required this.todayKey,
    required this.colors,
    required this.cellSize,
    required this.cellPitch,
    required this.cellRadius,
    required this.monthHeaderHeight,
    required this.monthLabelStyle,
    required this.onSelectDate,
  });

  final List<DateTime> days;
  final List<String> dayKeys;
  final int jan1Offset;
  final Map<int, int> monthStartColumns;
  final Map<String, int> dailySeconds;
  final String? selectedDate;
  final DateTime today;
  final String todayKey;
  final YohakuColors colors;
  final double cellSize;
  final double cellPitch;
  final double cellRadius;
  final double monthHeaderHeight;
  final TextStyle monthLabelStyle;
  final ValueChanged<String> onSelectDate;

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Month labels (`1月`..`12月`).
    final tp = TextPainter(textDirection: TextDirection.ltr);
    var lastLabelRight = -100.0;
    for (var month = 1; month <= 12; month++) {
      final col = monthStartColumns[month];
      if (col == null) continue;
      final x = col * cellPitch + 1.0;
      if (x < lastLabelRight + 6.0) continue;
      tp.text = TextSpan(text: '$month月', style: monthLabelStyle);
      tp.layout();
      tp.paint(canvas, Offset(x, 2.0));
      lastLabelRight = x + tp.width;
    }

    // 2. Day cells.
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final futureBorderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = colors.heatmapUnobservedBorder;
    final todayBorderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = colors.accent;
    final selectedBorderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = colors.primaryText;

    final radius = Radius.circular(cellRadius);
    RRect? selectedRRect;

    for (var i = 0; i < days.length; i++) {
      final slot = jan1Offset + i;
      final col = slot ~/ 7;
      final row = slot % 7;
      final rect = Rect.fromLTWH(
        col * cellPitch + 1.0,
        monthHeaderHeight + row * cellPitch + 1.0,
        cellSize,
        cellSize,
      );
      final rrect = RRect.fromRectAndRadius(rect, radius);

      final key = dayKeys[i];
      final seconds = dailySeconds[key] ?? 0;
      final level = YohakuAnnualHeatmap.levelForSeconds(seconds);
      final levels = colors.heatmapLevels;
      final fillColor = levels[level.clamp(0, levels.length - 1)];

      final isFuture = days[i].isAfter(today);
      fillPaint.color = isFuture && level == 0
          ? fillColor.withValues(alpha: 0.45)
          : fillColor;
      canvas.drawRRect(rrect, fillPaint);

      if (isFuture && level == 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.deflate(0.4), radius),
          futureBorderPaint,
        );
      } else if (key == todayKey && key != selectedDate) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.deflate(0.5), radius),
          todayBorderPaint,
        );
      }

      if (key == selectedDate) {
        selectedRRect = RRect.fromRectAndRadius(rect.inflate(0.5), radius);
      }
    }

    // Paint selected outline last so it stays crisp over adjacent gutters.
    if (selectedRRect != null) {
      canvas.drawRRect(selectedRRect, selectedBorderPaint);
    }
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => (Size size) {
    final result = <CustomPainterSemantics>[];
    for (var i = 0; i < days.length; i++) {
      final slot = jan1Offset + i;
      final col = slot ~/ 7;
      final row = slot % 7;
      final rect = Rect.fromLTWH(
        col * cellPitch + 1.0,
        monthHeaderHeight + row * cellPitch + 1.0,
        cellSize,
        cellSize,
      );
      final key = dayKeys[i];
      final seconds = dailySeconds[key] ?? 0;
      final minutes = (seconds / 60).round();
      final summary = seconds <= 0
          ? '$key，无阅读记录'
          : seconds < 60
          ? '$key，阅读 $seconds 秒'
          : '$key，阅读 $minutes 分钟';
      result.add(
        CustomPainterSemantics(
          rect: rect,
          properties: SemanticsProperties(
            label: summary,
            textDirection: TextDirection.ltr,
            button: true,
            selected: key == selectedDate,
            onTap: () => onSelectDate(key),
          ),
        ),
      );
    }
    return result;
  };

  @override
  bool shouldRepaint(covariant _HeatmapGridPainter oldDelegate) =>
      oldDelegate.days != days ||
      oldDelegate.dailySeconds != dailySeconds ||
      oldDelegate.selectedDate != selectedDate ||
      oldDelegate.todayKey != todayKey ||
      oldDelegate.colors != colors;
}

class _HeatmapLegend extends StatelessWidget {
  const _HeatmapLegend({required this.colors});

  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    final labelStyle = YohakuTypography.caption(
      colors.mutedText,
    ).copyWith(fontSize: 11.5);

    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: <Widget>[
        Text('少', style: labelStyle),
        const SizedBox(width: 6),
        for (var i = 0; i < colors.heatmapLevels.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 3),
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: colors.heatmapLevels[i],
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
        const SizedBox(width: 6),
        Text('多', style: labelStyle),
      ],
    );
  }
}
