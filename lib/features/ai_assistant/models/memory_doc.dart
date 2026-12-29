/// One fact of a project's memory: a `- [2026-08-25] text` line with the
/// indented lines that follow it, or a paragraph somebody wrote by hand.
class MemoryNote {
  /// `2026-08-25`, or null when the fact carries no date.
  final String? date;
  final String text;

  /// The lines it takes in the file, both included.
  final int firstLine, lastLine;

  /// Where it begins in the file, in characters.
  final int offset;

  /// A `- ` line; false for a plain paragraph.
  final bool isBullet;

  const MemoryNote({
    required this.date,
    required this.text,
    required this.firstLine,
    required this.lastLine,
    required this.offset,
    required this.isBullet,
  });
}

/// `.brainiac/memory.md` read as facts. The text stays the one source of
/// truth: every change gives back the whole file with only the lines of that
/// fact touched, so headings and hand-made formatting survive.
class MemoryDoc {
  final String text;
  final List<MemoryNote> notes;

  const MemoryDoc._(this.text, this.notes);

  static final _bullet = RegExp(r'^[-*] (?:\[(\d{4}-\d{2}-\d{2})\]\s*)?(.*)$');

  factory MemoryDoc.parse(String text) {
    final lines = text.split('\n');
    final notes = <MemoryNote>[];
    var offset = 0;
    var i = 0;
    while (i < lines.length) {
      final first = i;
      final start = offset;
      final line = lines[i];
      offset += line.length + 1;
      i++;
      if (line.trim().isEmpty || line.startsWith('#')) continue;
      final match = _bullet.firstMatch(line);
      final body = [match == null ? line : match[2]!];
      bool goesOn(String next) =>
          next.trim().isNotEmpty &&
          (match != null
              ? next.startsWith(' ') || next.startsWith('\t')
              : !next.startsWith('#') && !_bullet.hasMatch(next));
      while (i < lines.length && goesOn(lines[i])) {
        body.add(match == null ? lines[i] : lines[i].trim());
        offset += lines[i].length + 1;
        i++;
      }
      notes.add(
        MemoryNote(
          date: match?[1],
          text: body.join('\n').trim(),
          firstLine: first,
          lastLine: i - 1,
          offset: start,
          isBullet: match != null,
        ),
      );
    }
    return MemoryDoc._(text, notes);
  }

  static List<String> _bulletLines(String? date, String text) {
    final body = [
      for (final l in text.trim().split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    return [
      '- ${date == null ? '' : '[$date] '}${body.first}',
      for (final l in body.skip(1)) '  $l',
    ];
  }

  String _replace(MemoryNote note, List<String> by) => (text.split(
    '\n',
  )..replaceRange(note.firstLine, note.lastLine + 1, by)).join('\n');

  /// The file without [note].
  String without(MemoryNote note) => _replace(note, const []);

  /// The file with [note] saying [said]. Nothing said takes it away.
  String withText(MemoryNote note, String said) {
    if (said.trim().isEmpty) return without(note);
    return _replace(
      note,
      note.isBullet ? _bulletLines(note.date, said) : said.trim().split('\n'),
    );
  }

  /// The file with a new fact at the end, where the newest ones are.
  String adding(String said, {DateTime? now}) {
    if (said.trim().isEmpty) return text;
    final date = (now ?? DateTime.now()).toIso8601String().substring(0, 10);
    final base = text.isEmpty || text.endsWith('\n') ? text : '$text\n';
    return '$base${_bulletLines(date, said).join('\n')}\n';
  }
}
