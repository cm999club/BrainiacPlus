import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:brainiac_plus/core/git_history/diff_rows.dart';
import 'package:flutter_test/flutter_test.dart';

List<Hunk> _hunks(String body, {String header = '@@ -1,20 +1,20 @@'}) =>
    parseUnifiedDiff(
      'diff --git a/f b/f\n--- a/f\n+++ b/f\n$header\n$body',
    ).single.hunks;

String _w(String s, List<WordRange> r) =>
    r.map((x) => s.substring(x.start, x.end)).join('|');

void main() {
  test('pairs 2 removed + 3 added into 3 rows, the last with no left', () {
    final rows = sideBySide(
      _hunks(' a\n-b\n-c\n+B\n+C\n+D\n e\n', header: '@@ -1,4 +1,5 @@'),
    ).cast<LineRow>();
    expect(rows, hasLength(5));
    expect(rows[1].left!.text, 'b');
    expect(rows[1].right!.text, 'B');
    expect(rows[3].left, isNull);
    expect(rows[3].right!.text, 'D');
    expect(rows[0].block, -1);
    expect(rows[1].block, 0);
    expect(rows[3].block, 0);
    expect(rows[4].left!.text, 'e');
    expect(rows[4].right!.text, 'e');
  });

  test('word change marks only the changed word', () {
    const a = 'il colore è rosso oggi';
    const b = 'il colore è blu oggi';
    final w = wordChanges(a, b);
    expect(_w(a, w.left), 'rosso');
    expect(_w(b, w.right), 'blu');
  });

  test('paired rows carry their word ranges', () {
    final row = sideBySide(
      _hunks('-x = 1;\n+x = 2;\n', header: '@@ -1 +1 @@'),
    ).cast<LineRow>().single;
    expect(_w('x = 1;', row.leftWords), '1');
    expect(_w('x = 2;', row.rightWords), '2');
  });

  test('long lines fall back to a whole-line range', () {
    final a = List.generate(300, (i) => 'a$i').join(' ');
    final b = List.generate(300, (i) => 'b$i').join(' ');
    final w = wordChanges(a, b);
    expect(w.left.single.start, 0);
    expect(w.left.single.end, a.length);
    expect(w.right.single.end, b.length);
  });

  test('fold keeps 3+3 and hides 14 of 20 equal lines', () {
    final body = '${List.generate(20, (i) => ' l$i').join('\n')}\n-x\n+y\n';
    final rows = sideBySide(_hunks(body, header: '@@ -1,21 +1,21 @@'));
    final folded = foldEqual(rows);
    final fold = folded.whereType<FoldRow>().single;
    expect(fold.hidden, 17);
    expect(folded.whereType<LineRow>().length, 4);

    final body2 =
        '-x\n+y\n${List.generate(20, (i) => ' l$i').join('\n')}\n-p\n+q\n';
    final rows2 = sideBySide(_hunks(body2, header: '@@ -1,22 +1,22 @@'));
    final f2 = foldEqual(rows2);
    expect(f2.whereType<FoldRow>().single.hidden, 14);
    expect(f2.whereType<FoldRow>().single.firstOld, 5);
  });

  test('5 equal lines between changes are not folded', () {
    final body =
        '-x\n+y\n${List.generate(5, (i) => ' l$i').join('\n')}\n-p\n+q\n';
    final rows = sideBySide(_hunks(body, header: '@@ -1,7 +1,7 @@'));
    expect(foldEqual(rows).whereType<FoldRow>(), isEmpty);
  });

  test('unfold restores the rows', () {
    final body =
        '-x\n+y\n${List.generate(20, (i) => ' l$i').join('\n')}\n-p\n+q\n';
    final rows = sideBySide(_hunks(body, header: '@@ -1,22 +1,22 @@'));
    final folded = foldEqual(rows);
    final open = unfold(folded, folded.whereType<FoldRow>().single, rows);
    expect(open, hasLength(rows.length));
  });

  test('blockStarts counts separate blocks', () {
    final body =
        '-x\n+y\n${List.generate(4, (i) => ' l$i').join('\n')}\n-p\n+q\n';
    final rows = sideBySide(_hunks(body, header: '@@ -1,6 +1,6 @@'));
    expect(blockStarts(rows), [0, 5]);
    expect((rows[5] as LineRow).block, 1);
  });

  test('blocks are numbered across hunks', () {
    final hunks = parseUnifiedDiff(
      'diff --git a/f b/f\n--- a/f\n+++ b/f\n'
      '@@ -1 +1 @@\n-a\n+b\n@@ -10 +10 @@\n-c\n+d\n',
    ).single.hunks;
    final rows = sideBySide(hunks);
    expect(blockStarts(rows), [0, 1]);
  });

  test('unified rows keep removed then added', () {
    final rows = unifiedRows(
      _hunks(' a\n-b\n+B\n', header: '@@ -1,2 +1,2 @@'),
    ).cast<LineRow>();
    expect(rows, hasLength(3));
    expect(rows[1].left!.text, 'b');
    expect(rows[1].right, isNull);
    expect(rows[2].left, isNull);
    expect(rows[2].right!.text, 'B');
    expect(_w('b', rows[1].leftWords), 'b');
    expect(rows[1].block, rows[2].block);
  });

  test('a CR inside a line is shown as ␍, same length', () {
    const raw = 'a\rb';
    expect(shownLineText(raw), 'a\u240Db');
    expect(shownLineText(raw).length, raw.length);
    expect(shownLineText('plain'), 'plain');
  });
}
