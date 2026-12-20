/// What happened to one line between two texts.
enum DiffOp { same, added, removed }

class DiffLine {
  final DiffOp op;
  final String text;
  const DiffLine(this.op, this.text);
}

/// Above this many cell comparisons the LCS table is not worth building:
/// the part of a field that differs, when it is that long, is shown as fully
/// replaced.
const _maxCells = 400000;

/// Line diff by longest common subsequence. The lines both texts start and
/// end with are matched first and left out of the table, so a long file
/// (a README of hundreds of lines with a region put on top or replaced)
/// diffs as the part that changed, whatever its length: only that part
/// counts towards [_maxCells].
List<DiffLine> lineDiff(String before, String after) {
  final a = before.split('\n');
  final b = after.split('\n');

  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    start++;
  }
  var endA = a.length, endB = b.length;
  while (endA > start && endB > start && a[endA - 1] == b[endB - 1]) {
    endA--;
    endB--;
  }

  final out = <DiffLine>[
    for (var i = 0; i < start; i++) DiffLine(DiffOp.same, a[i]),
    ..._middle(a.sublist(start, endA), b.sublist(start, endB)),
    for (var i = endA; i < a.length; i++) DiffLine(DiffOp.same, a[i]),
  ];
  return out;
}

/// The LCS diff of [a] and [b], or all removed then all added past
/// [_maxCells].
List<DiffLine> _middle(List<String> a, List<String> b) {
  if (a.length * b.length > _maxCells) {
    return [
      for (final l in a) DiffLine(DiffOp.removed, l),
      for (final l in b) DiffLine(DiffOp.added, l),
    ];
  }
  final lcs = List.generate(
    a.length + 1,
    (_) => List<int>.filled(b.length + 1, 0),
  );
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] >= lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final out = <DiffLine>[];
  var i = 0, j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      out.add(DiffLine(DiffOp.same, a[i]));
      i++;
      j++;
    } else if (lcs[i + 1][j] >= lcs[i][j + 1]) {
      out.add(DiffLine(DiffOp.removed, a[i++]));
    } else {
      out.add(DiffLine(DiffOp.added, b[j++]));
    }
  }
  while (i < a.length) {
    out.add(DiffLine(DiffOp.removed, a[i++]));
  }
  while (j < b.length) {
    out.add(DiffLine(DiffOp.added, b[j++]));
  }
  return out;
}
