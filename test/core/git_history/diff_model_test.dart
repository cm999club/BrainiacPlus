import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real `git diff --cached --no-color --find-renames -U3` output.
const _diff = '''diff --git a/a.txt b/a.txt
index fb85c0a..2c6d4c5 100644
--- a/a.txt
+++ b/a.txt
@@ -1,3 +1,4 @@
 uno
-due
+DUE
 tre
+quattro
diff --git a/b.bin b/b.bin
index 88768ef..f68ed80 100644
Binary files a/b.bin and b/b.bin differ
diff --git a/gone.txt b/gone.txt
deleted file mode 100644
index b680253..0000000
--- a/gone.txt
+++ /dev/null
@@ -1 +0,0 @@
-z
diff --git a/nonl.txt b/nonl.txt
index c1b0730..e25f181 100644
--- a/nonl.txt
+++ b/nonl.txt
@@ -1 +1 @@
-x
\\ No newline at end of file
+y
\\ No newline at end of file
diff --git a/ren.txt b/renamed.txt
similarity index 50%
rename from ren.txt
rename to renamed.txt
index 7bbf265..44b33d7 100644
--- a/ren.txt
+++ b/renamed.txt
@@ -1,3 +1,3 @@ class Foo {
 keep
-old line
+new line
 end
diff --git "a/\\303\\240 b.txt" "b/\\303\\240 b.txt"
new file mode 100644
index 0000000..b31b0b1
--- /dev/null
+++ "b/\\303\\240 b.txt"\t
@@ -0,0 +1 @@
+nuovo
diff --git a/x y.txt b/x y.txt
new file mode 100644
index 0000000..e69de29
''';

void main() {
  late List<FileDiff> files;
  setUp(() => files = parseUnifiedDiff(_diff));

  test('one entry per file, in order', () {
    expect(files.map((f) => f.path), [
      'a.txt',
      'b.bin',
      'gone.txt',
      'nonl.txt',
      'renamed.txt',
      'à b.txt',
      'x y.txt',
    ]);
  });

  test('added, removed and context lines carry their numbers', () {
    final f = files[0];
    expect(f.change, FileChange.modified);
    final h = f.hunks.single;
    expect([h.oldStart, h.oldCount, h.newStart, h.newCount], [1, 3, 1, 4]);
    expect(h.lines.map((l) => l.kind), [
      LineKind.context,
      LineKind.removed,
      LineKind.added,
      LineKind.context,
      LineKind.added,
    ]);
    expect(h.lines[1].text, 'due');
    expect(h.lines[1].oldNo, 2);
    expect(h.lines[1].newNo, isNull);
    expect(h.lines[2].newNo, 2);
    expect(h.lines[2].oldNo, isNull);
    expect(h.lines[3].oldNo, 3);
    expect(h.lines[3].newNo, 3);
    expect(h.lines[4].newNo, 4);
  });

  test('binary', () {
    expect(files[1].binary, isTrue);
    expect(files[1].hunks, isEmpty);
  });

  test('deleted file', () {
    final f = files[2];
    expect(f.change, FileChange.deleted);
    expect(f.oldPath, 'gone.txt');
    expect(f.hunks.single.lines.single.kind, LineKind.removed);
  });

  test('no newline at end on both sides', () {
    final f = files[3];
    expect(f.oldNoNewline, isTrue);
    expect(f.newNoNewline, isTrue);
    expect(f.hunks.single.lines, hasLength(2));
  });

  test('rename with edits and a section name', () {
    final f = files[4];
    expect(f.change, FileChange.renamed);
    expect(f.oldPath, 'ren.txt');
    expect(f.newPath, 'renamed.txt');
    expect(f.hunks.single.section, 'class Foo {');
  });

  test('quoted path with space and accent, trailing tab', () {
    final f = files[5];
    expect(f.change, FileChange.added);
    expect(f.newPath, 'à b.txt');
    expect(f.hunks.single.lines.single.text, 'nuovo');
  });

  test('empty new file with a space, header only', () {
    expect(files[6].change, FileChange.added);
    expect(files[6].hunks, isEmpty);
  });

  test('numstat -z with rename and binary', () {
    const raw =
        '2\t1\ta.txt\x00-\t-\tb.bin\x000\t1\tgone.txt\x00'
        '1\t1\t\x00ren.txt\x00renamed.txt\x001\t0\tà b.txt\x00';
    final s = parseNumstatZ(raw);
    expect(s.map((e) => e.path), [
      'a.txt',
      'b.bin',
      'gone.txt',
      'renamed.txt',
      'à b.txt',
    ]);
    expect(s[0].added, 2);
    expect(s[0].removed, 1);
    expect(s[1].binary, isTrue);
    expect(s[3].oldPath, 'ren.txt');
    expect(s[4].oldPath, isNull);
  });

  test('over 5000 changed lines is too big', () {
    expect(
      isTooBig(const FileStat(path: 'x', added: 4000, removed: 1001)),
      isTrue,
    );
    expect(
      isTooBig(const FileStat(path: 'x', added: 4000, removed: 1000)),
      isFalse,
    );
    expect(isTooBig(const FileStat(path: 'x')), isFalse);
  });

  test('a blank line after a full hunk is not a context line', () {
    final f = parseUnifiedDiff(
      'diff --git a/q b/q\n--- a/q\n+++ b/q\n@@ -1 +1 @@\n-a\n+b\n\n',
    ).single;
    expect(f.hunks.single.lines, hasLength(2));
  });

  test('a lone CR inside a diff line does not split it', () {
    // The `+a\r+b` line is one added line: splitting it on the CR would
    // use up the hunk counts and drop `+d`.
    final lost = parseUnifiedDiff(
      'diff --git a/q b/q\n--- a/q\n+++ b/q\n'
      '@@ -1 +1,2 @@\n-c\n+a\r+b\n+d\n',
    ).single;
    expect(lost.hunks.single.lines.map((l) => l.text), ['c', 'a\r+b', 'd']);

    // A piece that looks like a `+++ ` header must not rename the file.
    final header = parseUnifiedDiff(
      'diff --git a/q b/q\n--- a/q\n+++ b/q\n'
      '@@ -1 +1 @@\n-c\n+a\r+++ b/evil\n',
    ).single;
    expect(header.oldPath, 'q');
    expect(header.newPath, 'q');
    expect(header.hunks.single.lines.last.text, 'a\r+++ b/evil');
  });

  test('CRLF endings are stripped from the text but kept as a flag', () {
    final f = parseUnifiedDiff(
      'diff --git a/q b/q\n--- a/q\n+++ b/q\n'
      '@@ -1,2 +1,2 @@\n-x\r\n+x\n y\r\n',
    ).single;
    final lines = f.hunks.single.lines;
    expect(lines.map((l) => l.text), ['x', 'x', 'y']);
    expect(lines.map((l) => l.crlf), [true, false, true]);
  });

  test('a CR before «No newline at end of file» is content, not CRLF', () {
    final f = parseUnifiedDiff(
      'diff --git a/q b/q\n--- a/q\n+++ b/q\n'
      '@@ -1 +1 @@\n-end\n+end\r\n\\ No newline at end of file\n',
    ).single;
    final added = f.hunks.single.lines.last;
    expect(added.text, 'end\r');
    expect(added.crlf, isFalse);
    expect(f.newNoNewline, isTrue);
  });

  test('numstat -z keeps a tab inside the path', () {
    final s = parseNumstatZ('1\t0\ta\tb.txt\x00');
    expect(s.single.path, 'a\tb.txt');
    expect(s.single.added, 1);
  });

  test('empty input', () {
    expect(parseUnifiedDiff(''), isEmpty);
    expect(parseNumstatZ(''), isEmpty);
  });
}
