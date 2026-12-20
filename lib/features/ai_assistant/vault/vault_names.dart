import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'vault_nfc.dart';
import 'vault_text.dart';

// Names and links of the vault's notes (F6 spec §3.2–§3.4). Pure Dart
// (D20): the export runs in an isolate and in `dart run`.
//
// A name is readable — the date and the project, the file's own path —
// because Obsidian's inline title is the file name. It is decided at the
// first write and frozen in the manifest (D6): the callers pass the frozen
// names back in, and a frozen name never moves, whatever the clock, the time
// zone or the rules say later.

/// The project part of a sandbox run's note name.
const String sandboxRunProject = 'sandbox';

/// The note name of the agents' sandbox, which is not a dashboard project.
const String sandboxNoteName = 'Sandbox degli agenti';

/// Turns an instant into the wall clock its note is named after: the
/// result's fields (year … minute) are read, its time zone is not.
typedef WallClock = DateTime Function(DateTime instant);

/// The machine's local time: the default everywhere but in tests.
DateTime localWallClock(DateTime instant) => instant.toLocal();

/// A wall clock a fixed [offset] ahead of UTC, for tests and previews that
/// must not depend on the machine's time zone.
WallClock fixedOffsetWallClock(Duration offset) => (instant) {
  final t = instant.toUtc().add(offset);
  return DateTime.utc(t.year, t.month, t.day, t.hour, t.minute, t.second);
};

const int _maxComponentBytes = 120;
const String _emptyName = 'senza-nome';

final RegExp _windowsReserved = RegExp(
  r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])$',
  caseSensitive: false,
);

/// One component of a vault path, safe for Obsidian, ext4, FAT and Windows
/// (§3.3): NFC; `\ / : * ? " < > | # ^ [ ]`, NUL, C0, DEL, C1, the line
/// and paragraph separators and unpaired surrogates → `-`; repeated spaces → one; spaces and dots trimmed (a
/// leading dot gets `_` in front instead, so nothing ends up hidden);
/// Windows reserved names get `_` after their base; at most 120 UTF-8
/// bytes, cut between two code points; nothing left → `senza-nome`.
String vaultSafeComponent(String raw) {
  var name = _trim(_clean(raw));
  name = _unreserve(name);
  name = _trim(_capBytes(name, _maxComponentBytes));
  return name.isEmpty ? _emptyName : name;
}

/// [raw] in NFC, its forbidden characters as `-`, its repeated spaces as
/// one: the first steps of [vaultSafeComponent], neither trimmed nor cut.
String _clean(String raw) {
  final buf = StringBuffer();
  var lastWasSpace = false;
  for (final rune in toNfc(raw).runes) {
    final mapped = _isForbidden(rune) ? 0x2D : rune;
    if (mapped == 0x20) {
      if (lastWasSpace) continue;
      lastWasSpace = true;
    } else {
      lastWasSpace = false;
    }
    buf.writeCharCode(mapped);
  }
  return buf.toString();
}

/// [name], a safe component, with [suffix] after it in one safe component:
/// [name] is cut to make room, never [suffix], so two suffixes always give
/// two names. [suffix] is at most [_maxComponentBytes] bytes.
String _withSuffix(String name, String suffix) {
  final tail = _clean(suffix);
  final room = _maxComponentBytes - utf8.encode(tail).length;
  return vaultSafeComponent('${_capBytes(name, room)}$tail');
}

/// NUL, the C0 controls, DEL and the C1 controls.
bool _isControl(int rune) => rune < 0x20 || (rune >= 0x7F && rune <= 0x9F);

final Set<int> _forbiddenInNames = r'\/:*?"<>|#^[]'.codeUnits.toSet();

// U+2028 and U+2029 break a line as `\n` does: a wikilink cannot carry
// them, and a name with one would only ever get a Markdown link.
bool _isForbidden(int rune) =>
    _isControl(rune) ||
    rune == 0x2028 ||
    rune == 0x2029 ||
    (rune >= 0xD800 && rune <= 0xDFFF) ||
    _forbiddenInNames.contains(rune);

/// Leading spaces and trailing spaces and dots go; a leading dot gets `_`.
String _trim(String s) {
  var end = s.length;
  while (end > 0 && (s[end - 1] == ' ' || s[end - 1] == '.')) {
    end--;
  }
  var start = 0;
  while (start < end && s[start] == ' ') {
    start++;
  }
  final out = s.substring(start, end);
  return out.startsWith('.') ? '_$out' : out;
}

String _unreserve(String s) {
  final dot = s.indexOf('.');
  final base = dot < 0 ? s : s.substring(0, dot);
  if (!_windowsReserved.hasMatch(base)) return s;
  return dot < 0 ? '${base}_' : '${base}_${s.substring(dot)}';
}

/// The longest prefix of [s] within [max] UTF-8 bytes, ending between two
/// code points.
String _capBytes(String s, int max) {
  if (utf8.encode(s).length <= max) return s;
  final buf = StringBuffer();
  var bytes = 0;
  for (final rune in s.runes) {
    final size = rune < 0x80
        ? 1
        : rune < 0x800
        ? 2
        : rune < 0x10000
        ? 3
        : 4;
    if (bytes + size > max) break;
    bytes += size;
    buf.writeCharCode(rune);
  }
  return buf.toString();
}

/// The first six hexadecimal digits of the SHA-256 of [id]: the name of a
/// legacy run, which has no time to show.
String hex6(String id) =>
    sha256.convert(utf8.encode(id)).toString().substring(0, 6);

/// A run's id as it is written in its note's body: whole, with `:` and `/`
/// (and anything else a name cannot carry) as `-`. A team subtask
/// (`bgtask:<µs>/sub-<i>`) stays distinct from its container.
String runIdText(String id) => vaultSafeComponent(id);

String _two(int n) => n.toString().padLeft(2, '0');
String _four(int n) => n.toString().padLeft(4, '0');

/// The note of one run, at the local minute of [startedAt]:
/// `esecuzioni/<AAAA-MM>/<AAAA-MM-GG HH.MM> <progetto>.md`; for a legacy
/// run without a start, `esecuzioni/senza-data/<progetto> <h6>.md`. [project] is the project's note name, or [sandboxRunProject].
/// The name before collisions: [runNotePaths] adds ` (2)` where two meet.
String runNotePath({
  required String id,
  required DateTime? startedAt,
  required String project,
  WallClock wallClock = localWallClock,
}) {
  if (startedAt == null) {
    return 'esecuzioni/senza-data/'
        '${vaultSafeComponent('$project ${hex6(id)}')}.md';
  }
  final t = wallClock(startedAt);
  final month = '${_four(t.year)}-${_two(t.month)}';
  final stamp = '$month-${_two(t.day)} ${_two(t.hour)}.${_two(t.minute)}';
  return 'esecuzioni/$month/${vaultSafeComponent('$stamp $project')}.md';
}

/// What naming a run needs.
class RunNaming {
  final String id;
  final DateTime? startedAt;
  final String project;

  const RunNaming({
    required this.id,
    required this.startedAt,
    required this.project,
  });
}

/// The order names are handed out in: by start, then by id; runs without a
/// start last, by id.
int compareRunsForNaming(
  DateTime? aStart,
  String aId,
  DateTime? bStart,
  String bId,
) {
  if (aStart != null && bStart != null) {
    final byStart = aStart.compareTo(bStart);
    if (byStart != 0) return byStart;
  } else if (aStart != null) {
    return -1;
  } else if (bStart != null) {
    return 1;
  }
  return aId.compareTo(bId);
}

/// The note of every run in [runs], by id: frozen names as they are, the
/// others from [runNotePath] with ` (2)`, ` (3)` … on a collision, handed
/// out in [compareRunsForNaming] order.
Map<String, String> runNotePaths(
  Iterable<RunNaming> runs, {
  Map<String, String> frozen = const {},
  WallClock wallClock = localWallClock,
}) {
  final sorted = runs.toList()
    ..sort(
      (a, b) => compareRunsForNaming(a.startedAt, a.id, b.startedAt, b.id),
    );
  return resolveCollisions([
    for (final r in sorted)
      MapEntry(
        r.id,
        runNotePath(
          id: r.id,
          startedAt: r.startedAt,
          project: r.project,
          wallClock: wallClock,
        ),
      ),
  ], frozen: frozen);
}

List<String> _components(String path) => [
  for (final part in path.split('/'))
    if (part.isNotEmpty && part != '.') vaultSafeComponent(part),
];

String _underWithMd(String folder, List<String> parts) {
  final safe = parts.isEmpty ? [_emptyName] : parts;
  return '$folder/${safe.join('/')}.md';
}

/// The note of a project file: `codice/<progetto>/<path relativo>.md`, each
/// component safe (`lib/main.dart` → `lib/main.dart.md`). The `.md` after
/// the file's own extension keeps the link unambiguous when another
/// `README.md` exists (§1.4).
String fileNotePath(String project, String relativePath) => _underWithMd(
  'codice/${vaultSafeComponent(project)}',
  _components(relativePath),
);

/// The note of a file outside every project: `codice/_fuori/` and its path
/// relative to [home], or `radice/` and its whole path.
String outsideFileNotePath(String absolutePath, {required String home}) {
  final h = home.endsWith('/') ? home.substring(0, home.length - 1) : home;
  final rel = h.isNotEmpty && absolutePath.startsWith('$h/')
      ? absolutePath.substring(h.length + 1)
      : 'radice/$absolutePath';
  return _underWithMd('codice/_fuori', _components(rel));
}

/// The note of a legacy file recorded without a known folder.
String unrootedFileNotePath(String path) =>
    _underWithMd('codice/_senza-cartella', _components(path));

/// The note of a project, by its note name.
String projectNotePath(String projectName) =>
    'progetti/${vaultSafeComponent(projectName)}.md';

/// The recap of a local day: only [day]'s year, month and day count.
String recapNotePath(DateTime day) =>
    'riepiloghi/${_four(day.year)}-${_two(day.month)}-${_two(day.day)}.md';

/// The board of a project.
String canvasPath(String projectName) =>
    'canvas/${vaultSafeComponent(projectName)}.canvas';

/// Names that are not a project's to take: the sandbox's note and the two
/// folders of files outside the projects.
const Set<String> reservedProjectNames = {
  sandboxNoteName,
  '_fuori',
  '_senza-cartella',
};

/// The bytes of a parent folder's name in a project's note name: a number
/// after it still fits in a component.
const int _maxParentBytes = 100;

/// The note name of every project in [projectPaths], by path: the folder's
/// name, made safe. Two projects with one name, without regard to case:
/// the second by path becomes `<nome> (<cartella madre>)`, and ` (2)` …
/// after that if even that is taken; a long `<nome>` is cut to make room,
/// never the parent (at most 100 bytes of it) nor the number. [reserved]
/// names are taken from the start.
Map<String, String> projectNoteNames(
  Iterable<String> projectPaths, {
  Set<String> reserved = reservedProjectNames,
}) {
  final used = {for (final r in reserved) _key(r)};
  final out = <String, String>{};
  final sorted = projectPaths.toList()..sort();
  for (final path in sorted) {
    final trimmed = path.length > 1 && path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
    final base = vaultSafeComponent(p.posix.basename(trimmed));
    var name = base;
    if (used.contains(_key(name))) {
      final parentName = p.posix.basename(p.posix.dirname(trimmed));
      final parent = parentName.isEmpty || parentName == '/'
          ? 'radice'
          : parentName;
      final tail = ' (${_capBytes(_clean(parent), _maxParentBytes)})';
      name = _withSuffix(base, tail);
      for (var n = 2; used.contains(_key(name)); n++) {
        name = _withSuffix(base, '$tail ($n)');
      }
    }
    used.add(_key(name));
    out[path] = name;
  }
  return out;
}

String _key(String path) => toNfc(path).toLowerCase();

/// [path] with ` (<n>)` before its vault extension (`.md`, `.base`,
/// `.canvas`), or at the end when it has none.
String withCollisionSuffix(String path, int n) {
  for (final ext in const ['.md', '.canvas', '.base']) {
    if (path.endsWith(ext)) {
      return '${path.substring(0, path.length - ext.length)} ($n)$ext';
    }
  }
  return '$path ($n)';
}

/// The final path of every key in [wanted], handed out in [wanted]'s order:
/// a key in [frozen] keeps its frozen path; any other gets the path it
/// wants, or ` (2)`, ` (3)` … when that path — compared without regard to
/// case, after NFC — is frozen or already handed out. Deterministic.
Map<String, String> resolveCollisions(
  Iterable<MapEntry<String, String>> wanted, {
  Map<String, String> frozen = const {},
}) {
  final taken = {for (final path in frozen.values) _key(path)};
  final out = <String, String>{};
  for (final entry in wanted) {
    final kept = frozen[entry.key];
    if (kept != null) {
      out[entry.key] = kept;
      continue;
    }
    if (out.containsKey(entry.key)) continue;
    var path = entry.value;
    for (var n = 2; taken.contains(_key(path)); n++) {
      path = withCollisionSuffix(entry.value, n);
    }
    taken.add(_key(path));
    out[entry.key] = path;
  }
  return out;
}

/// The text of a link, made unable to break it: `[` → `(`, `]` → `)`,
/// `|` → `/`, line breaks → a space, other controls dropped.
String linkText(String text) {
  final buf = StringBuffer();
  final s = text.replaceAll('\r\n', '\n');
  for (final rune in s.runes) {
    switch (rune) {
      case 0x5B: // [
        buf.write('(');
      case 0x5D: // ]
        buf.write(')');
      case 0x7C: // |
        buf.write('/');
      case 0x0A || 0x0D || 0x2028 || 0x2029:
        buf.write(' ');
      default:
        if (!_isControl(rune)) buf.writeCharCode(rune);
    }
  }
  return buf.toString();
}

final RegExp _notWikilinkSafe = RegExp(r'[\[\]|#^\x00-\x1F\x7F-\x9F  ]');

/// Whether a wikilink can carry the note at [path]: a name the user gave
/// it in Obsidian may hold a `#`, a `^`, a `|` or a bracket, which end
/// one.
bool wikilinkCarries(String path) => !_notWikilinkSafe.hasMatch(path);

/// A link to the note at [path] (the whole vault path, extension included),
/// showing [text]: `[[<path>|<text>]]` (§3.4). A path a wikilink cannot
/// carry — a note the user renamed with a `#` or a `|` in Obsidian — gets a
/// Markdown link with the path percent-encoded instead, and its text
/// neutralised (`mdText`): Obsidian reads a Markdown link's text as
/// Markdown, HTML included, while a wikilink's is only shown.
String vaultLink(String path, String text) {
  final shown = linkText(text);
  if (wikilinkCarries(path)) return '[[$path|$shown]]';
  final encoded = path
      .split('/')
      .map(
        (part) => Uri.encodeComponent(
          part,
        ).replaceAll('(', '%28').replaceAll(')', '%29'),
      )
      .join('/');
  return '[${mdText(shown)}]($encoded)';
}
