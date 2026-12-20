import 'package:material_ui/material_ui.dart';

/// Cards side by side on a desktop page, one under the other on a narrow
/// one: as many columns as [minTileWidth] lets in the width there is, at
/// most [maxColumns], all of a width. The tiles of a row are as tall as the
/// tallest ([equalHeights]), so the grid reads as a grid; the Tab goes row
/// by row, left to right, the order of [children].
///
/// The pages of the image engine («Funzioni», «Modelli», «Consigliati»)
/// lay their rows out with it (user, 2026-12-15: «per una visualizzazione
/// desktop ci deve essere una diversa impostazione»).
class SettingsGrid extends StatelessWidget {
  const SettingsGrid({
    super.key,
    required this.children,
    this.minTileWidth = 340,
    this.gap = 12,
    this.maxColumns = 4,
    this.equalHeights = true,
    this.columns,
  });

  /// A fixed number of columns, in place of what [minTileWidth] lets in:
  /// a card that [SettingsSpanFlow] made as wide as its tiles.
  final int? columns;

  final List<Widget> children;

  /// The narrowest a tile may be before the grid drops a column.
  final double minTileWidth;

  /// Between the tiles, across and down.
  final double gap;
  final int maxColumns;

  /// Whether the tiles of a row stretch to the tallest. A tile under it
  /// must answer its intrinsic height (no `LayoutBuilder` inside).
  final bool equalHeights;

  /// How many columns of at least [minTile] fit in [width], [gap] apart:
  /// at least one, at most [max].
  static int columnsFor(
    double width, {
    double minTile = 340,
    double gap = 12,
    int max = 4,
  }) {
    if (!width.isFinite) return 1;
    final n = ((width + gap) / (minTile + gap)).floor();
    return n.clamp(1, max);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns =
          this.columns ??
          columnsFor(
            constraints.maxWidth,
            minTile: minTileWidth,
            gap: gap,
            max: maxColumns,
          );
      if (columns == 1) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(height: gap),
              children[i],
            ],
          ],
        );
      }
      final rows = <Widget>[];
      for (var start = 0; start < children.length; start += columns) {
        Widget row = Row(
          crossAxisAlignment: equalHeights
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          children: [
            for (var c = 0; c < columns; c++) ...[
              if (c > 0) SizedBox(width: gap),
              Expanded(
                child: start + c < children.length
                    ? children[start + c]
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        );
        if (equalHeights) row = IntrinsicHeight(child: row);
        if (rows.isNotEmpty) rows.add(SizedBox(height: gap));
        rows.add(row);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      );
    },
  );
}

/// Cards of a page laid out by how many tiles each holds: a card with one
/// workflow takes one column of the page, one with three takes three, and
/// cards that fit go side by side in a row, so a function with a single
/// workflow does not leave a whole row empty. [cardOf] makes each card with
/// the columns it got.
class SettingsSpanFlow extends StatelessWidget {
  const SettingsSpanFlow({
    super.key,
    required this.spans,
    required this.cardOf,
    this.minColumnWidth = 320,
    this.gap = 12,
    this.maxColumns = 4,
  });

  /// How many tiles each card holds, in the order of the page.
  final List<int> spans;

  /// The card [index], [columns] tiles wide.
  final Widget Function(int index, int columns) cardOf;
  final double minColumnWidth;
  final double gap;
  final int maxColumns;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final total = SettingsGrid.columnsFor(
        constraints.maxWidth,
        minTile: minColumnWidth,
        gap: gap,
        max: maxColumns,
      );
      final rows = <List<(int, int)>>[];
      var used = total;
      for (var i = 0; i < spans.length; i++) {
        final span = spans[i].clamp(1, total);
        if (used + span > total) {
          rows.add([]);
          used = 0;
        }
        rows.last.add((i, span));
        used += span;
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (r, row) in rows.indexed) ...[
            if (r > 0) SizedBox(height: gap),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (k, (i, span)) in row.indexed) ...[
                  if (k > 0) SizedBox(width: gap),
                  Expanded(flex: span, child: cardOf(i, span)),
                ],
                if (row.fold<int>(0, (a, c) => a + c.$2) case final n
                    when n < total) ...[
                  SizedBox(width: gap),
                  Expanded(flex: total - n, child: const SizedBox.shrink()),
                ],
              ],
            ),
          ],
        ],
      );
    },
  );
}
