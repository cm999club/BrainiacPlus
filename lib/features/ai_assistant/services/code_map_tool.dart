/// The `code_map` tool (F7 spec §3.2, §3.6–§3.8): a path normalised and
/// kept inside the project, the view that fits it, and a session per run
/// that waits for the scan once, keeps it fresh from [SourceChanges],
/// answers a repeat with a pointer and stops at the segment's caps. Pure
/// Dart: the MCP server and the eval harness build the same tool.
///
/// Testo per il modello in inglese (D6), path interi (F7-Q5), mai
/// «again»/«later» in una risposta che vale per tutta l'esecuzione
/// (F7-Q4).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../../../core/graph/blast_radius.dart';
import '../../../core/graph/dart_import_resolver.dart';
import '../../../core/graph/dart_outline.dart';
import '../../../core/graph/source_changes.dart';
import '../../../core/graph/source_graph.dart';
import '../../../core/graph/source_graph_scanner.dart';
import '../../dashboard/services/project_run_overlay.dart';
import '../models/agent_tool_call.dart';
import '../models/execution_policy.dart' show isInside, resolveWithin;
import 'code_graph_access.dart';
import 'code_map_text.dart';
import 'type_api_notes.dart' show TypeApiLimits;

/// What a call cost a run, per segment (F7 spec §3.6).
abstract final class CodeMapSessionLimits {
  /// Calls answered; the next one gets [limitText].
  static const int calls = 4;

  /// Characters answered.
  static const int chars = 6000;

  /// Below this many characters left, the next call gets [limitText]: a
  /// view cut that short would show a header and nothing else.
  static const int minAnswer = 200;

  /// Names an ambiguous path lists.
  static const int ambiguous = 4;
}

/// The answer to a call past [CodeMapSessionLimits].
const String codeMapLimitText =
    'Map limit for this run reached: read_file what you need.';

/// What ends the third `code_map` in a row without a read or a write.
const String codeMapNudgeText = 'You have the map: read_file what you need.';

/// A repeat's answer (§3.6), after its [echo] (`code_map lib/game`): the
/// call is named, not its step — the model never sees step numbers, and
/// the earlier answer starts with the same words.
String codeMapRepeatText(String echo) =>
    '$echo: unchanged since your earlier $echo, still above.';

final _repeat = RegExp(
  r'^(code_map [^\n]*): unchanged since your earlier \1, still above\.$',
  multiLine: true,
);

/// Whether [output] is a repeat's answer ([codeMapRepeatText]), nudge or
/// not.
bool isCodeMapRepeat(String output) =>
    _repeat.matchAsPrefix(output.split('\n').first) != null;

/// A run without a session: the sandbox (D16), or one already over.
const String codeMapNotAvailableText = 'code_map is not available in this run.';

/// The scan is still running and the run waited for it once.
const String codeMapNotReadyText =
    "Code map not ready: the project's scan is still running. "
    'Use list_dir and grep in this run.';

/// The share of one turn a `code_map` answer may take (F7 spec §3.7,
/// F7-Q10): a quarter of `AgenticRunner.turnCap(maxContextChars)`, less
/// 100, so it fits next to three large reads. At 24,000: 1,400.
int codeMapTurnQuota(int maxContextChars) =>
    math.max(6000, maxContextChars ~/ 4) ~/ 4 - 100;

/// Which answer a call got.
enum CodeMapView {
  /// No path: what the map in the context lacks (or all of it).
  overview,
  folder,
  file,

  /// A file the map has nothing to say about: `read_file it`.
  notCode,

  /// The same call as at an earlier step that is still in the context.
  repeat,

  /// Past the segment's calls or characters.
  limit,
  notReady,
  unavailable,

  /// Outside the project, a dependency, or in a hidden subtree.
  refused,
  notFound,
  ambiguous,
}

/// One `code_map` answer: what the model reads and how it went.
class CodeMapAnswer {
  const CodeMapAnswer({
    required this.ok,
    required this.text,
    required this.view,
    this.fingerprint,
  });

  final bool ok;
  final String text;
  final CodeMapView view;

  /// The fingerprint of the graph it was read from; null when none was.
  final String? fingerprint;
}

/// A path as the model wrote it, made project-relative: [relative] (null
/// for no path: the overview), or the [refusal] to answer.
class CodeMapPathInput {
  const CodeMapPathInput._({this.relative, this.refusal});

  final String? relative;
  final String? refusal;
}

/// [raw] normalised against [root] (F7 spec §3.2): nothing, `.`, `./` and
/// the root itself are no path; `package:<packageName>/x` is `lib/x`;
/// `:line[:column]` goes; an absolute path inside the root becomes
/// relative; `./`, a trailing `/` and `\` separators go. Outside the root,
/// or another package: the refusal. The project's own name is left to the
/// caller, which knows whether a folder has it.
CodeMapPathInput codeMapPathOf(
  String? raw, {
  required String root,
  String? packageName,
}) {
  var s = (raw ?? '').trim().replaceAll(r'\', '/');
  if (s.isEmpty) return const CodeMapPathInput._();
  if (s.startsWith('package:')) {
    final rest = s.substring('package:'.length);
    final slash = rest.indexOf('/');
    final name = slash < 0 ? rest : rest.substring(0, slash);
    if (packageName == null || name != packageName) {
      return CodeMapPathInput._(
        refusal:
            '${viewName(raw!.trim())} is a dependency, not a project file.',
      );
    }
    s = slash < 0 ? 'lib' : 'lib/${rest.substring(slash + 1)}';
  }
  s = s.replaceFirst(RegExp(r':\d+(:\d+)?$'), '');
  final base = p.normalize(p.absolute(root));
  final resolved = resolveWithin(base, s);
  if (!isInside(base, resolved)) {
    return CodeMapPathInput._(
      refusal: 'Refused: "${viewName(raw!.trim())}" is outside the project.',
    );
  }
  final relative = p.relative(resolved, from: base);
  return relative == '.'
      ? const CodeMapPathInput._()
      : CodeMapPathInput._(relative: relative);
}

/// What is at a path on disk.
enum DiskKind { file, folder, none }

/// What the tool reads of the disk besides the scan: whether a path is a
/// file or a folder (a `pubspec.yaml` the scan does not list), a file's
/// lines, a small text (the pubspec's name), a folder's files (the root's,
/// for the map's «Root:» line).
abstract interface class CodeMapDisk {
  /// Whether [absolutePath], inside [root] as text, stays inside it on
  /// disk: the deepest part of it that exists, its links resolved, is
  /// under [root]'s real path. A path through a linked folder that leads
  /// out does not, whether its last part exists or not.
  Future<bool> staysInside(String root, String absolutePath);

  Future<DiskKind> kindOf(String absolutePath);

  /// The file's lines ([lineCountOf]); [tooLargeToCount] past
  /// [maxCountedBytes]; null when it cannot be read.
  Future<int?> lineCount(String absolutePath);

  /// The file's text, up to 64 KB; null otherwise.
  Future<String?> readText(String absolutePath);

  /// The names of the files (not folders) in the folder.
  Future<List<String>> filesIn(String absoluteFolder);
}

/// [CodeMapDisk] on the real disk, asynchronous. A link at the end of a
/// path is never followed; a path through a linked folder is answered only
/// when [staysInside] (F7-SEC-R1).
class IoCodeMapDisk implements CodeMapDisk {
  const IoCodeMapDisk();

  @override
  Future<bool> staysInside(String root, String absolutePath) async {
    try {
      final realRoot = await Directory(root).resolveSymbolicLinks();
      var probe = p.normalize(absolutePath);
      while (await FileSystemEntity.type(probe, followLinks: false) ==
          FileSystemEntityType.notFound) {
        final parent = p.dirname(probe);
        if (parent == probe) return false;
        probe = parent;
      }
      final real = await File(probe).resolveSymbolicLinks();
      return real == realRoot || isInside(realRoot, real);
    } on FileSystemException {
      // Un link rotto, o la radice sparita: niente da dire su quel path.
      return false;
    }
  }

  /// [absolutePath] when it is a file, not a link to one.
  static Future<File?> _plainFile(String absolutePath) async =>
      await FileSystemEntity.type(absolutePath, followLinks: false) ==
          FileSystemEntityType.file
      ? File(absolutePath)
      : null;

  @override
  Future<DiskKind> kindOf(String absolutePath) async =>
      switch (await FileSystemEntity.type(absolutePath, followLinks: false)) {
        FileSystemEntityType.file => DiskKind.file,
        FileSystemEntityType.directory => DiskKind.folder,
        _ => DiskKind.none,
      };

  @override
  Future<int?> lineCount(String absolutePath) async {
    try {
      final file = await _plainFile(absolutePath);
      if (file == null) return null;
      if (await file.length() > maxCountedBytes) return tooLargeToCount;
      return lineCountOf(await file.readAsBytes());
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<String?> readText(String absolutePath) async {
    try {
      final file = await _plainFile(absolutePath);
      if (file == null) return null;
      if (await file.length() > 64 * 1024) return null;
      return await file.readAsString();
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<List<String>> filesIn(String absoluteFolder) async {
    final names = <String>[];
    try {
      await for (final e in Directory(
        absoluteFolder,
      ).list(followLinks: false)) {
        if (e is File) names.add(p.basename(e.path));
      }
    } on FileSystemException {
      return const [];
    }
    return names;
  }
}

/// A source file's text for its public API: the file itself, not through
/// a link, up to [TypeApiLimits.fileBytes]; null otherwise.
Future<String?> readSourceFromDisk(String absolutePath) async {
  try {
    final type = await FileSystemEntity.type(absolutePath, followLinks: false);
    if (type != FileSystemEntityType.file) return null;
    final file = File(absolutePath);
    if (await file.length() > TypeApiLimits.fileBytes) return null;
    return utf8.decode(await file.readAsBytes(), allowMalformed: true);
  } on FileSystemException {
    return null;
  }
}

/// The `code_map` tool on one project: the path rules, the perimeter and
/// the views. Its state for a run lives in a [CodeMapSession].
class CodeMapTool {
  CodeMapTool({
    required String root,
    required this.access,
    this.changes,
    this.disk = const IoCodeMapDisk(),
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 2),
    required this.maxContextChars,
    this.hiddenSubtrees = const {},
    this.includeOutline = false,
    this.readSource = readSourceFromDisk,
  }) : root = p.normalize(p.absolute(root)),
       clock = clock ?? (() => DateTime.now().toUtc());

  /// A Dart file's view opens with its `Public API:` (the `api` switch,
  /// F7 spec §4.4). Never in the MCP server (F7-SEC-03).
  final bool includeOutline;

  /// Reads a file for [includeOutline]: its text, or null when it cannot
  /// (past 1 MB the view says the file is too large).
  final Future<String?> Function(String absolutePath) readSource;

  /// The project folder, absolute and normalised.
  final String root;
  final CodeGraphAccess access;

  /// The app's writes: a session reads the project again after one.
  final SourceChanges? changes;
  final CodeMapDisk disk;
  final DateTime Function() clock;

  /// How long a call waits for a scan: once for the first, once per
  /// change for a fresh one.
  final Duration timeout;

  /// The run's context budget: an answer fits [codeMapTurnQuota] of it.
  final int maxContextChars;

  /// Project-relative folders the map never shows nor answers about (the
  /// MCP server hides `secrets/`, `out/`, `target/`, F7-SEC-03). With
  /// them, a file the scan does not list is answered without being read,
  /// not even for its lines (spec §5).
  final Set<String> hiddenSubtrees;

  /// A session for one run (or one segment of it). [briefShown] is the
  /// map in the run's context, when there is one: the overview then gives
  /// only what it lacks.
  CodeMapSession session({String? briefShown}) =>
      CodeMapSession._(this, briefShown: briefShown);

  String? _packageName;
  bool _packageRead = false;

  /// The pubspec's `name:`, read once.
  Future<String?> packageName() async {
    if (!_packageRead) {
      final text = await disk.readText(p.join(root, 'pubspec.yaml'));
      _packageName = text == null ? null : pubspecName(text);
      _packageRead = true;
    }
    return _packageName;
  }

  /// Whether [relative] (project-relative) is in one of the
  /// [hiddenSubtrees]: the MCP server's `code_dependents` asks too.
  bool hides(String relative) =>
      hiddenSubtrees.any((h) => relative == h || relative.startsWith('$h/'));

  /// [graph] without the [hiddenSubtrees]' files, one per graph: what
  /// every view reads, and what the MCP server's `code_dependents` walks.
  SourceGraph visible(SourceGraph graph) {
    if (hiddenSubtrees.isEmpty) return graph;
    return _visibleOf[graph] ??= _without(graph);
  }

  final _visibleOf = Expando<SourceGraph>('code map visible graph');

  SourceGraph _without(SourceGraph g) {
    final keep = <int, int>{};
    final files = <String>[];
    for (var f = 0; f < g.fileCount; f++) {
      if (hides(g.files[f])) continue;
      keep[f] = files.length;
      files.add(g.files[f]);
    }
    if (files.length == g.fileCount) return g;
    return SourceGraph.fromJson({
      'v': 1,
      'root': g.root,
      'files': files,
      'arcs': [
        for (var a = 0; a < g.arcCount; a++)
          if (keep[g.importerOf(a)] case final from?)
            if (keep[g.importedOf(a)] case final to?) ...[from, to],
      ],
      'libraries': g.libraries,
      'libraryImports': [
        for (var f = 0; f < g.fileCount; f++)
          if (keep[f] case final kept?)
            for (final l in g.librariesOf(f)) ...[kept, l],
      ],
      'truncated': g.truncated,
      'unresolvedImports': g.unresolvedImports,
      'flutter': g.flutter,
      if (g.scannedAt case final at?) 'scannedAt': at.toIso8601String(),
    });
  }
}

/// One read of the project, under way or done.
class _Read {
  _Read(this.seq, this.changedAfter);

  final int seq;

  /// The change it was asked to see; null for the first read.
  final DateTime? changedAfter;
  final done = Completer<void>();

  /// A wait for it has already run out: nobody waits for it again.
  bool waitedOut = false;
}

/// A run's (a segment's) use of [CodeMapTool] (F7 spec §3.6): the scan
/// waited for once, kept fresh from [SourceChanges] and held until
/// [close]; repeats answered with a pointer; the third call in a row
/// nudged to read; [CodeMapSessionLimits] per segment.
class CodeMapSession {
  CodeMapSession._(this.tool, {this.briefShown}) {
    _stopListening = tool.changes?.listen((change) {
      if (change.concerns(tool.root)) _lastChange = tool.clock();
    });
  }

  final CodeMapTool tool;
  final String? briefShown;

  /// The runner's step: what the repeat memo and [forgetBefore] count in.
  int step = 0;

  void Function()? _stopListening;
  void Function()? _release;
  bool _closed = false;

  SourceGraph? _graph;

  /// The change the graph in hand was read to see.
  DateTime? _graphFor;
  int _graphSeq = 0;
  int _nextSeq = 0;
  _Read? _reading;

  /// The last change under the root the app made while this session ran.
  DateTime? _lastChange;

  /// The first wait for the scan ran out: later calls do not wait.
  bool _gaveUp = false;
  String? _unavailable;

  /// (path, fingerprint) → the step that answered it in full.
  final _memo = <String, int>{};
  int _streak = 0;
  int _calls = 0;
  int _chars = 0;

  ProjectRunOverlay? _runs;
  SourceGraph? _runsOf;
  List<String>? _rootFiles;

  /// Calls answered in this segment.
  int get calls => _calls;

  /// Characters answered in this segment.
  int get chars => _chars;

  /// Another tool ran: a read or a write between two maps ends a streak.
  void observe(ToolType tool) {
    if (tool == ToolType.readFile ||
        tool == ToolType.writeFile ||
        tool == ToolType.editFile) {
      _streak = 0;
    }
  }

  /// The context the model sees starts again at [step]: an answer given
  /// before it is no longer above, and a repeat gets the text again.
  void forgetBefore(int step) => _memo.removeWhere((_, at) => at < step);

  /// The runner cut a map of [step] to fit the turn: the model saw part of
  /// it, so a repeat gets the text again, not a pointer.
  void forgetStep(int step) => _memo.removeWhere((_, at) => at == step);

  /// The run is over: the scan is no longer held, changes no longer heard.
  void close() {
    if (_closed) return;
    _closed = true;
    _stopListening?.call();
    _stopListening = null;
    _release?.call();
    _release = null;
  }

  /// The answer to `code_map` with [path] (null: the overview).
  Future<CodeMapAnswer> answer(String? path) async {
    if (_closed) {
      return const CodeMapAnswer(
        ok: false,
        text: codeMapNotAvailableText,
        view: CodeMapView.unavailable,
      );
    }
    if (_calls >= CodeMapSessionLimits.calls ||
        CodeMapSessionLimits.chars - _chars < CodeMapSessionLimits.minAnswer) {
      return _count(
        const CodeMapAnswer(
          ok: true,
          text: codeMapLimitText,
          view: CodeMapView.limit,
        ),
      );
    }
    _calls++;
    _streak++;
    final packageName = await tool.packageName();
    final input = codeMapPathOf(
      path,
      root: tool.root,
      packageName: packageName,
    );
    if (input.refusal case final refusal?) {
      return _count(
        CodeMapAnswer(ok: false, text: refusal, view: CodeMapView.refused),
      );
    }
    if (input.relative case final r? when tool.hides(r)) {
      return _count(
        CodeMapAnswer(
          ok: false,
          text:
              'Refused: "${viewName(r)}" is in a folder the code map does '
              'not show.',
          view: CodeMapView.refused,
        ),
      );
    }

    final got = await _current();
    if (got == null) {
      return _count(
        _unavailable == null
            ? const CodeMapAnswer(
                ok: false,
                text: codeMapNotReadyText,
                view: CodeMapView.notReady,
              )
            : CodeMapAnswer(
                ok: false,
                text: 'Code map unavailable: $_unavailable',
                view: CodeMapView.unavailable,
              ),
      );
    }
    final (graph: raw, :stale) = got;
    final graph = tool.visible(raw);
    final target = await _resolve(graph, input.relative, packageName);
    return _count(await _view(graph, target, stale: stale));
  }

  CodeMapAnswer _count(CodeMapAnswer a) {
    _chars += a.text.length;
    return a;
  }

  // -------------------------------------------------------------------------
  // The graph: once, fresh, held.

  /// The graph to answer from and how stale it may be (the age of the
  /// change it has not seen yet), or null when there is none.
  Future<({SourceGraph graph, Duration? stale})?> _current() async {
    if (_unavailable != null) return null;
    _release ??= tool.access.hold(tool.root);
    final graph = _graph;
    if (graph == null) {
      final read = _reading ?? _start(_lastChange);
      if (!_gaveUp) {
        await _wait(read);
        if (_graph == null && _unavailable == null) _gaveUp = true;
      }
      final now = _graph;
      if (now == null) return null;
      return _current();
    }
    final change = _lastChange;
    if (change == null || !_isStale(graph, change)) {
      return (graph: graph, stale: null);
    }
    var read = _reading;
    if (read == null ||
        read.changedAfter == null ||
        read.changedAfter!.isBefore(change)) {
      read = _start(change);
    }
    if (!read.waitedOut) await _wait(read);
    if (_unavailable != null) return null;
    final fresh = _graph!;
    if (!_isStale(fresh, change)) return (graph: fresh, stale: null);
    return (graph: fresh, stale: tool.clock().difference(change));
  }

  /// Whether [graph] may lack [change]: its scan began before it, and it
  /// was not read to see it.
  bool _isStale(SourceGraph graph, DateTime change) {
    final readFor = _graphFor;
    if (readFor != null && !readFor.isBefore(change)) return false;
    final at = graph.scannedAt;
    return at == null || at.isBefore(change);
  }

  _Read _start(DateTime? changedAfter) {
    final read = _Read(++_nextSeq, changedAfter);
    _reading = read;
    tool.access
        .read(tool.root, changedAfter: changedAfter)
        .then(
          (graph) {
            if (read.seq > _graphSeq) {
              _graph = graph;
              _graphSeq = read.seq;
              _graphFor = changedAfter;
            }
          },
          onError: (Object e) {
            if (e is SourceScanException) {
              _unavailable = e.message;
            }
            // Un'attesa scaduta di chi legge (TimeoutException) non è
            // un guasto: la prossima chiamata legge di nuovo.
          },
        )
        .whenComplete(() {
          if (identical(_reading, read)) _reading = null;
          read.done.complete();
        });
    return read;
  }

  Future<void> _wait(_Read read) async {
    if (read.done.isCompleted) return;
    await read.done.future.timeout(
      tool.timeout,
      onTimeout: () {
        read.waitedOut = true;
      },
    );
  }

  // -------------------------------------------------------------------------
  // The path: in the scan, on disk, by suffix.

  Future<_Target> _resolve(
    SourceGraph graph,
    String? relative,
    String? packageName,
  ) async {
    if (relative == null) return const _Target.overview();
    final file = graph.indexOf(relative);
    if (file != null) return _Target.file(relative, file);
    if (_isFolder(graph, relative)) return _Target.folder(relative);
    final absolute = p.join(tool.root, relative);
    // Prima del disco: un path che passa da una cartella linkata fuori dal
    // progetto non si guarda, esista o no (F7-SEC-R1).
    if (!await tool.disk.staysInside(tool.root, absolute)) {
      return _Target.linkedOut(relative);
    }
    switch (await tool.disk.kindOf(absolute)) {
      case DiskKind.file:
        return graph.truncated && sourceScanLists(relative)
            ? _Target.pastCap(relative)
            : _Target.notCode(relative);
      case DiskKind.folder:
        return _Target.folder(relative);
      case DiskKind.none:
        break;
    }
    if (relative == p.basename(tool.root) || relative == packageName) {
      return const _Target.overview();
    }
    final candidates = _bySuffix(graph, relative);
    if (candidates.length == 1) {
      final only = candidates.single;
      final index = graph.indexOf(only);
      return index != null
          ? _Target.file(only, index, resolvedFrom: relative)
          : _Target.folder(only, resolvedFrom: relative);
    }
    if (candidates.length > 1) return _Target.ambiguous(relative, candidates);
    return _Target.notFound(relative);
  }

  static bool _isFolder(SourceGraph graph, String relative) {
    final prefix = '$relative/';
    // I file sono in ordine: il primo che non viene prima del prefisso.
    var lo = 0;
    var hi = graph.fileCount;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (graph.files[mid].compareTo(prefix) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < graph.fileCount && graph.files[lo].startsWith(prefix);
  }

  /// The scan's files and folders (every ancestor of a file) whose path
  /// ends with [relative], segment by segment; sorted.
  static List<String> _bySuffix(SourceGraph graph, String relative) {
    final tail = '/$relative';
    final found = <String>{};
    for (final file in graph.files) {
      if (file.endsWith(tail)) found.add(file);
      var folder = file;
      for (
        var slash = folder.lastIndexOf('/');
        slash > 0;
        slash = folder.lastIndexOf('/')
      ) {
        folder = folder.substring(0, slash);
        if (folder == relative || folder.endsWith(tail)) found.add(folder);
      }
    }
    return found.toList()..sort();
  }

  // -------------------------------------------------------------------------
  // The views.

  Future<CodeMapAnswer> _view(
    SourceGraph graph,
    _Target target, {
    required Duration? stale,
  }) async {
    final fingerprint = graph.fingerprint;
    switch (target.kind) {
      case _TargetKind.ambiguous:
        final names = target.candidates.map(viewName).toList();
        final shown = names.take(CodeMapSessionLimits.ambiguous).join(', ');
        final more = names.length - CodeMapSessionLimits.ambiguous;
        return CodeMapAnswer(
          ok: false,
          text:
              'Ambiguous: $shown${more > 0 ? ', +$more more' : ''}. '
              'Pass one of them.',
          view: CodeMapView.ambiguous,
          fingerprint: fingerprint,
        );
      case _TargetKind.notFound:
        return CodeMapAnswer(
          ok: false,
          text:
              'No file or folder "${viewName(target.path!)}" in this '
              'project.',
          view: CodeMapView.notFound,
          fingerprint: fingerprint,
        );
      case _TargetKind.linkedOut:
        return CodeMapAnswer(
          ok: false,
          text:
              'Refused: "${viewName(target.path!)}" leads outside the '
              'project through a link.',
          view: CodeMapView.refused,
          fingerprint: fingerprint,
        );
      case _TargetKind.pastCap:
        return CodeMapAnswer(
          ok: true,
          text:
              '${viewName(target.path!)} — not in the map (the scan keeps '
              'the first 5,000 files): read_file it.',
          view: CodeMapView.notCode,
          fingerprint: fingerprint,
        );
      case _TargetKind.notCode:
        // Con i sottoalberi nascosti (il server MCP) un file che la
        // scansione non elenca non si legge, nemmeno per le righe (§5).
        final listed =
            tool.hiddenSubtrees.isEmpty || sourceScanLists(target.path!);
        return CodeMapAnswer(
          ok: true,
          text: codeMapNotCode(
            target.path!,
            lines: listed
                ? await tool.disk.lineCount(p.join(tool.root, target.path!))
                : null,
          ),
          view: CodeMapView.notCode,
          fingerprint: fingerprint,
        );
      case _TargetKind.overview:
      case _TargetKind.folder:
      case _TargetKind.file:
        break;
    }

    // L'API del file, letta prima della ripetizione: una modifica che non
    // tocca gli import lascia uguale la scansione, non l'API.
    final api = target.kind == _TargetKind.file
        ? await _apiOf(graph, target)
        : null;
    final key =
        '${target.path ?? ''}|$fingerprint'
        '${api == null ? '' : '|${api.signature}'}';
    final echo = target.path == null
        ? 'code_map (no path)'
        : 'code_map ${viewName(target.path!)}';
    final resolved = target.resolvedFrom == null
        ? null
        : '(resolved to ${viewName(target.path!)})';
    final nudge = _streak >= 3 ? codeMapNudgeText : null;
    final staleLine = stale == null ? null : _staleText(stale);

    // Un grafo in ritardo su un cambio ha l'impronta di prima: la risposta
    // di prima non è «unchanged», e il testo intero porta la riga del
    // ritardo (§3.6 punto 4).
    final earlier = stale == null ? _memo[key] : null;
    if (earlier != null && earlier < step) {
      return CodeMapAnswer(
        ok: true,
        text: [codeMapRepeatText(echo), ?nudge].join('\n'),
        view: CodeMapView.repeat,
        fingerprint: fingerprint,
      );
    }

    // La quota: un quarto del turno, quello che resta al segmento, meno le
    // righe che si aggiungono attorno alla vista.
    var room = math.min(
      codeMapTurnQuota(tool.maxContextChars),
      CodeMapSessionLimits.chars - _chars,
    );
    for (final extra in [resolved, nudge, staleLine]) {
      if (extra != null) room -= extra.length + 1;
    }
    final blast = BlastIndex.of(graph);
    final runs = _runsFor(graph);
    final now = tool.clock();
    final String body;
    final CodeMapView view;
    switch (target.kind) {
      case _TargetKind.overview:
        _rootFiles ??= await tool.disk.filesIn(tool.root);
        body = codeMapBeyond(
          graph,
          blast,
          briefInContext: briefShown != null,
          rootFiles: _rootFiles!,
          runs: runs,
          now: now,
          maxChars: room,
        );
        view = CodeMapView.overview;
      case _TargetKind.folder:
        final rows = codeMapFolderRows(graph, blast, target.path!);
        final lines = <int, int>{};
        for (final f in rows) {
          final n = await tool.disk.lineCount(
            p.join(tool.root, graph.files[f]),
          );
          if (n != null) lines[f] = n;
        }
        body = codeMapFolder(
          graph,
          blast,
          target.path!,
          lines: lines,
          runs: runs,
          now: now,
          maxChars: room,
        );
        view = CodeMapView.folder;
      case _TargetKind.file:
        body = codeMapFile(
          graph,
          blast,
          target.file!,
          lines:
              api?.lines ??
              await tool.disk.lineCount(p.join(tool.root, target.path!)),
          runs: runs,
          now: now,
          outline: api?.outline,
          outlineTooLarge: api?.tooLarge ?? false,
          maxChars: room,
        );
        view = graph.kindOf(target.file!) == SourceKind.doc
            ? CodeMapView.notCode
            : CodeMapView.file;
      default:
        throw StateError('unreachable');
    }
    // Una risposta da un grafo in ritardo non si ricorda: la ripetizione
    // dopo la lettura nuova ridà il testo.
    if (view != CodeMapView.notCode && stale == null) _memo[key] = step;
    return CodeMapAnswer(
      ok: true,
      text: [?resolved, body, ?staleLine, ?nudge].join('\n'),
      view: view,
      fingerprint: fingerprint,
    );
  }

  /// The public API of a Dart [target], with [CodeMapTool.includeOutline]:
  /// its outline, or that it is too large; null otherwise.
  Future<_Api?> _apiOf(SourceGraph graph, _Target target) async {
    final path = target.path!;
    if (!tool.includeOutline ||
        !path.endsWith('.dart') ||
        graph.kindOf(target.file!) == SourceKind.doc) {
      return null;
    }
    final absolute = p.join(tool.root, path);
    final text = await tool.readSource(absolute);
    if (text != null) {
      final outline = dartOutline(text);
      return _Api(
        outline: outline,
        signature: Object.hashAll([for (final e in outline) e.text]),
      );
    }
    // Illeggibile: oltre il tetto lo si dice, altrimenti niente API.
    final lines = await tool.disk.lineCount(absolute);
    return lines == tooLargeToCount
        ? _Api(tooLarge: true, lines: lines, signature: -1)
        : null;
  }

  ProjectRunOverlay _runsFor(SourceGraph graph) {
    if (!identical(_runsOf, graph) || _runs == null) {
      _runs = ProjectRunOverlay.build(graph, tool.access.runsWithin(tool.root));
      _runsOf = graph;
    }
    return _runs!;
  }

  /// `Scan catching up with a change made 1 s ago: entries may be stale.`
  static String _staleText(Duration age) {
    final ms = math.max(0, age.inMilliseconds);
    final when = ms < 60000
        ? '${math.max(1, (ms + 999) ~/ 1000)} s ago'
        : '${ms ~/ 60000} min ago';
    return 'Scan catching up with a change made $when: entries may be stale.';
  }
}

/// A file's public API for its view.
class _Api {
  const _Api({
    this.outline,
    this.tooLarge = false,
    this.lines,
    required this.signature,
  });

  final List<OutlineEntry>? outline;
  final bool tooLarge;

  /// The line count, when finding [tooLarge] already read it.
  final int? lines;

  /// Equal for an equal API: what a repeat compares.
  final int signature;
}

enum _TargetKind {
  overview,
  folder,
  file,
  notCode,
  pastCap,
  ambiguous,
  notFound,

  /// Through a linked folder that leads out of the project.
  linkedOut,
}

/// What a path names in the scan.
class _Target {
  const _Target.overview()
    : kind = _TargetKind.overview,
      path = null,
      file = null,
      resolvedFrom = null,
      candidates = const [];

  const _Target.file(String this.path, int this.file, {this.resolvedFrom})
    : kind = _TargetKind.file,
      candidates = const [];

  const _Target.folder(String this.path, {this.resolvedFrom})
    : kind = _TargetKind.folder,
      file = null,
      candidates = const [];

  const _Target.notCode(String this.path)
    : kind = _TargetKind.notCode,
      file = null,
      resolvedFrom = null,
      candidates = const [];

  const _Target.pastCap(String this.path)
    : kind = _TargetKind.pastCap,
      file = null,
      resolvedFrom = null,
      candidates = const [];

  const _Target.ambiguous(String this.path, this.candidates)
    : kind = _TargetKind.ambiguous,
      file = null,
      resolvedFrom = null;

  const _Target.notFound(String this.path)
    : kind = _TargetKind.notFound,
      file = null,
      resolvedFrom = null,
      candidates = const [];

  const _Target.linkedOut(String this.path)
    : kind = _TargetKind.linkedOut,
      file = null,
      resolvedFrom = null,
      candidates = const [];

  final _TargetKind kind;

  /// Project-relative; null for the overview.
  final String? path;

  /// The file's index in the graph.
  final int? file;

  /// The path the model wrote, when a suffix resolved it.
  final String? resolvedFrom;
  final List<String> candidates;
}
