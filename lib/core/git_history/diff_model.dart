/// What changed in a commit, read from git's unified diff and numstat
/// (spec 2026-11-10 §2.3, §6.2).
library;

import 'dart:convert';

/// Above this the diff shows a summary, not the text.
const int kMaxDiffBytes = 1024 * 1024;
const int kMaxDiffLines = 5000;

enum LineKind { context, added, removed }

/// One line of a hunk. [text] never holds the line's end; a CR in the
/// middle of the line is kept as it is.
class DiffLine {
  const DiffLine(
    this.kind,
    this.text, {
    this.oldNo,
    this.newNo,
    this.crlf = false,
  });
  final LineKind kind;
  final String text;
  final int? oldNo;
  final int? newNo;

  /// The line ended with CRLF: the `\r` is left out of [text] and
  /// recorded here instead, so the model keeps a CRLF↔LF change. The
  /// diff view does not show it yet: such a change reads as two lines
  /// with the same text. A `\r` before «\ No newline at end of file» is
  /// content, not a line end: it stays in [text] and this is false.
  final bool crlf;
}

/// Splits [text] into lines on `\n` only (a lone `\r` is part of a line,
/// unlike [LineSplitter]); a final `\n` does not make an empty last line.
List<String> splitDiffLines(String text) {
  if (text.isEmpty) return const [];
  final lines = text.split('\n');
  if (lines.last.isEmpty) lines.removeLast();
  return lines;
}

/// [line] without a final `\r`, and whether it had one (CRLF).
(String, bool) stripCr(String line) => line.endsWith('\r')
    ? (line.substring(0, line.length - 1), true)
    : (line, false);

class Hunk {
  const Hunk({
    required this.oldStart,
    required this.oldCount,
    required this.newStart,
    required this.newCount,
    required this.section,
    required this.lines,
  });
  final int oldStart;
  final int oldCount;
  final int newStart;
  final int newCount;

  /// The function or class git names after `@@`, or empty.
  final String section;
  final List<DiffLine> lines;
}

enum FileChange { added, deleted, modified, renamed }

class FileDiff {
  const FileDiff({
    required this.oldPath,
    required this.newPath,
    required this.change,
    this.binary = false,
    this.tooBig = false,
    this.hunks = const [],
    this.oldNoNewline = false,
    this.newNoNewline = false,
  });
  final String oldPath;
  final String newPath;
  final FileChange change;
  final bool binary;

  /// Left out on purpose: over [kMaxDiffLines] or [kMaxDiffBytes].
  final bool tooBig;
  final List<Hunk> hunks;
  final bool oldNoNewline;
  final bool newNoNewline;

  String get path => newPath;
}

/// One line of `git diff --numstat -z`.
class FileStat {
  const FileStat({required this.path, this.oldPath, this.added, this.removed});
  final String path;

  /// Set for a rename.
  final String? oldPath;

  /// Null for a binary file.
  final int? added;
  final int? removed;

  bool get binary => added == null;
}

bool isTooBig(FileStat s) =>
    !s.binary && (s.added ?? 0) + (s.removed ?? 0) > kMaxDiffLines;

/// Reads `git diff --numstat -z --find-renames`: `added\tremoved\tpath\0`,
/// or for a rename `added\tremoved\t\0old\0new\0`; `-\t-` for binary.
List<FileStat> parseNumstatZ(String raw) {
  final parts = raw.split('\x00');
  final out = <FileStat>[];
  var i = 0;
  while (i < parts.length) {
    final head = parts[i];
    if (head.isEmpty) {
      i++;
      continue;
    }
    // The path is everything after the second tab: it may hold tabs too.
    final t1 = head.indexOf('\t');
    final t2 = t1 < 0 ? -1 : head.indexOf('\t', t1 + 1);
    if (t2 < 0) {
      i++;
      continue;
    }
    final f = [
      head.substring(0, t1),
      head.substring(t1 + 1, t2),
      head.substring(t2 + 1),
    ];
    final added = int.tryParse(f[0]);
    final removed = int.tryParse(f[1]);
    if (f[2].isEmpty && i + 2 < parts.length) {
      out.add(
        FileStat(
          path: parts[i + 2],
          oldPath: parts[i + 1],
          added: added,
          removed: removed,
        ),
      );
      i += 3;
    } else {
      out.add(FileStat(path: f[2], added: added, removed: removed));
      i++;
    }
  }
  return out;
}

final RegExp _hunkHeader = RegExp(
  r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)$',
);

/// Reads `git diff --no-color --find-renames`: files, hunks, lines.
///
/// Lines are split on `\n` only ([splitDiffLines]); a CRLF ending is
/// taken off the text and kept in [DiffLine.crlf].
List<FileDiff> parseUnifiedDiff(String raw) {
  final out = <FileDiff>[];
  _FileBuilder? file;
  _HunkBuilder? hunk;

  void closeHunk() {
    if (hunk != null) file!.hunks.add(hunk!.build());
    hunk = null;
  }

  void closeFile() {
    closeHunk();
    if (file != null) out.add(file!.build());
    file = null;
  }

  for (final rawLine in splitDiffLines(raw)) {
    final (line, crlf) = stripCr(rawLine);
    if (line.startsWith('diff --git ')) {
      closeFile();
      file = _FileBuilder.fromHeader(line.substring('diff --git '.length));
      continue;
    }
    final f = file;
    if (f == null) continue;
    final h = hunk;
    if (h != null && line.startsWith(r'\')) {
      h.lastLineHasNoEnd();
      if (h.lastKind == LineKind.removed) {
        f.oldNoNewline = true;
      } else if (h.lastKind == LineKind.added) {
        f.newNoNewline = true;
      } else {
        f.oldNoNewline = true;
        f.newNoNewline = true;
      }
      continue;
    }
    // Lines belong to the hunk only while its counts are not used up: a
    // blank line after it is not a context line.
    if (h != null && !h.full) {
      if (line.startsWith('+')) {
        h.add(LineKind.added, line.substring(1), crlf: crlf);
        continue;
      }
      if (line.startsWith('-')) {
        h.add(LineKind.removed, line.substring(1), crlf: crlf);
        continue;
      }
      if (line.startsWith(' ') || line.isEmpty) {
        final text = line.isEmpty ? '' : line.substring(1);
        h.add(LineKind.context, text, crlf: crlf);
        continue;
      }
    }
    final m = _hunkHeader.firstMatch(line);
    if (m != null) {
      closeHunk();
      hunk = _HunkBuilder(
        oldStart: int.parse(m.group(1)!),
        oldCount: int.parse(m.group(2) ?? '1'),
        newStart: int.parse(m.group(3)!),
        newCount: int.parse(m.group(4) ?? '1'),
        section: m.group(5)!.trim(),
      );
      continue;
    }
    if (line.startsWith('new file mode')) {
      f.change = FileChange.added;
    } else if (line.startsWith('deleted file mode')) {
      f.change = FileChange.deleted;
    } else if (line.startsWith('rename from ')) {
      f.change = FileChange.renamed;
      f.oldPath = _unquote(line.substring('rename from '.length));
    } else if (line.startsWith('rename to ')) {
      f.change = FileChange.renamed;
      f.newPath = _unquote(line.substring('rename to '.length));
    } else if (line.startsWith('Binary files ')) {
      f.binary = true;
    } else if (line.startsWith('--- ')) {
      final path = _side(line.substring(4), 'a/');
      if (path != null) f.oldPath = path;
    } else if (line.startsWith('+++ ')) {
      final path = _side(line.substring(4), 'b/');
      if (path != null) f.newPath = path;
    }
  }
  closeFile();
  return out;
}

/// The path of a `---`/`+++` line, or null for `/dev/null`.
String? _side(String rest, String prefix) {
  final r = rest.replaceFirst(RegExp(r'\t+$'), '');
  if (r == '/dev/null') return null;
  final path = _unquote(r);
  return path.startsWith(prefix) ? path.substring(prefix.length) : path;
}

/// Git's C-style quoting: `"…"` with `\\`, `\"`, `\t`, `\n` and octal
/// bytes (UTF-8). A path without quotes is returned as it is.
String _unquote(String s) {
  if (s.length < 2 || !s.startsWith('"') || !s.endsWith('"')) return s;
  final bytes = <int>[];
  final body = s.substring(1, s.length - 1);
  for (var i = 0; i < body.length; i++) {
    final c = body[i];
    if (c != r'\' || i + 1 >= body.length) {
      bytes.addAll(utf8.encode(c));
      continue;
    }
    final n = body[++i];
    switch (n) {
      case 'n':
        bytes.add(10);
      case 't':
        bytes.add(9);
      case 'r':
        bytes.add(13);
      case 'a':
        bytes.add(7);
      case 'b':
        bytes.add(8);
      case 'f':
        bytes.add(12);
      case 'v':
        bytes.add(11);
      default:
        if (RegExp(r'[0-7]').hasMatch(n) && i + 2 < body.length) {
          bytes.add(int.parse(body.substring(i, i + 3), radix: 8));
          i += 2;
        } else {
          bytes.addAll(utf8.encode(n));
        }
    }
  }
  return utf8.decode(bytes, allowMalformed: true);
}

class _FileBuilder {
  _FileBuilder(this.oldPath, this.newPath);

  /// `a/X b/Y`, either side possibly quoted. Unquoted names with spaces
  /// are only unambiguous when both sides are the same, which is the case
  /// for every header that has no `rename` lines after it.
  factory _FileBuilder.fromHeader(String header) {
    if (header.startsWith('"')) {
      final end = _quotedEnd(header);
      final a = _unquote(header.substring(0, end + 1));
      final b = _unquote(header.substring(end + 1).trim());
      return _FileBuilder(_strip(a, 'a/'), _strip(b, 'b/'));
    }
    if (header.startsWith('a/')) {
      final rest = header.substring(2);
      if ((rest.length - 3).isOdd == false) {
        final half = (rest.length - 3) ~/ 2;
        if (half > 0 &&
            rest.substring(half, half + 3) == ' b/' &&
            rest.substring(0, half) == rest.substring(half + 3)) {
          final name = rest.substring(0, half);
          return _FileBuilder(name, name);
        }
      }
      final cut = rest.indexOf(' b/');
      if (cut >= 0) {
        return _FileBuilder(rest.substring(0, cut), rest.substring(cut + 3));
      }
    }
    return _FileBuilder(header, header);
  }

  String oldPath;
  String newPath;
  FileChange change = FileChange.modified;
  bool binary = false;
  bool oldNoNewline = false;
  bool newNoNewline = false;
  final hunks = <Hunk>[];

  FileDiff build() => FileDiff(
    oldPath: oldPath,
    newPath: newPath,
    change: change,
    binary: binary,
    hunks: List.unmodifiable(hunks),
    oldNoNewline: oldNoNewline,
    newNoNewline: newNoNewline,
  );
}

int _quotedEnd(String s) {
  for (var i = 1; i < s.length; i++) {
    if (s[i] == r'\') {
      i++;
      continue;
    }
    if (s[i] == '"') return i;
  }
  return s.length - 1;
}

String _strip(String path, String prefix) =>
    path.startsWith(prefix) ? path.substring(prefix.length) : path;

class _HunkBuilder {
  _HunkBuilder({
    required this.oldStart,
    required this.oldCount,
    required this.newStart,
    required this.newCount,
    required this.section,
  }) : _old = oldStart,
       _new = newStart;

  final int oldStart;
  final int oldCount;
  final int newStart;
  final int newCount;
  final String section;
  final lines = <DiffLine>[];
  int _old;
  int _new;

  bool get full => _old - oldStart >= oldCount && _new - newStart >= newCount;

  LineKind? get lastKind => lines.isEmpty ? null : lines.last.kind;

  /// The last line has no newline after it, so a `\r` taken off it as
  /// CRLF was content: put it back in the text.
  void lastLineHasNoEnd() {
    if (lines.isEmpty || !lines.last.crlf) return;
    final l = lines.removeLast();
    lines.add(DiffLine(l.kind, '${l.text}\r', oldNo: l.oldNo, newNo: l.newNo));
  }

  void add(LineKind kind, String text, {bool crlf = false}) {
    switch (kind) {
      case LineKind.context:
        lines.add(
          DiffLine(kind, text, oldNo: _old++, newNo: _new++, crlf: crlf),
        );
      case LineKind.removed:
        lines.add(DiffLine(kind, text, oldNo: _old++, crlf: crlf));
      case LineKind.added:
        lines.add(DiffLine(kind, text, newNo: _new++, crlf: crlf));
    }
  }

  Hunk build() => Hunk(
    oldStart: oldStart,
    oldCount: oldCount,
    newStart: newStart,
    newCount: newCount,
    section: section,
    lines: List.unmodifiable(lines),
  );
}
