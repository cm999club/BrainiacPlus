/// The person's own panels on a project page (spec
/// 2026-12-16-project-layout-custom-panels-design, §2): a note, a document,
/// a folder in thumbnails, an HTML page made for the project (by hand or by
/// the agent), a fixed web address, a list with ticks, buttons, or a widget
/// of the board.
///
/// Kept in `~/.brainiac/custom_panels.json`, one list per project, never in
/// the project's `.brainiac/`, where agents write: the agent may write the
/// page a panel shows, never the panel itself. Same shape as
/// `agent_sandbox.json`: a schema number, one entry per project path, a
/// temporary file then a rename, an unreadable file read as empty, 0600.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../../../core/gateway/gateway_token_file.dart'
    show writeGatewayTokenFile;
import '../../../core/services/bookkeeping_io.dart'
    show appHomeDir, isOffLimitsToReaders;
import '../../../core/services/cloud/cloud_engine_store.dart'
    show CloudEngineStore;
import 'panel_ui_skill.dart';

export 'panel_ui_skill.dart';

enum CustomPanelKind {
  /// A Markdown file of the project, read and edited in place.
  note,

  /// Any file of the project: text, Markdown or an image.
  document,

  /// A folder of the project in thumbnails.
  folder,

  /// An HTML page of the project, drawn offline: a dashboard, a table, a
  /// diagram. The agent can write it.
  html,

  /// A fixed web address.
  web,

  /// Things to do with ticks: `- [ ]` lines of a Markdown file of the
  /// project, so the agent reads and ticks them too.
  list,

  /// Buttons: the project's Avvia · Compila · Test, and phrases for the
  /// agent.
  buttons,

  /// A widget of the board (GPU, disco, progetti…), live.
  widget,
}

/// What a button of a [CustomPanelKind.buttons] panel does.
enum PanelButtonAction { run, build, test, ask }

/// One button: a project command, or a phrase sent to the chat ([text]).
class PanelButton {
  final PanelButtonAction action;

  /// The phrase for [PanelButtonAction.ask]; empty for the commands.
  final String text;

  const PanelButton(this.action, [this.text = '']);

  Map<String, Object?> toJson() => {
    'action': action.name,
    if (text.isNotEmpty) 'text': text,
  };

  static PanelButton? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final action = PanelButtonAction.values
        .where((a) => a.name == json['action'])
        .firstOrNull;
    if (action == null) return null;
    final text = json['text'];
    final t = text is String ? text.trim() : '';
    if (action == PanelButtonAction.ask && t.isEmpty) return null;
    return PanelButton(action, action == PanelButtonAction.ask ? t : '');
  }

  @override
  bool operator ==(Object other) =>
      other is PanelButton && other.action == action && other.text == text;

  @override
  int get hashCode => Object.hash(action, text);
}

/// Where the agent writes the page of a panel it builds.
const kAgentPanelsFolder = 'pannelli';

class CustomPanel {
  /// `u-` and random letters: never one of the built-in panels' ids.
  final String id;
  final CustomPanelKind kind;
  final String title;

  /// ARGB.
  final int color;

  /// Relative to the project (note, document, folder, html).
  final String? path;

  /// For [CustomPanelKind.web].
  final String? url;

  /// What the person asked the agent to build, when the agent builds it.
  final String? brief;

  /// For [CustomPanelKind.buttons].
  final List<PanelButton> buttons;

  /// For [CustomPanelKind.widget]: the board tile type's id.
  final String? tile;

  const CustomPanel({
    required this.id,
    required this.kind,
    required this.title,
    required this.color,
    this.path,
    this.url,
    this.brief,
    this.buttons = const [],
    this.tile,
  });

  static bool isCustomId(String id) => id.startsWith('u-');

  static String newId([math.Random? random]) {
    final r = random ?? math.Random.secure();
    const abc = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return 'u-${List.generate(10, (_) => abc[r.nextInt(abc.length)]).join()}';
  }

  CustomPanel copyWith({String? title, int? color}) => CustomPanel(
    id: id,
    kind: kind,
    title: title ?? this.title,
    color: color ?? this.color,
    path: path,
    url: url,
    brief: brief,
    buttons: buttons,
    tile: tile,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'title': title,
    'color': color,
    'path': ?path,
    'url': ?url,
    'brief': ?brief,
    if (buttons.isNotEmpty) 'buttons': [for (final b in buttons) b.toJson()],
    'tile': ?tile,
  };

  static CustomPanel? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], title = json['title'], color = json['color'];
    final kind = CustomPanelKind.values
        .where((k) => k.name == json['kind'])
        .firstOrNull;
    if (id is! String || !isCustomId(id) || kind == null) return null;
    if (title is! String || title.trim().isEmpty || color is! int) return null;
    final path = json['path'], url = json['url'], brief = json['brief'];
    final buttons = json['buttons'], tile = json['tile'];
    final panel = CustomPanel(
      id: id,
      kind: kind,
      title: title.trim(),
      color: color,
      path: path is String ? path : null,
      url: url is String ? url : null,
      brief: brief is String ? brief : null,
      buttons: [
        if (buttons is List)
          for (final b in buttons) ?PanelButton.tryFromJson(b),
      ],
      tile: tile is String ? tile : null,
    );
    return panel.isWellFormed ? panel : null;
  }

  bool get isWellFormed => switch (kind) {
    CustomPanelKind.web => webUrlOf(url) != null,
    CustomPanelKind.buttons => buttons.isNotEmpty,
    CustomPanelKind.widget => tile != null && tile!.isNotEmpty,
    _ => path != null && relativePathRefusal(path!) == null,
  };
}

/// Why [rel] is not a path a panel may name inside a project, or null when
/// it is: relative, inside the project, no `..`, not under `.git`.
String? relativePathRefusal(String rel) {
  final r = rel.trim();
  if (r.isEmpty) return 'empty';
  if (p.isAbsolute(r) || r.startsWith('~')) return 'absolute';
  final parts = p.split(p.normalize(r));
  if (parts.contains('..')) return 'outside';
  if (parts.first == '.git') return 'git';
  return null;
}

/// The file [panel] names in [projectPath], links resolved, or null when it
/// leaves the project, is off limits to readers (`~/.brainiac`), or does
/// not exist yet ([mustExist]).
String? resolvePanelPath(
  String projectPath,
  String rel, {
  bool mustExist = true,
}) {
  if (relativePathRefusal(rel) != null) return null;
  final root = _real(projectPath);
  final full = p.normalize(p.join(root, rel));
  if (!p.isWithin(root, full)) return null;
  final type = FileSystemEntity.typeSync(full);
  if (type == FileSystemEntityType.notFound) {
    if (mustExist) return null;
    // A page the agent has yet to write: its folder must still be inside.
    final parent = _realOrNull(p.dirname(full));
    if (parent != null && parent != root && !p.isWithin(root, parent)) {
      return null;
    }
    return isOffLimitsToReaders(full) ? null : full;
  }
  final real = _realOrNull(full);
  if (real == null || (real != root && !p.isWithin(root, real))) return null;
  if (isOffLimitsToReaders(real)) return null;
  return real;
}

String _real(String path) => _realOrNull(path) ?? p.normalize(path);

String? _realOrNull(String path) {
  try {
    return File(path).resolveSymbolicLinksSync();
  } catch (_) {
    return null;
  }
}

/// [raw] as an http(s) address, or null.
Uri? webUrlOf(String? raw) {
  if (raw == null) return null;
  var s = raw.trim();
  if (s.isEmpty) return null;
  if (!s.contains('://')) {
    final local = s.startsWith('localhost') || s.startsWith('127.');
    s = '${local ? 'http' : 'https'}://$s';
  }
  final u = Uri.tryParse(s);
  if (u == null || u.host.isEmpty) return null;
  if (u.scheme != 'http' && u.scheme != 'https') return null;
  return u;
}

/// A file name for the page of a panel called [title]: lower case letters,
/// digits and dashes, `.html`.
String agentPanelFileName(String title) {
  final base = title
      .toLowerCase()
      .replaceAll(RegExp('[àáâä]'), 'a')
      .replaceAll(RegExp('[èéêë]'), 'e')
      .replaceAll(RegExp('[ìíîï]'), 'i')
      .replaceAll(RegExp('[òóôö]'), 'o')
      .replaceAll(RegExp('[ùúûü]'), 'u')
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final cut = base.length > 40 ? base.substring(0, 40) : base;
  return '${cut.isEmpty ? 'pannello' : cut}.html';
}

/// What the agent is asked when the person describes a panel for it to
/// build: one self-contained HTML file at [rel]. Italian, as every phrase
/// that goes to the model.
String agentPanelRequest({
  required String title,
  required String brief,
  required String rel,
  PanelLayout layout = PanelLayout.free,
  PanelLook look = PanelLook.app,
  String accent = '#FF7A1A',
  List<String> skills = const [],
  bool onBoard = false,
}) {
  final load = skills.isEmpty
      ? ''
      : '\nPrima di scrivere carica con lo strumento `skill` '
            '${skills.map((s) => '`$s`').join(', ')} e usale per il disegno.\n';
  return '''
Costruisci il pannello «$title» ${onBoard ? 'della plancia di BrainiacPlus (la pagina iniziale)' : 'della pagina di questo progetto'}.

Cosa deve mostrare: $brief
$load
Regole:
- Scrivi un solo file, `$rel`, una pagina HTML completa e autonoma: CSS e JavaScript dentro il file, nessuna libreria da internet, nessuna richiesta di rete (il pannello è isolato: non andrebbero).
- I dati che servono leggili ora dai file ${onBoard ? 'di questa cartella' : 'del progetto'} e scrivili dentro la pagina; metti in fondo, piccola, la data in cui li hai letti.
- Il pannello sta ${onBoard ? 'nella plancia, scura,' : 'nella pagina scura del progetto'} e deve stare bene da 300 px di larghezza in su.
- Non toccare altri file.

${panelUiSkill(layout: layout, look: look, accent: accent)}''';
}

/// One project's panels, in `~/.brainiac/custom_panels.json`.
class CustomPanelStore {
  const CustomPanelStore({this.home});

  static const int schemaVersion = 1;

  /// Null = the app's home ([appHomeDir], `$HOME` by default).
  final String? home;

  File get file =>
      File('${home ?? appHomeDir() ?? ''}/.brainiac/custom_panels.json');

  Map<String, Object?> _readRaw() {
    try {
      if (!file.existsSync()) return {};
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map || json['schema'] != schemaVersion) return {};
      final projects = json['projects'];
      if (projects is! Map) return {};
      return {
        for (final e in projects.entries)
          if (e.key is String) e.key as String: e.value,
      };
    } catch (_) {
      return {};
    }
  }

  bool _newerOnDisk() {
    try {
      if (!file.existsSync()) return false;
      final json = jsonDecode(file.readAsStringSync());
      final schema = json is Map ? json['schema'] : null;
      return schema is int && schema > schemaVersion;
    } catch (_) {
      return false;
    }
  }

  List<CustomPanel> load(String projectPath) {
    final key = CloudEngineStore.keyFor(projectPath);
    for (final e in _readRaw().entries) {
      if (CloudEngineStore.keyFor(e.key) != key) continue;
      final list = e.value;
      if (list is! List) return const [];
      final seen = <String>{};
      return [
        for (final j in list)
          if (CustomPanel.tryFromJson(j) case final c? when seen.add(c.id)) c,
      ];
    }
    return const [];
  }

  /// Writes [panels] for [projectPath]. False when the file could not be
  /// written (the previous one is intact) or a newer app wrote it.
  Future<bool> save(String projectPath, List<CustomPanel> panels) async {
    if (_newerOnDisk()) return false;
    final projects = _readRaw();
    final key = CloudEngineStore.keyFor(projectPath);
    projects.removeWhere((k, _) => CloudEngineStore.keyFor(k) == key);
    if (panels.isNotEmpty) {
      projects[key] = [for (final c in panels) c.toJson()];
    }
    try {
      await writeGatewayTokenFile(
        'custom_panels.json',
        const JsonEncoder.withIndent(
          '  ',
        ).convert({'schema': schemaVersion, 'projects': projects}),
        root: file.parent,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// [html] made safe to draw in a panel: a content security policy put
/// before anything of the page, so it is the head's first element whatever
/// the page says (a `<head>` inside a comment, a script before it), that
/// allows only what is inside the page (inline styles and scripts, `data:`
/// and `blob:` images and fonts) and no connection at all.
String isolatedPanelHtml(String html) =>
    '<!DOCTYPE html>'
    '<meta http-equiv="Content-Security-Policy" content="$kPanelCsp">'
    '$html';

const kPanelCsp =
    "default-src 'none'; script-src 'unsafe-inline'; "
    "style-src 'unsafe-inline'; img-src data: blob:; font-src data:; "
    "media-src data: blob:; connect-src 'none'; frame-src 'none'; "
    "form-action 'none'; base-uri 'none'";

/// One `- [ ]` line of a list panel's Markdown file.
class ChecklistItem {
  /// The line's index in the file (0-based).
  final int line;
  final bool done;
  final String text;
  const ChecklistItem(this.line, this.done, this.text);
}

final _checkLine = RegExp(r'^(\s*[-*+]\s+\[)([ xX])(\]\s?)(.*)$');

/// The ticks of [md]: every `- [ ]`/`- [x]` line, in order. Other lines
/// (titles, notes) stay in the file and are not shown.
List<ChecklistItem> checklistOf(String md) {
  final lines = md.split('\n');
  return [
    for (var i = 0; i < lines.length; i++)
      if (_checkLine.firstMatch(lines[i].replaceAll('\r', '')) case final m?)
        ChecklistItem(i, m.group(2) != ' ', m.group(4)!.trim()),
  ];
}

/// [md] with the tick on [line] flipped; unchanged when that line is not
/// a tick.
String toggledChecklist(String md, int line) {
  final lines = md.split('\n');
  if (line < 0 || line >= lines.length) return md;
  final m = _checkLine.firstMatch(lines[line]);
  if (m == null) return md;
  final flipped = m.group(2) == ' ' ? 'x' : ' ';
  final at = m.group(1)!.length; // the match starts the line (^)
  lines[line] = lines[line].replaceRange(at, at + 1, flipped);
  return lines.join('\n');
}

/// [md] with `- [ ] text` added at the end ([text] on one line).
String withChecklistItem(String md, String text) {
  final t = text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  if (t.isEmpty) return md;
  final sep = md.isEmpty || md.endsWith('\n') ? '' : '\n';
  return '$md$sep- [ ] $t\n';
}

/// Writes what was typed in «Crea un pannello» (a note's text, a list's
/// first things to do) into the panel's file at [rel] — only when the file
/// does not exist yet: a file of the person's is never written over. The
/// folder first, then the path again, so a link planted on the way out of
/// the project is caught once the folder exists. False when nothing was
/// written.
bool writeFirstPanelContent(String projectPath, String rel, String content) {
  if (content.trim().isEmpty) return false;
  final first = resolvePanelPath(projectPath, rel, mustExist: false);
  if (first == null ||
      FileSystemEntity.typeSync(first) != FileSystemEntityType.notFound) {
    return false;
  }
  try {
    Directory(p.dirname(first)).createSync(recursive: true);
    final path = resolvePanelPath(projectPath, rel, mustExist: false);
    if (path == null) return false;
    final f = File(path);
    f.createSync(exclusive: true);
    f.writeAsStringSync(content);
    return true;
  } on FileSystemException {
    return false;
  }
}
