import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import 'book_detail_page.dart';

/// A fixed number of equal-width slots per row, including the last row.
/// The library builds rows lazily; PNGs need every row painted at once.
class YohakuCoverGrid extends StatelessWidget {
  const YohakuCoverGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.scrollable = false,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final bool scrollable;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final gap = scrollable ? YohakuSpacing.lg : YohakuSpacing.sm;
      final targetWidth = scrollable ? 100.0 : 74.0;
      final columns = math.max(
        1,
        ((constraints.maxWidth + gap) / (targetWidth + gap)).round(),
      );
      final rows = (itemCount + columns - 1) ~/ columns;
      Widget buildRow(BuildContext context, int row) => Padding(
        padding: EdgeInsets.only(top: row == 0 ? 0 : YohakuSpacing.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < columns; i++) ...[
              if (i > 0) SizedBox(width: gap),
              Expanded(
                child: row * columns + i < itemCount
                    ? itemBuilder(context, row * columns + i)
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      );
      if (scrollable) {
        return ListView.builder(
          padding: const EdgeInsets.only(
            top: YohakuSpacing.lg,
            bottom: YohakuSpacing.xxl,
          ),
          itemCount: rows,
          itemBuilder: buildRow,
        );
      }
      return Column(
        children: [for (var i = 0; i < rows; i++) buildRow(context, i)],
      );
    },
  );
}

class YohakuCoverTile extends StatelessWidget {
  const YohakuCoverTile({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.colors,
    required this.caption,
    this.pendingCovers,
    this.onTap,
    this.onMenu,
  });

  final String title;
  final String? coverUrl;
  final YohakuColors colors;
  final String caption;
  final Set<Future<void>>? pendingCovers;
  final VoidCallback? onTap;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final tile = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => YohakuBookCover(
            width: constraints.maxWidth,
            height: constraints.maxWidth * 1.5,
            title: title,
            coverUrl: coverUrl,
            colors: colors,
            pendingCovers: pendingCovers,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: YohakuTypography.bookTitle(
            colors.primaryText,
          ).copyWith(fontSize: onTap == null ? 12 : 14),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: YohakuTypography.monoSmall(
                  colors.secondaryText,
                  size: 11,
                ),
              ),
            ),
            if (onTap != null && onMenu != null)
              InkWell(
                onTap: onMenu,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Icon(
                    Icons.more_horiz,
                    semanticLabel: '书籍操作',
                    size: 18,
                    color: colors.mutedText,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
    if (onTap == null && onMenu == null) return tile;
    return InkWell(onTap: onTap, onLongPress: onMenu, child: tile);
  }
}
