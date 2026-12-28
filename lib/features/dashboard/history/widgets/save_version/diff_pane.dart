/// The changes of one file as the preview shows them: one column, with a
/// search that counts, moves and highlights (spec 2026-12-27-save-version
/// §2). The full page of the history (`diff_view.dart`) compares, explains
/// and asks; here one only reads.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/git_history/diff_model.dart';
import '../../../../../core/git_history/diff_rows.dart';
import '../../../../../core/l10n/l10n.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../widgets/hud/hud_theme.dart';
import '../history_style.dart';

const double _kRow = 21;
const double _kFont = 12.5;

/// Every place [query] is in the lines of [rows], whatever the case: the
/// row and where in its text.
List<({int row, int start})> findInRows(List<LineRow?> rows, String query) {
  final q = query.toLowerCase();
  if (q.isEmpty) return const [];
  final out = <({int row, int start})>[];
  for (var i = 0; i < rows.length; i++) {
    final text = lineOf(rows[i])?.text.toLowerCase();
    if (text == null) continue;
    for (
      var at = text.indexOf(q);
      at >= 0;
      at = text.indexOf(q, at + q.length)
    ) {
      out.add((row: i, start: at));
    }
  }
  return out;
}

/// The line a one-column row shows; null for a gap between two hunks.
DiffLine? lineOf(LineRow? r) =>
    r == null || r.left?.kind == LineKind.removed ? r?.left : r.right ?? r.left;

class DiffPane extends StatefulWidget {
  const DiffPane({super.key, required this.diff, required this.searchFocus});
  final FileDiff diff;
  final FocusNode searchFocus;

  @override
  State<DiffPane> createState() => _DiffPaneState();
}

class _DiffPaneState extends State<DiffPane> {
  final _query = TextEditingController();
  final _down = ScrollController();
  final _across = ScrollController();

  /// Null between two hunks: lines left out.
  late List<LineRow?> _rows;
  List<({int row, int start})> _hits = const [];
  int _at = 0;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(DiffPane old) {
    super.didUpdateWidget(old);
    if (old.diff != widget.diff) {
      _read();
      _find(move: false);
      if (_down.hasClients) _down.jumpTo(0);
    }
  }

  void _read() {
    _rows = [
      for (final (i, h) in widget.diff.hunks.indexed) ...[
        if (i > 0 || h.newStart > 1 && h.oldStart > 1) null,
        for (final r in unifiedRows([h]))
          if (r is LineRow) r,
      ],
    ];
  }

  @override
  void dispose() {
    _query.dispose();
    _down.dispose();
    _across.dispose();
    super.dispose();
  }

  void _find({bool move = true}) {
    _hits = findInRows(_rows, _query.text);
    _at = 0;
    if (move) _show();
  }

  void _step(int by) {
    if (_hits.isEmpty) return;
    setState(() => _at = (_at + by) % _hits.length);
    _show();
  }

  void _show() {
    if (_hits.isEmpty || !_down.hasClients) return;
    final pos = _down.position;
    final y = _hits[_at].row * _kRow - pos.viewportDimension / 2;
    _down.jumpTo(y.clamp(0.0, pos.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final longest = _rows.fold(
      0,
      (n, r) => math.max(n, shownLineText(lineOf(r)?.text ?? '').length),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 44,
          child: Row(
            children: [
              const SizedBox(width: 12),
              Icon(AppIcons.search, size: 15, color: kTextDim),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const ValueKey('hist.preview.find'),
                  controller: _query,
                  focusNode: widget.searchFocus,
                  style: const TextStyle(color: kText, fontSize: 13.5),
                  decoration: InputDecoration.collapsed(
                    hintText: l10n.saveVFindInChanges,
                    hintStyle: TextStyle(color: kTextDim),
                  ),
                  onChanged: (_) => setState(_find),
                  onSubmitted: (_) {
                    _step(1);
                    widget.searchFocus.requestFocus();
                  },
                ),
              ),
              if (_query.text.isNotEmpty) ...[
                Text(
                  _hits.isEmpty
                      ? l10n.saveVFindNone
                      : l10n.saveVFindCount(_at + 1, _hits.length),
                  key: const ValueKey('hist.preview.hits'),
                  style: TextStyle(color: kTextDim, fontSize: 12.5),
                ),
                IconButton(
                  key: const ValueKey('hist.preview.prevHit'),
                  tooltip: l10n.saveVFindPrev,
                  icon: const Icon(AppIcons.chevronUp, size: 16),
                  onPressed: _hits.isEmpty ? null : () => _step(-1),
                ),
                IconButton(
                  key: const ValueKey('hist.preview.nextHit'),
                  tooltip: l10n.saveVFindNext,
                  icon: const Icon(AppIcons.chevronDown, size: 16),
                  onPressed: _hits.isEmpty ? null : () => _step(1),
                ),
              ],
              const SizedBox(width: 8),
            ],
          ),
        ),
        Divider(height: 1, color: kLine),
        Expanded(
          child: ColoredBox(
            color: Colors.black.withValues(alpha: 0.28),
            child: LayoutBuilder(
              builder: (context, box) => _bars(
                SingleChildScrollView(
                  controller: _across,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    // A monospace letter is a little over 0,6 of its size.
                    width: math.max(
                      box.maxWidth,
                      130 +
                          longest *
                              MediaQuery.textScalerOf(context).scale(_kFont) *
                              0.62,
                    ),
                    child: SelectionArea(
                      child: ListView.builder(
                        controller: _down,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        itemExtent: _kRow,
                        itemCount: _rows.length,
                        itemBuilder: (context, i) => _row(i),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Both bars at the edges of the pane, not at the end of a long line.
  Widget _bars(Widget child) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: Scrollbar(
      controller: _down,
      notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
      child: Scrollbar(
        controller: _across,
        notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
        child: child,
      ),
    ),
  );

  Widget _row(int i) {
    final line = lineOf(_rows[i]);
    if (line == null) {
      return SelectionContainer.disabled(
        child: Container(
          color: HudTheme.violet.withValues(alpha: 0.12),
          padding: const EdgeInsets.only(left: 100),
          alignment: Alignment.centerLeft,
          child: Text(
            '⋯',
            style: TextStyle(color: kTextDim, fontSize: _kFont),
          ),
        ),
      );
    }
    final (sign, ink) = switch (line.kind) {
      LineKind.added => ('+', HudTheme.ok),
      LineKind.removed => ('−', HudTheme.danger),
      LineKind.context => (' ', kTextDim),
    };
    final mono = TextStyle(
      fontFamily: 'monospace',
      fontSize: _kFont,
      height: 1.2,
      color: line.kind == LineKind.context
          ? Colors.white.withValues(alpha: 0.78)
          : kText,
    );
    Widget number(int? n) => SizedBox(
      width: 42,
      child: Text(
        n?.toString() ?? '',
        textAlign: TextAlign.right,
        style: mono.copyWith(color: kTextFaint, fontSize: 11.5),
      ),
    );
    return Container(
      color: line.kind == LineKind.context ? null : ink.withValues(alpha: 0.12),
      child: Row(
        children: [
          SelectionContainer.disabled(
            child: Row(
              children: [
                number(line.oldNo),
                number(line.newNo),
                SizedBox(
                  width: 24,
                  child: Text(
                    sign,
                    textAlign: TextAlign.center,
                    style: mono.copyWith(color: ink),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Text.rich(
              TextSpan(children: _spans(i, line.text)),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.clip,
              style: mono,
            ),
          ),
        ],
      ),
    );
  }

  List<TextSpan> _spans(int row, String text) {
    final n = _query.text.length;
    final spans = <TextSpan>[];
    var from = 0;
    for (final (k, h) in _hits.indexed) {
      if (h.row != row || n == 0) continue;
      // Lower case can be longer than the text (`İ`): never past its end.
      final start = math.min(text.length, h.start);
      final end = math.min(text.length, h.start + n);
      spans
        ..add(TextSpan(text: shownLineText(text.substring(from, start))))
        ..add(
          TextSpan(
            text: shownLineText(text.substring(start, end)),
            style: TextStyle(
              color: k == _at ? HudTheme.background : null,
              backgroundColor: HudTheme.amber.withValues(
                alpha: k == _at ? 1 : 0.35,
              ),
            ),
          ),
        );
      from = end;
    }
    spans.add(TextSpan(text: shownLineText(text.substring(from))));
    return spans;
  }
}
