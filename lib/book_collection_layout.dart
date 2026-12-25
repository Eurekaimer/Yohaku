/// Keep a book's cover, metadata and actions together. Wider panes add columns,
/// not wider covers or fixed-height tiles that clip larger text.
abstract final class BookCollectionLayout {
  static const gap = 24.0;
  static const gridGap = 16.0;
  static const gridCoverAspectRatio = 30 / 41;
  static int columnsFor(double width) =>
      ((width + gap) / (272 + gap)).floor().clamp(1, 3);
  static int gridColumnsFor(double width) =>
      ((width + gridGap) / (100 + gridGap)).floor().clamp(1, 6);
}
