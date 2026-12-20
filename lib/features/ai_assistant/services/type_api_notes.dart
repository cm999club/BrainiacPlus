/// The API of the types an error names (F7 spec §4.4 a): «The getter
/// 'rows' isn't defined for the type 'WaterGrid'» arrives with what
/// WaterGrid does offer, in the same output, so the agent does not spend a
/// turn reading the file — or write the callers against an API it
/// imagines, as in the rete7 incident (§1.1). Pure Dart: the eval
/// harness and the dashboard's «Risolvi con l'AI» use it too.
///
/// Il file che definisce il tipo, nell'ordine: la riga del compilatore
/// «'X' is from 'package:…'»; il file citato dall'errore e quelli che
/// importa (più un salto di export, per i barrel); il solo
/// `snake_case(X).dart` della scansione. `flutter analyze` non nomina il
/// file del tipo: per questo servono il secondo e il terzo. Ogni lettura
/// resta dentro il progetto, senza seguire link che escono.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/graph/blast_radius.dart';
import '../../../core/graph/dart_import_resolver.dart';
import '../../../core/graph/dart_outline.dart';
import '../../../core/graph/source_graph.dart';
import '../models/execution_policy.dart' show isInside, resolveWithin;
import 'code_graph_access.dart';
import 'code_map_text.dart' show codeMapUsedBy, viewName;

/// How much the notes take (F7 spec §4.4).
abstract final class TypeApiLimits {
  /// Types an output gets notes for.
  static const int types = 2;

  /// Characters of one type's note, its `API of X (path):` line included.
  static const int perType = 600;

  /// Characters of the note after a write, `Public API now …` included.
  static const int afterWrite = 400;

  /// A file past this is not read for its API.
  static const int fileBytes = 1 << 20;

  /// Files one output's notes read at most.
  static const int reads = 40;

  /// Files an error cites that are searched for one type.
  static const int citedPerType = 3;
}

/// One error that says a type lacks a member or a named parameter, and
/// the file, line and column it cites.
final class TypeErrorSite {
  const TypeErrorSite({this.type, this.cited, this.line, this.column});

  /// The type the message names; null for a named parameter, whose type
  /// is the class of the call at [cited]:[line]:[column].
  final String? type;

  /// The cited file as the output writes it (relative to the project, or
  /// absolute, or a `package:` URI); null when the line cites none.
  final String? cited;
  final int? line;
  final int? column;
}

/// Where the compiler says a type is from: `'X' is from 'package:p/x.dart'
/// ('lib/x.dart')`.
typedef TypeOrigin = ({String uri, String? path});

final _definedFor = RegExp(r"isn't defined for the (?:type|class) '([^']+)'");
final _memberNotFound = RegExp(r"Member not found: '([A-Z][\w$]*)\.[\w$]+'");
final _namedParameter = RegExp(
  r"(?:The named parameter '[^']+' isn't defined|"
  r"No named parameter with the name '[^']+')",
);
final _isFrom = RegExp(r"'([^']+)' is from '([^']+)'(?: \('([^']+)'\))?");
final _location = RegExp(r'(\S+\.dart):(\d+):(\d+)');
final _analyzerLine = RegExp(r'^\s*(error|warning|info) • ');
final _compilerStart = RegExp(
  r'^\s*\S+\.dart:\d+:\d+: (?:Error|Warning|Context|Info): ',
);
final _compilerError = RegExp(r'^\s*\S+\.dart:\d+:\d+: Error: ');
final _caretLine = RegExp(r'^\s*\^+\s*$');
final _sectionLine = RegExp(r'^[A-Z][A-Z ]*(?: \([^)]*\))?: ');
final _identifier = RegExp(r'^[A-Za-z_$][\w$]*$');

/// A line without the `ERROR: ` that `flutter run` puts before each line
/// of the compiler's output.
String _bare(String line) =>
    line.startsWith('ERROR:') ? line.substring('ERROR:'.length) : line;

/// [raw] as a plain type name: `List<int>` → `List`, `Cell?` → `Cell`;
/// null when it is not one (`void Function()`).
String? _typeName(String raw) {
  var t = raw.trim();
  final lt = t.indexOf('<');
  if (lt >= 0) t = t.substring(0, lt);
  if (t.endsWith('?')) t = t.substring(0, t.length - 1);
  return _identifier.hasMatch(t) ? t : null;
}

/// The errors of [output] that name a missing member or named parameter,
/// in order, and where the compiler says types are from.
({List<TypeErrorSite> sites, Map<String, TypeOrigin> from}) typeErrorSites(
  String output,
) {
  final sites = <TypeErrorSite>[];
  final from = <String, TypeOrigin>{};
  for (final raw in const LineSplitter().convert(output)) {
    final line = _bare(raw);
    final origin = _isFrom.firstMatch(line);
    if (origin != null) {
      final type = _typeName(origin.group(1)!);
      if (type != null) {
        from.putIfAbsent(
          type,
          () => (uri: origin.group(2)!, path: origin.group(3)),
        );
      }
      continue;
    }
    String? type;
    var named = false;
    final defined = _definedFor.firstMatch(line);
    if (defined != null) {
      type = _typeName(defined.group(1)!);
      if (type == null) continue;
    } else if (_memberNotFound.firstMatch(line) case final m?) {
      type = m.group(1);
    } else if (_namedParameter.hasMatch(line)) {
      named = true;
    } else {
      continue;
    }
    // L'analyzer mette il luogo in fondo alla riga, il compilatore in testa.
    final places = _location.allMatches(line).toList();
    final place = places.isEmpty
        ? null
        : (_analyzerLine.hasMatch(line) ? places.last : places.first);
    if (named && place == null) continue;
    sites.add(
      TypeErrorSite(
        type: type,
        cited: place?.group(1),
        line: place == null ? null : int.parse(place.group(2)!),
        column: place == null ? null : int.parse(place.group(3)!),
      ),
    );
  }
  return (sites: sites, from: from);
}

/// [type] in snake case, as Dart names its file: `WaterGrid` →
/// `water_grid`, `HTTPClient` → `http_client`.
String snakeCaseOf(String type) {
  final b = StringBuffer();
  for (var i = 0; i < type.length; i++) {
    final c = type[i];
    final upper = c != c.toLowerCase();
    if (upper && i > 0) {
      final prev = type[i - 1];
      final prevLowerOrDigit =
          prev == prev.toLowerCase() && prev != '_' && prev != r'$';
      final nextLower =
          i + 1 < type.length &&
          type[i + 1] != type[i + 1].toUpperCase() &&
          prev != prev.toLowerCase();
      if (prevLowerOrDigit || nextLower) b.write('_');
    }
    b.write(c.toLowerCase());
  }
  return b.toString();
}

/// One type's note: `API of X (path):`, then its outline (members
/// indented), at most [maxChars] characters.
String typeApiNote(
  String type,
  String path,
  List<OutlineEntry> outline, {
  int maxChars = TypeApiLimits.perType,
}) {
  final head = 'API of $type (${viewName(path)}):';
  final body = outlineText(
    outlineOfType(outline, type),
    maxChars: maxChars - head.length - 1,
  );
  return '$head\n$body';
}

/// After a write of [source] to a Dart file others import (F7 spec §4.4
/// b): `Public API now — used by …:` and the file's outline, at most
/// [maxChars]. Past [TypeApiLimits.fileBytes], that it is too large.
///
/// The model has just written [source], whole, in its own turn: a cut
/// says how many members are left, never to read the file again, and each
/// type's fields come after its other members, so what callers call
/// survives the cut (F7-AGT-02: water_grid.dart's fields filled the 400
/// characters, and the note sent the agent back to read from line 87).
String publicApiNote(
  String source, {
  required String usedBy,
  int maxChars = TypeApiLimits.afterWrite,
}) {
  final head = 'Public API now — $usedBy:';
  if (source.length > TypeApiLimits.fileBytes) {
    return '$head file too large; read_file with ranges';
  }
  final outline = dartOutline(source);
  if (outline.isEmpty) return '$head none';
  final text = outlineText(
    _fieldsLast(outline),
    maxChars: maxChars - head.length - 1,
    readHint: false,
  );
  return '$head\n$text';
}

/// [entries] with each type's fields after its other members, the order
/// otherwise kept.
List<OutlineEntry> _fieldsLast(List<OutlineEntry> entries) {
  final out = <OutlineEntry>[];
  var i = 0;
  while (i < entries.length) {
    final owner = entries[i].owner;
    if (owner == null) {
      out.add(entries[i++]);
      continue;
    }
    final members = <OutlineEntry>[];
    while (i < entries.length && entries[i].owner == owner) {
      members.add(entries[i++]);
    }
    out
      ..addAll(members.where((m) => m.kind != OutlineKind.field))
      ..addAll(members.where((m) => m.kind == OutlineKind.field));
  }
  return out;
}

/// [output] with [notes] right after its first error: one analyzer line,
/// or a compiler block (the line, its context, up to the caret line), so
/// that a cut of the head keeps them. No error: at the end.
String insertTypeApiNotes(String output, String notes) {
  final lines = output.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = _bare(lines[i]);
    final analyzer = _analyzerLine.firstMatch(line);
    if (analyzer != null) {
      if (analyzer.group(1) == 'error') return _insertAt(lines, i + 1, notes);
      continue;
    }
    if (!_compilerError.hasMatch(line)) continue;
    var end = i + 1;
    while (end < lines.length && end - i <= 8) {
      final next = _bare(lines[end]);
      if (next.trim().isEmpty ||
          _analyzerLine.hasMatch(next) ||
          _compilerStart.hasMatch(next) ||
          _sectionLine.hasMatch(next)) {
        break;
      }
      end++;
      if (_caretLine.hasMatch(next)) break;
    }
    return _insertAt(lines, end, notes);
  }
  return output.endsWith('\n') ? '$output$notes' : '$output\n$notes';
}

String _insertAt(List<String> lines, int at, String notes) =>
    [...lines.sublist(0, at), notes, ...lines.sublist(at)].join('\n');

/// The notes for [output]'s errors in the project at [root]: at most
/// [TypeApiLimits.types] types, [TypeApiLimits.perType] characters each;
/// null when there are none.
Future<String?> typeApiNotes(
  String output, {
  required String root,
  CodeGraphAccess? access,
}) => TypeApiNotes(root: root, access: access).notesFor(output);

/// Reads a project's file for the notes; null when it cannot.
typedef ApiSourceReader = Future<String?> Function(String absolutePath);

/// The API notes on one project (F7 spec §4.4): the types the errors of an
/// output name. Null in a run = the `api` switch is off.
class TypeApiNotes {
  TypeApiNotes({
    required String root,
    this.access,
    ApiSourceReader? read,
    this.timeout = const Duration(seconds: 2),
  }) : root = p.normalize(p.absolute(root)) {
    _read = read ?? _readInside;
  }

  /// The project folder, absolute and normalised.
  final String root;

  /// The project's scan, for the `snake_case(X).dart` file; null = that
  /// step is skipped.
  final CodeGraphAccess? access;

  /// How long the scan is waited for.
  final Duration timeout;

  late final ApiSourceReader _read;
  String? _realRoot;

  /// Whether [folder] is this project (verify may check a subfolder).
  bool covers(String folder) => p.normalize(p.absolute(folder)) == root;

  /// The notes for [output]; null when no error names a type the project
  /// declares.
  Future<String?> notesFor(String output) async {
    final parsed = typeErrorSites(output);
    if (parsed.sites.isEmpty) return null;
    final pass = _Pass(this);
    final order = <String>[];
    final citedOf = <String, List<String>>{};
    for (final site in parsed.sites) {
      final type = site.type ?? await pass.calleeType(site);
      if (type == null) continue;
      final cited = citedOf.putIfAbsent(type, () {
        order.add(type);
        return [];
      });
      final file = site.cited;
      if (file != null &&
          !cited.contains(file) &&
          cited.length < TypeApiLimits.citedPerType) {
        cited.add(file);
      }
    }
    final notes = <String>[];
    for (final type in order) {
      if (notes.length >= TypeApiLimits.types) break;
      final found = await pass.definition(
        type,
        citedOf[type]!,
        parsed.from[type],
      );
      if (found == null) continue;
      notes.add(typeApiNote(type, found.path, found.entries));
    }
    return notes.isEmpty ? null : notes.join('\n');
  }

  /// [output] with [notesFor] after its first error; [output] itself, the
  /// same string, when there are none.
  Future<String> annotate(String output) async {
    final notes = await notesFor(output);
    return notes == null ? output : insertTypeApiNotes(output, notes);
  }

  /// The note after [content] was written to [absolutePath] (F7 spec
  /// §4.4 b): its public API now, when it is a Dart file of the project
  /// that other files import (the scan's direct importers, tests
  /// included); null otherwise, or when the scan does not answer in time.
  Future<String?> afterWrite(String absolutePath, String content) async {
    final path = p.normalize(p.absolute(absolutePath));
    if (!path.endsWith('.dart') || !isInside(root, path) || path == root) {
      return null;
    }
    final scan = access;
    if (scan == null) return null;
    final SourceGraph graph;
    try {
      graph = await scan.read(root).timeout(timeout);
    } catch (_) {
      return null;
    }
    final file = graph.indexOf(
      p.posix.joinAll(p.split(p.relative(path, from: root))),
    );
    if (file == null) return null;
    final blast = BlastIndex.of(graph);
    if (blast.radiusOf(file).direct == 0) return null;
    final usedBy = codeMapUsedBy(graph, blast, file);
    if (usedBy == null) return null;
    return publicApiNote(content, usedBy: usedBy);
  }

  /// A file of the project on disk: not through a link that leaves it, at
  /// most [TypeApiLimits.fileBytes].
  Future<String?> _readInside(String absolutePath) async {
    try {
      _realRoot ??= await Directory(root).resolveSymbolicLinks();
      final real = await File(absolutePath).resolveSymbolicLinks();
      if (!isInside(_realRoot!, real)) return null;
      final file = File(real);
      if (await file.length() > TypeApiLimits.fileBytes) return null;
      return utf8.decode(await file.readAsBytes(), allowMalformed: true);
    } on FileSystemException {
      return null;
    }
  }
}

/// One [TypeApiNotes.notesFor]: what it read, read once.
class _Pass {
  _Pass(this.notes);

  final TypeApiNotes notes;
  final _texts = <String, String?>{};
  final _outlines = <String, List<OutlineEntry>>{};
  int _reads = 0;
  String? _packageName;
  bool _packageRead = false;
  SourceGraph? _graph;
  bool _graphRead = false;

  String get root => notes.root;

  Future<String?> packageName() async {
    if (!_packageRead) {
      _packageRead = true;
      final text = await _textOf('pubspec.yaml');
      _packageName = text == null ? null : pubspecName(text);
    }
    return _packageName;
  }

  /// [path] as written in an output, made project-relative; null outside
  /// the project or in another package.
  Future<String?> relative(String path) async {
    var target = path;
    if (target.startsWith('package:')) {
      final inLib = resolveDartImport(target, null, await packageName());
      if (inLib == null) return null;
      target = inLib;
    } else if (target.startsWith('file:')) {
      target = Uri.parse(target).toFilePath();
    }
    final absolute = resolveWithin(root, target);
    if (!isInside(root, absolute) || absolute == root) return null;
    return p.posix.joinAll(p.split(p.relative(absolute, from: root)));
  }

  Future<String?> _textOf(String relative) async {
    if (_texts.containsKey(relative)) return _texts[relative];
    if (_reads >= TypeApiLimits.reads) return null;
    _reads++;
    final text = await notes._read(p.join(root, relative));
    _texts[relative] = text;
    return text;
  }

  Future<List<OutlineEntry>?> _outlineOf(String relative) async {
    final known = _outlines[relative];
    if (known != null) return known;
    if (!relative.endsWith('.dart')) return null;
    final text = await _textOf(relative);
    if (text == null) return null;
    return _outlines[relative] = dartOutline(text);
  }

  /// [relative] when its outline declares [type]: the path and the
  /// outline.
  Future<({String path, List<OutlineEntry> entries})?> _declaring(
    String relative,
    String type,
  ) async {
    final outline = await _outlineOf(relative);
    if (outline == null || outlineOfType(outline, type).isEmpty) return null;
    return (path: relative, entries: outline);
  }

  /// The project files [relative]'s directives of [kinds] point to.
  Future<List<String>> _directivesOf(String relative, Set<String> kinds) async {
    final text = await _textOf(relative);
    if (text == null) return const [];
    final package = await packageName();
    return [
      for (final d in parseDartDirectives(text))
        if (kinds.contains(d.directive))
          ?resolveDartImport(d.uri, relative, package),
    ];
  }

  /// The file that declares [type] and its outline; null when none is
  /// found or it belongs to another package.
  Future<({String path, List<OutlineEntry> entries})?> definition(
    String type,
    List<String> cited,
    TypeOrigin? from,
  ) async {
    if (from != null) {
      final viaUri = await relative(from.uri);
      final viaPath = from.path == null ? null : await relative(from.path!);
      final file = viaUri ?? viaPath;
      // Il compilatore dice che il tipo viene da un altro pacchetto: non è
      // codice del progetto, e nessuna nota lo sostituisce.
      if (file == null) return null;
      final hit = await _declaring(file, type);
      if (hit != null) return hit;
    }
    for (final raw in cited) {
      final file = await relative(raw);
      if (file == null) continue;
      final own = await _declaring(file, type);
      if (own != null) return own;
      final imported = await _directivesOf(file, const {'import', 'export'});
      for (final f in imported) {
        final hit = await _declaring(f, type);
        if (hit != null) return hit;
      }
      for (final f in imported) {
        for (final e in await _directivesOf(f, const {'export'})) {
          final hit = await _declaring(e, type);
          if (hit != null) return hit;
        }
      }
    }
    final graph = await _scan();
    if (graph == null) return null;
    final name = '${snakeCaseOf(type)}.dart';
    final candidates = [
      for (final f in graph.files)
        if (p.posix.basename(f) == name) f,
    ];
    return candidates.length == 1 ? _declaring(candidates.single, type) : null;
  }

  Future<SourceGraph?> _scan() async {
    if (_graphRead) return _graph;
    _graphRead = true;
    final access = notes.access;
    if (access == null) return null;
    try {
      _graph = await access.read(root).timeout(notes.timeout);
    } catch (_) {
      // Scansione lenta o fallita: il terzo passo salta, la verify no.
      _graph = null;
    }
    return _graph;
  }

  /// The class of the call a named-parameter error cites: the innermost
  /// `(` still open before the cited column, and the name before it
  /// (`GameScreen(`, `GameScreen.named(`, `ui.GameScreen(`). Null for a
  /// function or a method.
  Future<String?> calleeType(TypeErrorSite site) async {
    final cited = site.cited;
    final line = site.line;
    final column = site.column;
    if (cited == null || line == null || column == null) return null;
    final file = await relative(cited);
    if (file == null) return null;
    final text = await _textOf(file);
    if (text == null) return null;
    return calleeTypeAt(text, line, column);
  }
}

/// See [_Pass.calleeType]: the class of the call open at [line]:[column]
/// (1-based) of [source].
String? calleeTypeAt(String source, int line, int column) {
  var offset = 0;
  for (var l = 1; l < line; l++) {
    final nl = source.indexOf('\n', offset);
    if (nl < 0) return null;
    offset = nl + 1;
  }
  offset += column - 1;
  if (offset > source.length) offset = source.length;
  var depth = 0;
  final stop = offset > 4000 ? offset - 4000 : 0;
  for (var i = offset - 1; i >= stop; i--) {
    final c = source[i];
    if (c == ')' || c == ']' || c == '}') {
      depth++;
    } else if (c == '(' || c == '[' || c == '{') {
      if (depth > 0) {
        depth--;
        continue;
      }
      if (c != '(') return null;
      return _typeBefore(source, i);
    }
  }
  return null;
}

String? _typeBefore(String source, int paren) {
  var j = paren - 1;
  int skipSpace(int k) {
    while (k >= 0 && source[k].trim().isEmpty) {
      k--;
    }
    return k;
  }

  String? wordEndingAt(int k) {
    final end = k + 1;
    while (k >= 0 && RegExp(r'[\w$]').hasMatch(source[k])) {
      k--;
    }
    final word = source.substring(k + 1, end);
    return _identifier.hasMatch(word) ? word : null;
  }

  j = skipSpace(j);
  if (j >= 0 && source[j] == '>') {
    var depth = 0;
    for (; j >= 0; j--) {
      if (source[j] == '>') depth++;
      if (source[j] == '<' && --depth == 0) break;
    }
    j = skipSpace(j - 1);
  }
  if (j < 0) return null;
  final name = wordEndingAt(j);
  if (name == null) return null;
  j = skipSpace(j - name.length);
  String? qualifier;
  if (j >= 0 && source[j] == '.') {
    qualifier = wordEndingAt(skipSpace(j - 1));
  }
  bool upper(String w) => w[0] != w[0].toLowerCase();
  if (qualifier != null && upper(qualifier)) return qualifier;
  return upper(name) ? name : null;
}
