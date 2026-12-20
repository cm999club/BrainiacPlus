import 'package:material_ui/material_ui.dart';

import '../utils/line_diff.dart';
import '../theme/colors.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Runs of unchanged lines longer than this fold into one row.
const int diffMaxUnchangedShown = 3;

/// The least height of a fold row, which a tap opens.
const double diffFoldMinHeight = 32;

/// The line diff between the text [now] and the text [next] that will
/// replace it. Trailing newlines are not compared (a file that ends in one
/// and a proposal that does not differ in nothing the user would call a
/// change), and an empty side is all-added / all-removed, never a phantom
/// empty line.
List<DiffLine> textDiff(String now, String next) {
  String trimmed(String t) => t.replaceAll(RegExp(r'\n+$'), '');
  final before = trimmed(now);
  final after = trimmed(next);
  final beforeEmpty = before.trim().isEmpty;
  final afterEmpty = after.trim().isEmpty;
  if (beforeEmpty) {
    return afterEmpty
        ? const []
        : [for (final l in after.split('\n')) DiffLine(DiffOp.added, l)];
  }
  if (afterEmpty) {
    return [for (final l in before.split('\n')) DiffLine(DiffOp.removed, l)];
  }
  return lineDiff(before, after);
}

/// A line diff as the review dialogs show it: `+` rows on green, `-` rows on
/// red, unchanged lines in grey — and a run of more than
/// [diffMaxUnchangedShown] unchanged lines folded into «… N righe invariate»,
/// which a tap opens in place.
///
/// Shared by the review of an agent's proposal and by the review of «Applica».
/// It does not scroll: it is a [Column], so the dialog that hosts it decides
/// the height (a dialog asks its content for intrinsic sizes, which a viewport
/// cannot answer).
class DiffView extends StatefulWidget {
  final List<DiffLine> lines;

  const DiffView(this.lines, {super.key});

  @override
  State<DiffView> createState() => _DiffViewState();
}

/// One row of the shown diff: a line, or a run of [folded] unchanged lines
/// that starts at [start] in the diff.
class _Row {
  final DiffLine? line;
  final int start;
  final int folded;

  const _Row.line(DiffLine this.line, this.start) : folded = 0;
  const _Row.fold(this.start, this.folded) : line = null;
}

class _DiffViewState extends State<DiffView> {
  static const _mono = TextStyle(
    fontFamily: 'monospace',
    fontSize: 12,
    height: 1.35,
  );

  /// The folds the user has opened, by the index of their first line.
  final Set<int> _open = {};

  @override
  void didUpdateWidget(DiffView old) {
    super.didUpdateWidget(old);
    // Another diff starts folded again: an index means something else now.
    if (!identical(old.lines, widget.lines)) _open.clear();
  }

  List<_Row> _rows() {
    final diff = widget.lines;
    final out = <_Row>[];
    var i = 0;
    while (i < diff.length) {
      if (diff[i].op != DiffOp.same) {
        out.add(_Row.line(diff[i], i));
        i++;
        continue;
      }
      var j = i;
      while (j < diff.length && diff[j].op == DiffOp.same) {
        j++;
      }
      if (j - i > diffMaxUnchangedShown && !_open.contains(i)) {
        out.add(_Row.fold(i, j - i));
      } else {
        for (var k = i; k < j; k++) {
          out.add(_Row.line(diff[k], k));
        }
      }
      i = j;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final row in _rows()) _rowWidget(row)],
    );
  }

  Widget _rowWidget(_Row row) {
    final line = row.line;
    if (line == null) {
      // A tap target, not a line of text: the whole row, tall enough for a
      // finger or a click that is not aimed.
      return InkWell(
        key: ValueKey('diff-fold-${row.start}'),
        onTap: () => setState(() => _open.add(row.start)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: diffFoldMinHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                context.l10n.ctFoldedRows(row.folded),
                style: _mono.copyWith(color: AppColors.textTertiary),
              ),
            ),
          ),
        ),
      );
    }
    final (Color? bg, String marker, Key? key) = switch (line.op) {
      DiffOp.added => (
        AppColors.systemGreen.withValues(alpha: 0.2),
        '+',
        const Key('diff-added'),
      ),
      DiffOp.removed => (
        AppColors.systemRed.withValues(alpha: 0.2),
        '-',
        const Key('diff-removed'),
      ),
      DiffOp.same => (null, ' ', null),
    };
    // The key sits one level down: every added row carries the same one, and
    // siblings of a Column may not share a key.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Container(
        key: key,
        color: bg,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 14, child: Text(marker, style: _mono)),
            Expanded(
              child: Text(
                line.text,
                style: line.op == DiffOp.same
                    ? _mono.copyWith(color: AppColors.textTertiary)
                    : _mono,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
