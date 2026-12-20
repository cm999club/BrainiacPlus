/// How a diff is laid out on screen (spec 2026-11-10 §2.3): side by side
/// or unified, changed words marked inside a line, long runs of equal
/// lines folded, change blocks numbered for ▲ ▼ and the change map.
library;

import 'diff_model.dart';

/// [text] as the diff view shows it: a `\r` inside a line becomes «␍»
/// (U+240D), since a one-line Text would break the line there and hide
/// the rest. One code unit for one, so [WordRange]s stay valid; the
/// data itself is never changed.
String shownLineText(String text) => text.replaceAll('\r', '\u240D');

class WordRange {
  const WordRange(this.start, this.end);
  final int start;
  final int end;

  @override
  bool operator ==(Object other) =>
      other is WordRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

sealed class DiffRow {
  const DiffRow();
}

/// One row: in side-by-side both sides; in unified a removed line has only
/// [left], an added one only [right], a context line both.
class LineRow extends DiffRow {
  const LineRow({
    this.left,
    this.right,
    this.leftWords = const [],
    this.rightWords = const [],
    this.block = -1,
  });
  final DiffLine? left;
  final DiffLine? right;
  final List<WordRange> leftWords;
  final List<WordRange> rightWords;

  /// Index of the change block this row belongs to; −1 for context.
  final int block;

  bool get isContext => block < 0;
}

/// «⋯ N righe uguali — mostra».
class FoldRow extends DiffRow {
  const FoldRow({
    required this.hidden,
    required this.firstOld,
    required this.firstNew,
  });
  final int hidden;
  final int firstOld;
  final int firstNew;
}

/// Beyond this many token pairs the whole line counts as changed.
const int _kMaxTokenPairs = 40000;

final RegExp _token = RegExp(r'\w+|\s+|[^\w\s]', unicode: true);

/// The ranges of [a] and of [b] that differ, word by word.
({List<WordRange> left, List<WordRange> right}) wordChanges(
  String a,
  String b,
) {
  final ta = _token.allMatches(a).toList();
  final tb = _token.allMatches(b).toList();
  if (ta.length * tb.length > _kMaxTokenPairs) {
    return (
      left: [if (a.isNotEmpty) WordRange(0, a.length)],
      right: [if (b.isNotEmpty) WordRange(0, b.length)],
    );
  }
  final n = ta.length;
  final m = tb.length;
  // LCS lengths from the end.
  final lcs = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      lcs[i][j] = ta[i][0] == tb[j][0]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] >= lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final keepA = List<bool>.filled(n, false);
  final keepB = List<bool>.filled(m, false);
  var i = 0;
  var j = 0;
  while (i < n && j < m) {
    if (ta[i][0] == tb[j][0]) {
      keepA[i++] = true;
      keepB[j++] = true;
    } else if (lcs[i + 1][j] >= lcs[i][j + 1]) {
      i++;
    } else {
      j++;
    }
  }
  return (left: _ranges(ta, keepA), right: _ranges(tb, keepB));
}

List<WordRange> _ranges(List<RegExpMatch> tokens, List<bool> keep) {
  final out = <WordRange>[];
  for (var k = 0; k < tokens.length; k++) {
    if (keep[k]) continue;
    final t = tokens[k];
    if (out.isNotEmpty && out.last.end == t.start) {
      out[out.length - 1] = WordRange(out.last.start, t.end);
    } else {
      out.add(WordRange(t.start, t.end));
    }
  }
  return out;
}

/// A removed run and the added run right after it, paired one to one.
typedef _Change = ({List<DiffLine> removed, List<DiffLine> added});

/// Walks [hunks] and hands each context line and each change to [onLine]
/// and [onChange]; block numbers count across hunks.
void _walk(
  List<Hunk> hunks,
  void Function(DiffLine line) onContext,
  void Function(_Change change, int block) onChange,
) {
  var block = 0;
  for (final h in hunks) {
    var k = 0;
    final lines = h.lines;
    while (k < lines.length) {
      if (lines[k].kind == LineKind.context) {
        onContext(lines[k++]);
        continue;
      }
      final removed = <DiffLine>[];
      final added = <DiffLine>[];
      while (k < lines.length && lines[k].kind == LineKind.removed) {
        removed.add(lines[k++]);
      }
      while (k < lines.length && lines[k].kind == LineKind.added) {
        added.add(lines[k++]);
      }
      // A removed run after an added run is still the same block.
      while (k < lines.length && lines[k].kind != LineKind.context) {
        (lines[k].kind == LineKind.removed ? removed : added).add(lines[k++]);
      }
      onChange((removed: removed, added: added), block++);
    }
  }
}

List<DiffRow> sideBySide(List<Hunk> hunks) {
  final rows = <DiffRow>[];
  _walk(hunks, (l) => rows.add(LineRow(left: l, right: l)), (c, block) {
    final count = c.removed.length > c.added.length
        ? c.removed.length
        : c.added.length;
    for (var k = 0; k < count; k++) {
      final left = k < c.removed.length ? c.removed[k] : null;
      final right = k < c.added.length ? c.added[k] : null;
      final words = left != null && right != null
          ? wordChanges(left.text, right.text)
          : (
              left: [if (left != null) WordRange(0, left.text.length)],
              right: [if (right != null) WordRange(0, right.text.length)],
            );
      rows.add(
        LineRow(
          left: left,
          right: right,
          leftWords: words.left,
          rightWords: words.right,
          block: block,
        ),
      );
    }
  });
  return rows;
}

List<DiffRow> unifiedRows(List<Hunk> hunks) {
  final rows = <DiffRow>[];
  _walk(hunks, (l) => rows.add(LineRow(left: l, right: l)), (c, block) {
    final leftWords = <List<WordRange>>[];
    final rightWords = <List<WordRange>>[];
    for (var k = 0; k < c.removed.length || k < c.added.length; k++) {
      final l = k < c.removed.length ? c.removed[k] : null;
      final r = k < c.added.length ? c.added[k] : null;
      final w = l != null && r != null ? wordChanges(l.text, r.text) : null;
      if (l != null) leftWords.add(w?.left ?? [WordRange(0, l.text.length)]);
      if (r != null) rightWords.add(w?.right ?? [WordRange(0, r.text.length)]);
    }
    for (var k = 0; k < c.removed.length; k++) {
      rows.add(
        LineRow(left: c.removed[k], leftWords: leftWords[k], block: block),
      );
    }
    for (var k = 0; k < c.added.length; k++) {
      rows.add(
        LineRow(right: c.added[k], rightWords: rightWords[k], block: block),
      );
    }
  });
  return rows;
}

/// Folds every run of at least [minFold] context rows, keeping [context]
/// rows next to each change.
List<DiffRow> foldEqual(
  List<DiffRow> rows, {
  int context = 3,
  int minFold = 6,
}) {
  final out = <DiffRow>[];
  var k = 0;
  while (k < rows.length) {
    final row = rows[k];
    if (row is! LineRow || !row.isContext) {
      out.add(row);
      k++;
      continue;
    }
    var end = k;
    while (end < rows.length &&
        rows[end] is LineRow &&
        (rows[end] as LineRow).isContext) {
      end++;
    }
    final run = end - k;
    final keepBefore = k == 0 ? 0 : context;
    final keepAfter = end == rows.length ? 0 : context;
    final hidden = run - keepBefore - keepAfter;
    if (run < minFold || hidden <= 0) {
      out.addAll(rows.sublist(k, end));
    } else {
      out.addAll(rows.sublist(k, k + keepBefore));
      final first = rows[k + keepBefore] as LineRow;
      out.add(
        FoldRow(
          hidden: hidden,
          firstOld: first.left?.oldNo ?? 0,
          firstNew: first.right?.newNo ?? 0,
        ),
      );
      out.addAll(rows.sublist(end - keepAfter, end));
    }
    k = end;
  }
  return out;
}

/// [folded] with [fold] opened, its rows taken from [full].
List<DiffRow> unfold(List<DiffRow> folded, FoldRow fold, List<DiffRow> full) {
  final at = full.indexWhere(
    (r) =>
        r is LineRow &&
        r.isContext &&
        r.left?.oldNo == fold.firstOld &&
        r.right?.newNo == fold.firstNew,
  );
  final i = folded.indexOf(fold);
  if (at < 0 || i < 0) return folded;
  return [
    ...folded.sublist(0, i),
    ...full.sublist(at, at + fold.hidden),
    ...folded.sublist(i + 1),
  ];
}

/// Row index of the first row of each change block.
List<int> blockStarts(List<DiffRow> rows) {
  final out = <int>[];
  var last = -1;
  for (var k = 0; k < rows.length; k++) {
    final r = rows[k];
    if (r is LineRow && !r.isContext && r.block != last) {
      out.add(k);
      last = r.block;
    }
  }
  return out;
}
