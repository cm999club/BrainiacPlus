import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import 'google_box_parts.dart';
import 'google_result.dart';

/// Rows and columns: a range of a sheet, a query, a report. A single row of
/// numbers is shown as figures, a report by one dimension as bars.
class GoogleGrid extends StatefulWidget {
  const GoogleGrid(this.table, {super.key});
  final GoogleTable table;

  /// What is drawn at most: the rest is on Google.
  static const maxRows = 50;
  static const maxColumns = 12;

  @override
  State<GoogleGrid> createState() => _GoogleGridState();
}

class _GoogleGridState extends State<GoogleGrid> {
  final _across = ScrollController();

  @override
  void dispose() {
    _across.dispose();
    super.dispose();
  }

  String _column(AppLocalizations t, String name) => switch (name) {
    '@who' => t.ggrColWho,
    '@when' => t.ggrColWhen,
    '@answers' => t.ggrColAnswers,
    '@score' => t.ggrColScore,
    _ => name,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final table = widget.table;
    if (table.rows.length == 1 &&
        table.numeric.isNotEmpty &&
        table.columns.first != '@who' &&
        table.columns.length <= 6) {
      return _figures(t, table);
    }
    if (table.bars) return _bars(t, table);
    final rows = table.rows.take(GoogleGrid.maxRows).toList();
    final columns = math.min(table.columns.length, GoogleGrid.maxColumns);
    final total = table.total ?? table.rows.length;
    final whole = rows.length >= total && columns == table.columns.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: Scrollbar(
                controller: _across,
                child: SingleChildScrollView(
                  controller: _across,
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: box.maxWidth),
                    child: Table(
                      defaultColumnWidth: const _Cells(),
                      border: TableBorder(
                        horizontalInside: BorderSide(
                          color: Colors.white.withValues(alpha: 0.06),
                        ),
                      ),
                      children: [
                        TableRow(
                          decoration: BoxDecoration(
                            color: HudTheme.violetSoft.withValues(alpha: 0.1),
                          ),
                          children: [
                            for (var c = 0; c < columns; c++)
                              _cell(
                                _column(t, table.columns[c]),
                                end: table.numeric.contains(c),
                                head: true,
                              ),
                          ],
                        ),
                        for (final r in rows)
                          TableRow(
                            children: [
                              for (var c = 0; c < columns; c++)
                                _cell(
                                  c < r.length ? r[c] : '',
                                  end: table.numeric.contains(c),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (!whole)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: Text(
              t.ggrShownOf(rows.length, total),
              style: boxQuiet(11.5),
            ),
          ),
      ],
    );
  }

  Widget _cell(String text, {required bool end, bool head = false}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    child: Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: end ? TextAlign.end : TextAlign.start,
      style: TextStyle(
        fontSize: 12.5,
        height: 1.35,
        fontWeight: head ? FontWeight.w600 : FontWeight.w400,
        color: Colors.white.withValues(alpha: head ? 1 : 0.88),
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );

  Widget _figures(AppLocalizations t, GoogleTable table) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
    child: Wrap(
      spacing: 28,
      runSpacing: 12,
      children: [
        for (var c = 0; c < table.columns.length; c++)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                table.rows.single[c],
                style: TextStyle(
                  fontSize: table.numeric.contains(c) ? 24 : 15,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(_column(t, table.columns[c]), style: boxQuiet(12)),
            ],
          ),
      ],
    ),
  );

  Widget _bars(AppLocalizations t, GoogleTable table) {
    double value(List<String> r) => double.tryParse(r[1]) ?? 0;
    final top = table.rows.map(value).fold(0.0, math.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 2),
          child: Row(
            children: [
              Expanded(child: Text(table.columns.first, style: boxQuiet(12))),
              Text(table.columns.skip(1).join(' · '), style: boxQuiet(12)),
            ],
          ),
        ),
        BoxLines(
          first: 8,
          children: [
            for (final r in table.rows.take(GoogleGrid.maxRows))
              BoxTap(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            r.first,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          r.skip(1).join(' · '),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: Stack(
                        children: [
                          Container(
                            height: 5,
                            color: Colors.white.withValues(alpha: 0.07),
                          ),
                          FractionallySizedBox(
                            widthFactor: top <= 0
                                ? 0
                                : (value(r) / top).clamp(0.0, 1.0),
                            child: Container(
                              height: 5,
                              color: HudTheme.violetSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// As wide as its content, up to a readable line; the space left over is
/// shared.
class _Cells extends TableColumnWidth {
  const _Cells();
  static const _widest = 260.0;

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      math.min(
        _widest,
        cells.fold(
          0,
          (w, c) => math.max(w, c.getMaxIntrinsicWidth(double.infinity)),
        ),
      );

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      minIntrinsicWidth(cells, containerWidth);

  @override
  double? flex(Iterable<RenderBox> cells) => 1;
}
