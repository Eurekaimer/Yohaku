import 'package:flutter/material.dart';

/// Highlight paint style used by the vertical text painter.
class ReaderSpeechHighlightStyle {
  const ReaderSpeechHighlightStyle({
    required this.fill,
    required this.stroke,
    required this.border,
  });

  final Color fill;
  final Color stroke;
  final Color border;

  void paint(Canvas canvas, Rect rect, {bool vertical = false}) {
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(4));
    canvas.drawRRect(rrect, Paint()..color = fill);
  }

  static ReaderSpeechHighlightStyle of(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return ReaderSpeechHighlightStyle(
      fill: accent.withValues(alpha: 0.12),
      stroke: accent.withValues(alpha: 0.45),
      border: accent.withValues(alpha: 0.35),
    );
  }
}
