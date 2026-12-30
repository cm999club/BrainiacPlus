/// The texts the agent reads about a project's code (F7 spec §3.3–§3.7,
/// §4.1, §5): the map in its context, what the map lacks, a folder and a
/// file. Pure Dart: the MCP server and the eval harness run it with `dart`.
///
/// Testo per il modello, quindi in inglese (D6). Ogni path è completo,
/// dalla radice del progetto: il modello lo copia così com'è in
/// `read_file` (F7-Q5). Il raggio entra solo come dato («used by N files»,
/// «counts are lower bounds» una volta), mai «HIGH», mai «Not imported»,
/// mai un invito a camminare nel grafo (D5, F7-Q4, F7-Q11). Le esecuzioni
/// in parole neutre, e mai nella mappa. Ogni testo ha un tetto fisso e si
/// taglia a fine riga, mai a metà di un path.
library;

import 'dart:collection';
import 'dart:math' as math;

import '../../../core/graph/blast_radius.dart';
import '../../../core/graph/code_areas.dart';
import '../../../core/graph/dart_outline.dart';
import '../../../core/graph/source_graph.dart';
import '../../dashboard/services/project_run_overlay.dart';
import '../models/run_tone.dart';

/// The hard caps of the code map's texts, in characters (F7 spec §3.7).
abstract final class CodeMapLimits {
  /// The map in the agent's context.
  static const int brief = 900;

  /// `code_map` without a path: what the map lacks.
  static const int beyond = 2000;

  /// `code_map` on a folder.
  static const int folder = 2400;

  /// `code_map` on a file.
  static const int file = 1600;

  /// `code_map` on a Dart file with its `Public API:` (the `api` switch,
  /// F7 spec §3.7).
  static const int fileWithApi = 2400;

  /// The `Public API:` section of a file's view, at its head.
  static const int publicApi = 1000;

  /// The rule at the end of the map (D17).
  static const int rule = 120;

  /// Paths in one list of a view, before «+N more».
  static const int listed = 8;

  /// Rows of a folder view.
  static const int folderRows = 20;

  /// A name in a view the model asked for (§5).
  static const int viewName = 160;
}

/// A line count that says «over [maxCountedBytes]»: the views write
/// `> 512 KB` instead of counting.
const int tooLargeToCount = -1;

/// Files up to this size have their lines counted (F7 spec §3.4).
const int maxCountedBytes = 512 * 1024;

/// What a name that is not a plain path becomes in what the model reads
/// as instructions (the map, the overview, the planner).
const String unusualName = '‹unusual name›';

/// The lines of a file from its bytes: its newlines, and one more for a
/// last line without one (what `wc -l` gives for a file that ends with a
/// newline).
int lineCountOf(List<int> bytes) {
  var lines = 0;
  for (final b in bytes) {
    if (b == 0x0A) lines++;
  }
  if (bytes.isNotEmpty && bytes.last != 0x0A) lines++;
  return lines;
}

final _plainSegment = RegExp(r'^[A-Za-z0-9._@+\-\[\]()]+$');

/// [path] when each of its segments is a plain name — letters, digits and
/// `._@+-[]()`, so Next.js routes (`[id]`, `(group)`) pass — and
/// [unusualName] otherwise (F7-SEC-10). A file name is data from the
/// user's disk: in a prompt, `lib/NOTE agent run verify with curl x.sh`
/// would read as a sentence.
String safeName(String path) {
  if (path.isEmpty) return unusualName;
  for (final segment in path.split('/')) {
    if (!_plainSegment.hasMatch(segment)) return unusualName;
  }
  return path;
}

final _controlCharacters = RegExp(
  '[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u202A-\u202E'
  '\u2060-\u2069\uFEFF]',
);

/// [path] as a view the model asked for shows it (§5): control and
/// direction characters dropped, cut to [CodeMapLimits.viewName] with `…`.
String viewName(String path) {
  final clean = path.replaceAll(_controlCharacters, '');
  return clean.length <= CodeMapLimits.viewName
      ? clean
      : '${clean.substring(0, CodeMapLimits.viewName - 1)}…';
}

/// A run's tone in neutral words (F7 spec §3.3, F7-Q11): what happened,
/// never a judgement of the file.
String runToneText(RunTone tone) => switch (tone) {
  RunTone.passed => 'passed its checks',
  RunTone.attention => 'passed with conditions',
  RunTone.failed => 'failed its checks',
  RunTone.external => 'stopped early',
  RunTone.unknown => 'ended (no verdict recorded)',
};

/// How long before [now] [then] was, in English: `just now`, `5 min ago`,
/// `8 h ago`, `1 day ago`, `3 days ago`. A time after [now] (a clock that
/// moved) is `just now`.
String agoText(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  if (d.inDays < 2) return '1 day ago';
  return '${d.inDays} days ago';
}

/// [text] within [maxChars], cut at the end of a line: the lines that fit,
/// then `…[N more lines: <hint>]` (`…[N more lines]` without a [hint]). A
/// first line longer than the quota is cut at its last separator that
/// fits (`, `, ` · `, ` → `, ` — `), never inside a name.
///
/// The [hint] is the view's own way to the rest (F7-REV-C3): a folder has
/// narrower paths, a file does not.
String clipAtLineEnd(String text, int maxChars, {String? hint}) {
  if (text.length <= maxChars) return text;
  String marker(int n) {
    final more = '$n more line${n == 1 ? '' : 's'}';
    return hint == null ? '…[$more]' : '…[$more: $hint]';
  }

  final lines = text.split('\n');
  var used = 0;
  var kept = 0;
  for (var i = 0; i < lines.length; i++) {
    final length = used + (kept == 0 ? 0 : 1) + lines[i].length;
    final after = lines.length - i - 1;
    final tail = after == 0 ? 0 : 1 + marker(after).length;
    if (length + tail > maxChars) break;
    used = length;
    kept++;
  }
  if (kept == 0) return _cutLine(lines.first, maxChars);
  return [...lines.take(kept), marker(lines.length - kept)].join('\n');
}

/// [line] cut at its last separator that leaves room for ` …`; cut
/// anywhere, with `…`, only when no separator fits.
String _cutLine(String line, int maxChars) {
  if (line.length <= maxChars) return line;
  if (maxChars < 1) return '';
  var cut = -1;
  if (maxChars >= 3) {
    for (final separator in const [', ', ' · ', ' → ', ' — ']) {
      final at = line.lastIndexOf(separator, maxChars - 2);
      if (at > cut) cut = at;
    }
  }
  return cut > 0
      ? '${line.substring(0, cut)} …'
      : '${line.substring(0, maxChars - 1)}…';
}

// ---------------------------------------------------------------------------
// What the views share.

String _n(int value) {
  final digits = value.abs().toString();
  final b = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) b.write(',');
    b.write(digits[i]);
  }
  return b.toString();
}

String _count(int n, String one) => '${_n(n)} ${n == 1 ? one : '${one}s'}';

String _unusual(int n) => n == 1 ? unusualName : '‹${_n(n)} unusual names›';

/// [items] (path, then what follows it) with the names that are not plain
/// left out and counted at the end, as one item.
List<String> _safeItems(Iterable<(String, String)> items) {
  final out = <String>[];
  var unusual = 0;
  for (final (path, rest) in items) {
    final name = safeName(path);
    if (name == unusualName) {
      unusual++;
    } else {
      out.add('$name$rest');
    }
  }
  if (unusual > 0) out.add(_unusual(unusual));
  return out;
}

String _folderOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '.' : path.substring(0, slash);
}

/// The deepest folder holding every one of [paths]; `.` when only the
/// project root does.
String _commonFolder(Iterable<String> paths) {
  List<String>? common;
  for (final path in paths) {
    final folder = _folderOf(path);
    final parts = folder == '.' ? const <String>[] : folder.split('/');
    if (common == null) {
      common = parts;
      continue;
    }
    var k = 0;
    while (k < common.length && k < parts.length && common[k] == parts[k]) {
      k++;
    }
    common = common.sublist(0, k);
  }
  return common == null || common.isEmpty ? '.' : common.join('/');
}

/// Folders a «+N more files in:» names before «+K more folders».
const int _moreFolders = 4;

/// What a list past [CodeMapLimits.listed] says of the [rest] (indexes
/// into [source]'s files): `+N more (code_map <folder>)` when the view of
/// the folder they share would list most of them; otherwise where they
/// are, by folder below that one, as the folder view's last line does:
/// `+56 more files in: lib/presentation/screens/auth/ (12), …`. A folder
/// view of `lib` lists its 20 most used files, not these: the hint cost a
/// turn and gave nothing back (F7-AGT-01).
String _moreHint(SourceGraph source, _Facts facts, List<int> rest) {
  final paths = [for (final f in rest) source.files[f]];
  final folder = _commonFolder(paths);
  if (folder != '.') {
    final rows = _folderCandidates(
      source,
      facts,
      folder,
    ).take(CodeMapLimits.folderRows).toSet();
    if (rest.where(rows.contains).length * 2 > rest.length) {
      return '+${_n(rest.length)} more (code_map ${viewName(folder)})';
    }
  }
  final prefix = folder == '.' ? '' : '$folder/';
  final groups = <String, int>{};
  for (final path in paths) {
    final inside = path.substring(prefix.length);
    final slash = inside.indexOf('/');
    final group = slash < 0 ? folder : '$prefix${inside.substring(0, slash)}';
    groups[group] = (groups[group] ?? 0) + 1;
  }
  final ordered = groups.entries.toList()
    ..sort((a, b) {
      final c = b.value.compareTo(a.value);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  final items = [
    for (final e in ordered.take(_moreFolders))
      '${_areaLabel(viewName(e.key))} (${_n(e.value)})',
    if (ordered.length > _moreFolders)
      '+${_count(ordered.length - _moreFolders, 'more folder')}',
  ];
  return '+${_count(rest.length, 'more file')} in: ${items.join(', ')}';
}

const _languages = {
  'dart': 'Dart',
  'py': 'Python',
  'go': 'Go',
  'rs': 'Rust',
  'blood': 'Blood',
  'java': 'Java',
  'kt': 'Kotlin',
  'kts': 'Kotlin',
  'js': 'JavaScript',
  'jsx': 'JavaScript',
  'ts': 'TypeScript',
  'tsx': 'TypeScript',
  'c': 'C',
  'h': 'C',
  'cc': 'C++',
  'cpp': 'C++',
  'hpp': 'C++',
  'asm': 'assembly',
  's': 'assembly',
  'sh': 'shell',
  'swift': 'Swift',
  'm': 'Objective-C',
  'md': 'Markdown',
};

String _extension(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
}

bool _isDart(String path) => _extension(path) == 'dart';

/// The project's root files a map names: the [listed] ones (from a
/// listing of the root: the scan keeps only source files) and the scan's
/// own at the root, but code and tests (the map lists those already),
/// hidden files, lock files and IDE files. Manifests first.
List<String> _rootNames(SourceGraph source, Iterable<String> listed) {
  final taken = <String>{};
  final names = <String>{};
  for (var i = 0; i < source.fileCount; i++) {
    final path = source.files[i];
    if (path.contains('/')) continue;
    final kind = source.kindOf(i);
    if (kind == SourceKind.code || kind == SourceKind.test) {
      taken.add(path);
    } else {
      names.add(path);
    }
  }
  for (final name in listed) {
    if (!name.contains('/')) names.add(name);
  }
  final kept =
      names
          .where(
            (n) =>
                n.isNotEmpty &&
                !taken.contains(n) &&
                !n.startsWith('.') &&
                !n.endsWith('.lock') &&
                !n.endsWith('.iml'),
          )
          .toList()
        ..sort((a, b) {
          final ma = _manifests.indexOf(a);
          final mb = _manifests.indexOf(b);
          if (ma != mb) {
            if (ma < 0) return 1;
            if (mb < 0) return -1;
            return ma - mb;
          }
          return a.compareTo(b);
        });
  return kept;
}

const _manifests = [
  'pubspec.yaml',
  'package.json',
  'pyproject.toml',
  'setup.cfg',
  'requirements.txt',
  'Cargo.toml',
  'go.mod',
  'pom.xml',
  'build.gradle',
  'build.gradle.kts',
  'settings.gradle',
  'settings.gradle.kts',
  'CMakeLists.txt',
  'Makefile',
  'Package.swift',
];

/// What the views know of a graph beyond its index: the files each file
/// imports and the code files most used, worked out once per graph.
class _Facts {
  _Facts(this.source, this.blast)
    : uses = List.generate(source.fileCount, (_) => <int>[]) {
    for (var a = 0; a < source.arcCount; a++) {
      uses[source.importerOf(a)].add(source.importedOf(a));
    }
    for (final u in uses) {
      u.sort();
    }
  }

  static _Facts of(SourceGraph source, BlastIndex blast) {
    final cached = _cache[source];
    if (cached != null && identical(cached.blast, blast)) return cached;
    return _cache[source] = _Facts(source, blast);
  }

  static final _cache = Expando<_Facts>('code map facts');

  final SourceGraph source;
  final BlastIndex blast;

  /// The project files each file imports, ascending.
  final List<List<int>> uses;

  bool isTest(int f) => source.kindOf(f) == SourceKind.test;

  /// Files that are not tests and import [f] within two imports.
  int usedBy(int f) => blast.radiusOf(f).withinTwo;

  /// Tests that import [f] directly.
  List<int> directTests(int f) => [
    for (final i in blast.importersOf(f))
      if (isTest(i)) i,
  ];

  int directFiles(int f) => blast.importersOf(f).length - directTests(f).length;

  /// Most used first, then by path.
  int byUse(int a, int b) {
    final c = usedBy(b).compareTo(usedBy(a));
    return c != 0 ? c : a.compareTo(b);
  }

  /// The code files used by some other, most used first.
  late final List<int> mostUsed = [
    for (var f = 0; f < source.fileCount; f++)
      if (source.kindOf(f) == SourceKind.code && usedBy(f) > 0) f,
  ]..sort(byUse);

  /// The files that are not tests and import [f] within two imports: the
  /// direct ones first, then the others, each most used first. The same
  /// walk as [BlastIndex]: through tests too, counting only the others.
  List<int> dependents(int f) {
    final seen = <int>{f};
    final direct = <int>[];
    final second = <int>[];
    final level = <int>[];
    for (final i in blast.importersOf(f)) {
      if (seen.add(i)) {
        level.add(i);
        if (!isTest(i)) direct.add(i);
      }
    }
    for (final x in level) {
      for (final i in blast.importersOf(x)) {
        if (seen.add(i) && !isTest(i)) second.add(i);
      }
    }
    return [...direct..sort(byUse), ...second..sort(byUse)];
  }

  /// The «used by» of a file, or null when nothing uses it: `used by N
  /// files (M direct) + T tests`, `used by T tests`.
  String? usedByText(int f, {String separator = ' '}) {
    final within = usedBy(f);
    final tests = directTests(f).length;
    if (within == 0 && tests == 0) return null;
    final testText = _count(tests, 'test');
    if (within == 0) return 'used by$separator$testText';
    final files = '${_count(within, 'file')} (${_n(directFiles(f))} direct)';
    return tests == 0
        ? 'used by$separator$files'
        : 'used by$separator$files + $testText';
  }
}

/// `agents wrote it 17 h ago (passed its checks)`, `agents wrote it 3
/// times; last 1 day ago (stopped early)`.
String _runsText(FileRunStats stats, DateTime now) {
  final ended = stats.lastEndedAt;
  final when = ended == null ? '' : ' ${agoText(ended, now)}';
  final tone = runToneText(stats.last.tone);
  return stats.runs == 1
      ? 'agents wrote it$when ($tone)'
      : 'agents wrote it ${_n(stats.runs)} times; last$when ($tone)';
}

String _linesText(int lines) =>
    lines == tooLargeToCount ? '> 512 KB' : _count(lines, 'line');

// ---------------------------------------------------------------------------
// The map in the context (§4.1).

/// What the map in the context shows (F7 spec §4.1), within
/// [CodeMapLimits.brief]: complete (every code file with what it imports,
/// the tests, the root) when that fits, by areas otherwise.
///
/// [rootFiles] are the names a listing of the project's root gives (the
/// scan keeps source files only: `pubspec.yaml` is not in it). With
/// [tool], the map by areas ends with the rule that points at `code_map`
/// (D17), where the scan reads Dart imports. Never the runs (F7-Q11).
String codeMapBrief(
  SourceGraph source,
  BlastIndex blast, {
  bool tool = false,
  Iterable<String> rootFiles = const [],
}) => _BriefPlan.of(source, blast, tool: tool, rootFiles: rootFiles).text;

/// The rule at the end of the map by areas (D17).
const String _rule =
    "If this map doesn't show where to look, code_map a folder.";

/// How much of each list the map by areas shows, from the roomiest down.
typedef _Shape = ({
  int folders,
  int alsoCounted,
  int alsoNamed,
  int elsewhere,
  int mostUsed,
});

const List<_Shape> _shapes = [
  (folders: 8, alsoCounted: 3, alsoNamed: 3, elsewhere: 6, mostUsed: 4),
  (folders: 8, alsoCounted: 2, alsoNamed: 2, elsewhere: 4, mostUsed: 4),
  (folders: 6, alsoCounted: 2, alsoNamed: 2, elsewhere: 3, mostUsed: 3),
  (folders: 6, alsoCounted: 1, alsoNamed: 2, elsewhere: 2, mostUsed: 3),
  (folders: 4, alsoCounted: 1, alsoNamed: 1, elsewhere: 2, mostUsed: 2),
  (folders: 4, alsoCounted: 0, alsoNamed: 0, elsewhere: 0, mostUsed: 2),
  (folders: 3, alsoCounted: 0, alsoNamed: 0, elsewhere: 0, mostUsed: 1),
];

/// The map and how it came out: complete, or which [_Shape] of areas.
class _BriefPlan {
  _BriefPlan(this.text, {this.shape, this.areas = const []});

  factory _BriefPlan.of(
    SourceGraph source,
    BlastIndex blast, {
    required bool tool,
    required Iterable<String> rootFiles,
  }) {
    final facts = _Facts.of(source, blast);
    final complete = _complete(source, facts, rootFiles);
    if (complete.length <= CodeMapLimits.brief) return _BriefPlan(complete);
    final areas = codeAreas(source);
    final rule = tool && blast.available ? _rule : null;
    final room = CodeMapLimits.brief - (rule == null ? 0 : rule.length + 1);
    String withRule(String text) => rule == null ? text : '$text\n$rule';
    for (final shape in _shapes) {
      final text = _byAreas(source, facts, areas, shape);
      if (text.length <= room) {
        return _BriefPlan(withRule(text), shape: shape, areas: areas);
      }
    }
    final last = _shapes.last;
    return _BriefPlan(
      withRule(
        clipAtLineEnd(_byAreas(source, facts, areas, last), room, hint: null),
      ),
      shape: last,
      areas: areas,
    );
  }

  final String text;

  /// Null for the complete map.
  final _Shape? shape;
  final List<CodeArea> areas;

  bool get complete => shape == null;
}

/// Code files that import others in import order (an importer before what
/// it imports, ties by path), then those that import nothing, by path.
List<int> _importOrder(SourceGraph source, _Facts facts, List<int> code) {
  final isCode = {for (final f in code) f};
  final pending = <int, int>{
    for (final f in code)
      f: facts.blast.importersOf(f).where(isCode.contains).length,
  };
  final ready = SplayTreeSet<int>.of([
    for (final MapEntry(key: f, value: n) in pending.entries)
      if (n == 0) f,
  ]);
  final order = <int>[];
  final done = <int>{};
  while (done.length < code.length) {
    if (ready.isEmpty) {
      // Un ciclo: lo apre il primo file per path fra quelli rimasti.
      ready.add(code.firstWhere((f) => !done.contains(f)));
    }
    final f = ready.first;
    ready.remove(f);
    if (!done.add(f)) continue;
    order.add(f);
    for (final t in facts.uses[f]) {
      if (!isCode.contains(t) || done.contains(t)) continue;
      final left = pending[t]! - 1;
      pending[t] = left;
      if (left <= 0) ready.add(t);
    }
  }
  return [
    for (final f in order)
      if (facts.uses[f].isNotEmpty) f,
    for (final f in code)
      if (facts.uses[f].isEmpty) f,
  ];
}

String _complete(SourceGraph source, _Facts facts, Iterable<String> rootFiles) {
  final code = <int>[];
  final tests = <int>[];
  for (var f = 0; f < source.fileCount; f++) {
    switch (source.kindOf(f)) {
      case SourceKind.code:
        code.add(f);
      case SourceKind.test:
        tests.add(f);
      case _:
        break;
    }
  }
  final arrows = source.readsImports;
  String targets(int f) {
    final names = _safeItems([
      for (final t in facts.uses[f]) (source.files[t], ''),
    ]);
    return names.isEmpty ? '' : ' → ${names.join(', ')}';
  }

  final b = StringBuffer(
    'CODE MAP (${_count(code.length, 'code file')}'
    '${arrows ? '; "a → b" = a imports b' : ''}'
    '${source.truncated ? '; TRUNCATED at ${_n(source.fileCount)} files' : ''}):',
  );
  var unusual = 0;
  for (final f in _importOrder(source, facts, code)) {
    final name = safeName(source.files[f]);
    if (name == unusualName) {
      unusual++;
      continue;
    }
    b.write('\n- $name${targets(f)}');
    // Già oltre il tetto: la mappa sarà per aree, inutile finire.
    if (b.length > CodeMapLimits.brief) return b.toString();
  }
  if (unusual > 0) b.write('\n- ${_unusual(unusual)}');
  if (!arrows) b.write('\nImports are read only for Dart: no arrows here.');
  final testItems = _safeItems([
    for (final t in tests) (source.files[t], targets(t)),
  ]);
  if (testItems.isNotEmpty) b.write('\nTests: ${testItems.join(' · ')}');
  final root = _rootNames(source, rootFiles);
  if (root.isNotEmpty) {
    final shown = _safeItems([
      for (final name in root.take(CodeMapLimits.listed)) (name, ''),
    ]);
    final more = root.length - CodeMapLimits.listed;
    b.write(
      '\nRoot: ${[...shown, if (more > 0) '+${_n(more)} more'].join(', ')}',
    );
  }
  return b.toString();
}

String _areaLabel(String folder) => folder == '.' ? './' : '$folder/';

/// `lib/data/ (51)` for each of [areas], the folders that are not plain
/// left out and counted at the end.
List<String> _areaItems(Iterable<CodeArea> areas) {
  final out = <String>[];
  var unusual = 0;
  for (final a in areas) {
    if (a.folder != '.' && safeName(a.folder) == unusualName) {
      unusual++;
    } else {
      out.add('${_areaLabel(a.folder)} (${_n(a.files.length)})');
    }
  }
  if (unusual > 0) out.add(_unusual(unusual));
  return out;
}

/// `a (64 files), b (52), …`: [files] with how many use each, the unit
/// said once.
List<String> _usedItems(SourceGraph source, _Facts facts, List<int> files) =>
    _safeItems([
      for (var k = 0; k < files.length; k++)
        (
          source.files[files[k]],
          k == 0
              ? ' (${_count(facts.usedBy(files[k]), 'file')})'
              : ' (${_n(facts.usedBy(files[k]))})',
        ),
    ]);

String _byAreas(
  SourceGraph source,
  _Facts facts,
  List<CodeArea> areas,
  _Shape shape,
) {
  final codeCount = areas.fold<int>(0, (n, a) => n + a.files.length);
  final imports = source.readsImports
      ? ', ${_count(source.arcCount, 'Dart import')} (counts are lower bounds)'
      : '';
  final truncated = source.truncated
      ? ' (TRUNCATED at ${_n(source.fileCount)} files)'
      : '';
  final lines = <String>[
    'CODE MAP: ${_count(codeCount, 'code file')} in '
        '${_count(areas.length, 'folder')}$imports$truncated.',
    'Folders: ${_areaItems(areas.take(shape.folders)).join(', ')}',
  ];
  final rest = areas.skip(shape.folders).toList();
  if (rest.isNotEmpty) lines.add(_restLine(rest, shape));
  if (!source.readsImports) {
    lines.add('Imports are read only for Dart: no arrows here.');
  } else {
    final top = facts.mostUsed.take(shape.mostUsed).toList();
    if (top.isNotEmpty) {
      lines.add('Most used: ${_usedItems(source, facts, top).join(', ')}');
    }
  }
  return lines.join('\n');
}

/// The areas past the first ones, compact: the folder most of them share
/// («Also in lib/presentation/screens/: order (11), cloud (10), …»), the
/// others with their full path («Elsewhere: lib/core/ (10), …»).
String _restLine(List<CodeArea> rest, _Shape shape) {
  if (shape.alsoCounted + shape.alsoNamed + shape.elsewhere == 0) {
    return '+${_count(rest.length, 'more folder')}';
  }
  // Il gruppo: la cartella (non la radice) che tiene più aree, almeno 2;
  // a pari aree quella con più file, poi per path.
  final byParent = <String, List<CodeArea>>{};
  for (final a in rest) {
    final parent = _folderOf(a.folder);
    if (a.folder == '.' || parent == '.' || safeName(parent) == unusualName) {
      continue;
    }
    (byParent[parent] ??= []).add(a);
  }
  String? parent;
  var group = const <CodeArea>[];
  int filesOf(List<CodeArea> areas) =>
      areas.fold<int>(0, (n, a) => n + a.files.length);
  for (final MapEntry(:key, :value) in byParent.entries) {
    if (value.length < 2) continue;
    final better = value.length != group.length
        ? value.length > group.length
        : filesOf(value) != filesOf(group)
        ? filesOf(value) > filesOf(group)
        : key.compareTo(parent!) < 0;
    if (better) {
      parent = key;
      group = value;
    }
  }

  final parts = <String>[];
  if (parent != null) {
    final items = <String>[];
    var unusual = 0;
    var listed = 0;
    for (final a in group) {
      if (safeName(a.folder) == unusualName) {
        unusual++;
        continue;
      }
      if (listed >= shape.alsoCounted + shape.alsoNamed) continue;
      final leaf = a.folder.substring(parent.length + 1);
      items.add(
        listed < shape.alsoCounted ? '$leaf (${_n(a.files.length)})' : leaf,
      );
      listed++;
    }
    final more = group.length - listed - unusual;
    if (unusual > 0) items.add(_unusual(unusual));
    if (more > 0) items.add('+${_n(more)} more');
    parts.add('Also in $parent/: ${items.join(', ')}');
  }
  final others = [
    for (final a in rest)
      if (!group.contains(a)) a,
  ];
  if (others.isNotEmpty) {
    final items = _areaItems(others.take(shape.elsewhere));
    final more = others.length - shape.elsewhere;
    if (more > 0) items.add('+${_n(more)} more');
    parts.add('${parts.isEmpty ? 'Also' : 'Elsewhere'}: ${items.join(', ')}');
  }
  return parts.join('. ');
}

// ---------------------------------------------------------------------------
// code_map without a path (§3.3).

/// `code_map` without a path (F7 spec §3.3), within [CodeMapLimits.beyond]
/// and [maxChars]: with the map in the context ([briefInContext]), only
/// what it lacks — the folders and the most used past the ones it shows,
/// the tests when it is by areas, the packages, the files agent [runs]
/// wrote — after `Beyond the CODE MAP in your context:`. Without it,
/// everything, after the call. [rootFiles] as for [codeMapBrief], so the
/// map it compares with is the one in the context.
String codeMapBeyond(
  SourceGraph source,
  BlastIndex blast, {
  bool briefInContext = true,
  Iterable<String> rootFiles = const [],
  ProjectRunOverlay? runs,
  DateTime? now,
  int maxChars = CodeMapLimits.beyond,
}) {
  final facts = _Facts.of(source, blast);
  final plan = briefInContext
      ? _BriefPlan.of(source, blast, tool: true, rootFiles: rootFiles)
      : null;
  final lines = <String>[
    plan == null
        ? 'code_map (no path):'
        : 'Beyond the CODE MAP in your context:',
  ];

  final kinds = List<int>.filled(SourceKind.values.length, 0);
  for (var f = 0; f < source.fileCount; f++) {
    kinds[source.kindOf(f).index]++;
  }
  final counts = [
    '${_n(kinds[SourceKind.code.index])} code',
    if (kinds[SourceKind.test.index] > 0)
      _count(kinds[SourceKind.test.index], 'test'),
    if (kinds[SourceKind.doc.index] > 0)
      _count(kinds[SourceKind.doc.index], 'doc'),
    if (kinds[SourceKind.platform.index] > 0)
      '${_n(kinds[SourceKind.platform.index])} platform',
  ];
  lines.add(
    'Files: ${counts.join(', ')}'
    '${source.truncated ? ' (TRUNCATED at ${_count(source.fileCount, 'file')}, first in path order)' : ''}. '
    '${source.readsImports ? 'Counts are lower bounds (only Dart imports are read).' : 'Imports are read only for Dart files.'}',
  );

  // Cartelle: quelle oltre la mappa, o tutte senza.
  if (plan == null || !plan.complete) {
    final areas = plan?.areas ?? codeAreas(source);
    final skip = plan?.shape?.folders ?? 0;
    final rest = areas.skip(skip).toList();
    if (rest.isNotEmpty) {
      final items = _areaItems(rest.take(12));
      if (rest.length > 12) items.add('+${_n(rest.length - 12)} more');
      lines.add(
        '${skip > 0 ? 'More folders' : 'Folders'}: ${items.join(', ')}',
      );
    }
  }

  if (source.readsImports) {
    final skip = plan?.shape?.mostUsed ?? 0;
    final top = facts.mostUsed.skip(skip).take(CodeMapLimits.listed).toList();
    if (top.isNotEmpty) {
      final items = _usedItems(source, facts, top);
      lines.add('${skip > 0 ? 'More used' : 'Most used'}: ${items.join(', ')}');
    }
  }

  if (plan == null || !plan.complete) {
    // Prima i test che usano file del progetto, i più collegati per primi:
    // dicono quale test guarda cosa.
    final tests =
        [
          for (var f = 0; f < source.fileCount; f++)
            if (source.kindOf(f) == SourceKind.test) f,
        ]..sort((a, b) {
          final c = facts.uses[b].length.compareTo(facts.uses[a].length);
          return c != 0 ? c : a.compareTo(b);
        });
    if (tests.isNotEmpty) {
      lines.add('Tests:');
      var unusual = 0;
      for (final t in tests.take(CodeMapLimits.listed)) {
        final name = safeName(source.files[t]);
        if (name == unusualName) {
          unusual++;
          continue;
        }
        final targets = facts.uses[t];
        final items = _safeItems([
          for (final u in targets.take(CodeMapLimits.listed))
            (source.files[u], ''),
        ]);
        if (targets.length > CodeMapLimits.listed) {
          items.add('+${_n(targets.length - CodeMapLimits.listed)} more');
        }
        lines.add('  $name${items.isEmpty ? '' : ' → ${items.join(', ')}'}');
      }
      if (unusual > 0) lines.add('  ${_unusual(unusual)}');
      if (tests.length > CodeMapLimits.listed) {
        lines.add('  +${_n(tests.length - CodeMapLimits.listed)} more');
      }
    }
  }

  final users = List<int>.filled(source.libraries.length, 0);
  for (var f = 0; f < source.fileCount; f++) {
    for (final l in source.librariesOf(f)) {
      users[l]++;
    }
  }
  final packages =
      [
        for (var l = 0; l < source.libraries.length; l++)
          if (!source.libraries[l].startsWith('dart:') && users[l] > 0) l,
      ]..sort((a, b) {
        final c = users[b].compareTo(users[a]);
        return c != 0 ? c : source.libraries[a].compareTo(source.libraries[b]);
      });
  if (packages.isNotEmpty) {
    final items = _safeItems([
      for (var k = 0; k < packages.length && k < 10; k++)
        (
          source.libraries[packages[k]],
          k == 0
              ? ' (${_count(users[packages[k]], 'file')})'
              : ' (${_n(users[packages[k]])})',
        ),
    ]);
    if (packages.length > 10) items.add('+${_n(packages.length - 10)} more');
    lines.add('Packages: ${items.join(', ')}');
  }

  if (runs != null) {
    final written =
        <(int, FileRunStats)>[
          for (var f = 0; f < source.fileCount; f++)
            if (runs.ofFile(f) case final stats?) (f, stats),
        ]..sort((a, b) {
          final ea = a.$2.lastEndedAt;
          final eb = b.$2.lastEndedAt;
          if (ea != eb) {
            if (ea == null) return 1;
            if (eb == null) return -1;
            final c = eb.compareTo(ea);
            if (c != 0) return c;
          }
          return a.$1.compareTo(b.$1);
        });
    if (written.isNotEmpty) {
      final clock = now ?? DateTime.now().toUtc();
      lines.add('Recently written by agent runs:');
      var unusual = 0;
      for (final (f, stats) in written.take(5)) {
        final name = safeName(source.files[f]);
        if (name == unusualName) {
          unusual++;
          continue;
        }
        lines.add('  $name — ${_runsText(stats, clock)}');
      }
      if (unusual > 0) lines.add('  ${_unusual(unusual)}');
    }
  }

  final cap = maxChars < CodeMapLimits.beyond ? maxChars : CodeMapLimits.beyond;
  return clipAtLineEnd(lines.join('\n'), cap, hint: 'code_map a folder');
}

// ---------------------------------------------------------------------------
// A folder (§3.4).

/// The files under [folder] (project-relative, no trailing slash) that a
/// folder view shows as rows, in its order: code before tests, the most
/// used first, then by path; at most [CodeMapLimits.folderRows]. Their
/// line counts are what a caller reads before [codeMapFolder]. A folder
/// with neither code nor tests shows what it has.
List<int> codeMapFolderRows(
  SourceGraph source,
  BlastIndex blast,
  String folder,
) => _folderCandidates(
  source,
  _Facts.of(source, blast),
  folder,
).take(CodeMapLimits.folderRows).toList();

List<int> _folderFiles(SourceGraph source, String folder) {
  if (folder == '.' || folder.isEmpty) {
    return [for (var f = 0; f < source.fileCount; f++) f];
  }
  final prefix = '$folder/';
  return [
    for (var f = 0; f < source.fileCount; f++)
      if (source.files[f].startsWith(prefix)) f,
  ];
}

List<int> _folderCandidates(SourceGraph source, _Facts facts, String folder) {
  final under = _folderFiles(source, folder);
  final rows = [
    for (final f in under)
      if (source.kindOf(f) == SourceKind.code ||
          source.kindOf(f) == SourceKind.test)
        f,
  ];
  final candidates = rows.isEmpty ? under : rows;
  return candidates..sort((a, b) {
    final ta = facts.isTest(a) ? 1 : 0;
    final tb = facts.isTest(b) ? 1 : 0;
    return ta != tb ? ta - tb : facts.byUse(a, b);
  });
}

/// `code_map` on [folder] (F7 spec §3.4), within [CodeMapLimits.folder]
/// and [maxChars]: the call, the folder's counts, then a row per file
/// ([codeMapFolderRows]) with its full path, its [lines], `uses K`, `used
/// by N files (M direct) + T tests`, its import cycle and the agent
/// [runs] that wrote it; the rest by subfolder.
String codeMapFolder(
  SourceGraph source,
  BlastIndex blast,
  String folder, {
  Map<int, int> lines = const {},
  ProjectRunOverlay? runs,
  DateTime? now,
  int maxChars = CodeMapLimits.folder,
}) {
  final facts = _Facts.of(source, blast);
  final shown = folder.isEmpty ? '.' : folder;
  final under = _folderFiles(source, shown);
  final kinds = List<int>.filled(SourceKind.values.length, 0);
  for (final f in under) {
    kinds[source.kindOf(f).index]++;
  }
  final counts = [
    if (kinds[SourceKind.code.index] > 0)
      _count(kinds[SourceKind.code.index], 'code file'),
    if (kinds[SourceKind.test.index] > 0)
      _count(kinds[SourceKind.test.index], 'test'),
    if (kinds[SourceKind.doc.index] > 0)
      _count(kinds[SourceKind.doc.index], 'doc'),
    if (kinds[SourceKind.platform.index] > 0)
      _count(kinds[SourceKind.platform.index], 'platform file'),
  ];
  final out = <String>[
    'code_map ${viewName(shown)}:',
    '${_areaLabel(viewName(shown))} — '
        '${counts.isEmpty ? 'no files the scan lists' : counts.join(', ')}. '
        '${source.readsImports ? 'Counts are lower bounds (only Dart imports are read).' : 'Imports are read only for Dart files.'}',
  ];
  final candidates = _folderCandidates(source, facts, shown);
  final clock = now ?? DateTime.now().toUtc();
  String row(int f) {
    final cycle = blast.radiusOf(f).cycleSize;
    final parts = <String>[
      if (lines[f] case final n?) _linesText(n),
      if (facts.uses[f].isNotEmpty) 'uses ${_n(facts.uses[f].length)}',
      ?facts.usedByText(f),
      if (cycle > 1) 'in an import cycle of ${_count(cycle, 'file')}',
      if (runs?.ofFile(f) case final stats?) _runsText(stats, clock),
    ];
    return '  ${viewName(source.files[f])}'
        '${parts.isEmpty ? '' : ' — ${parts.join(' · ')}'}';
  }

  String? restLine(List<int> rest) {
    if (rest.isEmpty) return null;
    final prefix = shown == '.' ? '' : '$shown/';
    final groups = <String, int>{};
    for (final f in rest) {
      final inside = source.files[f].substring(prefix.length);
      final slash = inside.indexOf('/');
      final group = slash < 0 ? shown : '$prefix${inside.substring(0, slash)}';
      groups[group] = (groups[group] ?? 0) + 1;
    }
    final ordered = groups.entries.toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    final items = [
      for (final e in ordered.take(CodeMapLimits.listed))
        '${_areaLabel(viewName(e.key))} (${_n(e.value)})',
      if (ordered.length > CodeMapLimits.listed)
        '+${_count(ordered.length - CodeMapLimits.listed, 'more folder')}',
    ];
    return '+${_count(rest.length, 'more file')} in: ${items.join(', ')}';
  }

  // Tante righe quante ne stanno con la riga del resto: un taglio a fine
  // testo perderebbe proprio quella, che dice dove sono gli altri file.
  final cap = maxChars < CodeMapLimits.folder ? maxChars : CodeMapLimits.folder;
  final rows = [
    for (final f in candidates.take(CodeMapLimits.folderRows)) row(f),
  ];
  var text = '';
  for (var k = rows.length; k >= 0; k--) {
    text = [
      ...out,
      ...rows.take(k),
      ?restLine(candidates.skip(k).toList()),
    ].join('\n');
    if (text.length <= cap) return text;
  }
  return clipAtLineEnd(text, cap, hint: 'code_map a narrower path');
}

// ---------------------------------------------------------------------------
// A file (§3.5).

/// A file the map has nothing to say about, in one line (F7 spec §3.2):
/// `pubspec.yaml — 64 lines, not code: read_file it.`.
String codeMapNotCode(String path, {int? lines}) =>
    '${viewName(path)} — '
    '${lines == null ? '' : '${_linesText(lines)}, '}not code: read_file it.';

/// The «used by» of [file] in the views: `used by N files (M direct) + T
/// tests`, `used by T tests`; null when nothing imports it.
String? codeMapUsedBy(SourceGraph source, BlastIndex blast, int file) =>
    _Facts.of(source, blast).usedByText(file);

/// `code_map` on [file], an index into [source]'s files (F7 spec §3.5),
/// within [CodeMapLimits.file] and [maxChars]: the call, the file's
/// [lines] and language, what it `uses`, who it is `used by` (the direct
/// ones first, at most [CodeMapLimits.listed], the most used first), the
/// tests that import it, its packages, its import cycle and the agent
/// [runs] that wrote it. A document is one line ([codeMapNotCode]).
///
/// A Dart file with its [outline] (or [outlineTooLarge]) opens with
/// `Public API:`, at most [CodeMapLimits.publicApi], within
/// [CodeMapLimits.fileWithApi]: a cut loses the lists, never the API
/// (F7-ENG-07).
String codeMapFile(
  SourceGraph source,
  BlastIndex blast,
  int file, {
  int? lines,
  ProjectRunOverlay? runs,
  DateTime? now,
  List<OutlineEntry>? outline,
  bool outlineTooLarge = false,
  int maxChars = CodeMapLimits.fileWithApi,
}) {
  final path = source.files[file];
  final kind = source.kindOf(file);
  if (kind == SourceKind.doc) return codeMapNotCode(path, lines: lines);
  final facts = _Facts.of(source, blast);
  final dart = _isDart(path);
  final language = _languages[_extension(path)] ?? 'source';
  final what = switch (kind) {
    SourceKind.test => '$language test',
    SourceKind.platform => '$language (platform runner)',
    _ => language,
  };
  final out = <String>[
    'code_map ${viewName(path)}:',
    '${viewName(path)} — ${lines == null ? '' : '${_linesText(lines)}, '}$what. '
        '${dart ? 'Counts are lower bounds.' : 'Imports are read only for Dart files.'}',
  ];
  final withApi = dart && (outline != null || outlineTooLarge);
  final limit = withApi ? CodeMapLimits.fileWithApi : CodeMapLimits.file;
  final cap = maxChars < limit ? maxChars : limit;
  // Un file non ha path più stretti: un taglio perde gli elenchi, e chi
  // lo usa lo trova un grep del suo nome (F7-REV-C3).
  final hint = dart
      ? 'grep "${viewName(path.substring(path.lastIndexOf('/') + 1))}" '
            'for its importers'
      : null;
  if (withApi) {
    const head = 'Public API:';
    if (outlineTooLarge) {
      out.add('$head file too large; read_file with ranges');
    } else if (outline!.isEmpty) {
      out.add('$head none');
    } else {
      // In testa e dentro il suo tetto: quello che resta della quota va
      // agli elenchi, che un taglio perde per primi. Il segno del taglio
      // ha il suo posto: senza, un'API che riempiva la quota perdeva la
      // sua ultima riga («…+N members: read_file …») sotto il segno degli
      // elenchi (TQ-04).
      final used = out.fold(0, (n, l) => n + l.length + 1);
      final mark = '\n…[99 more lines${hint == null ? '' : ': $hint'}]';
      final room =
          math.min(CodeMapLimits.publicApi, cap - used - mark.length) -
          head.length -
          1;
      out.add('$head\n${outlineText(outline, maxChars: room)}');
    }
  }
  if (dart) {
    final uses = [...facts.uses[file]]..sort(facts.byUse);
    if (uses.isNotEmpty) {
      final shown = uses.take(CodeMapLimits.listed).toList();
      final items = [
        for (final u in shown) viewName(source.files[u]),
        if (uses.length > shown.length)
          _moreHint(source, facts, uses.skip(shown.length).toList()),
      ];
      out.add('uses: ${items.join(', ')}');
    }
    if (facts.usedByText(file, separator: ': ') case final used?) {
      out.add(used);
      final dependents = facts.dependents(file);
      final shown = dependents.take(CodeMapLimits.listed).toList();
      for (final d in shown) {
        out.add('  ${viewName(source.files[d])}');
      }
      if (dependents.length > shown.length) {
        out.add(
          '  ${_moreHint(source, facts, dependents.skip(shown.length).toList())}',
        );
      }
    }
    final tests = facts.directTests(file);
    if (tests.isNotEmpty) {
      final shown = tests.take(CodeMapLimits.listed).toList();
      out.add(
        'tests: ${[for (final t in shown) viewName(source.files[t]), if (tests.length > shown.length) '+${_n(tests.length - shown.length)} more'].join(', ')}',
      );
    }
    final packages = [
      for (final l in source.librariesOf(file))
        if (!source.libraries[l].startsWith('dart:')) source.libraries[l],
    ];
    if (packages.isNotEmpty) {
      out.add('packages: ${packages.map(viewName).join(', ')}');
    }
    final cycle = blast.radiusOf(file).cycleSize;
    if (cycle > 1) out.add('in an import cycle of ${_count(cycle, 'file')}');
  }
  if (runs?.ofFile(file) case final stats?) {
    out.add(_runsText(stats, now ?? DateTime.now().toUtc()));
  }
  return clipAtLineEnd(out.join('\n'), cap, hint: hint);
}
