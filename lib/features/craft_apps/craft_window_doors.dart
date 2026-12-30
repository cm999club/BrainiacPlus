/// How each Craft app lets an agent into its open window, and where it keeps
/// the person's permission.
///
/// Measured app by app on 2026-12-30, with throwaway homes: no app has the
/// same file in the same place, and the wrong one is ignored in silence. An
/// app that is not here works out of sight, as before.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'craft_mcp.dart' show kFlatpakPath;
import 'craft_suite.dart';

/// The way in of one app.
class CraftDoor {
  /// The app publishes a port and a token by itself when [file] says agents
  /// may come in.
  const CraftDoor.settings(
    this.file, {
    this.at = const [],
    this.switchAt,
    this.inData = false,
    this.suite = false,
    this.fenced = true,
  }) : join = null,
       roots = false;

  /// The app takes agents only when it is started with `--control PORT` and
  /// a token: BrainiacPlus opens a window of its own. [join] is what its
  /// command line needs to reach it, `PORT` aside.
  const CraftDoor.port(this.join, {this.roots = false, this.fenced = false})
    : file = '',
      at = const [],
      switchAt = null,
      inData = false,
      suite = false;

  final String file;

  /// Where the agents' settings are inside [file]; the TOML section for a
  /// `.toml`.
  final List<String> at;

  /// Where `connectAgents` is, when it is not with the others.
  final List<String>? switchAt;

  /// In the app's data folder, not in its settings one.
  final bool inData;

  /// No switch of its own: it listens to the one the Launcher keeps for the
  /// whole suite. A Flatpak has its private copy, so the switch opens that
  /// app alone; an AppImage shares the real one, and stays out of here.
  final bool suite;

  /// Whether the window keeps agents inside the folder chosen.
  final bool fenced;

  final List<String>? join;

  /// Whether its command line must be told the folders.
  final bool roots;
}

const _doors = <String, CraftDoor>{
  'photocraft': CraftDoor.settings('preferences.json', at: ['integrations']),
  'designcraft': CraftDoor.settings('agents.json'),
  'vectorcraft': CraftDoor.settings('agents.json'),
  'wordcraft': CraftDoor.settings('config.toml', at: ['integrations']),
  'figcraft': CraftDoor.settings(
    'state.json',
    at: ['prefs', 'agents'],
    switchAt: ['prefs'],
  ),
  'texturecraft': CraftDoor.settings('agents.json', inData: true),
  'materialcraft': CraftDoor.settings('agents.json', inData: true),
  'deckcraft': CraftDoor.settings('agents.json', suite: true),
  'effectcraft': CraftDoor.settings('agents.json', suite: true),
  'cadcraft': CraftDoor.settings('agent-settings.json', suite: true),
  'lightcraft': CraftDoor.settings(
    'agent-settings.json',
    suite: true,
    fenced: false,
  ),
  'filmcraft': CraftDoor.port(['--bridge', '127.0.0.1:PORT', 'mcp']),
  'gridcraft': CraftDoor.port(['mcp', '--connect', 'PORT']),
  'soundcraft': CraftDoor.port(['mcp', '--connect', 'PORT']),
  'solidcraft': CraftDoor.port(['mcp', '--connect', '127.0.0.1:PORT']),
  'anicraft': CraftDoor.port(
    ['mcp', '--bridge', 'PORT'],
    roots: true,
    fenced: true,
  ),
};

/// Null for an app that can not work in its window, installed as it is.
CraftDoor? craftDoorOf(CraftApp app, {required bool flatpak}) {
  final door = _doors[app.id];
  return door == null || (door.suite && !flatpak) ? null : door;
}

/// The folders agents may use in the window; null while they stay out.
typedef CraftLeave = ({String read, String write});

/// The permission of one installed app, on disk.
class CraftWindowPermission {
  CraftWindowPermission(
    this.app,
    this.door, {
    required this.home,
    required this.flatpak,
  });

  final CraftApp app;
  final CraftDoor door;
  final String home;
  final bool flatpak;

  String _base({required bool data}) => flatpak
      ? p.join(home, '.var', 'app', app.flatpakId, data ? 'data' : 'config')
      : p.join(home, data ? '.local/share' : '.config');

  /// Where the app keeps its settings, and publishes its port and token.
  String get folder =>
      p.join(_base(data: door.inData), app.mcp?.settingsDir ?? app.id);

  File get _file => File(p.join(folder, door.file));

  /// Ours, for the windows BrainiacPlus opens itself. A command of the agent
  /// sees `~/.brainiac` read-only: it can not let itself in.
  File get _ours => File(p.join(home, '.brainiac', 'craft_windows.json'));

  File get _suiteFlags =>
      File(p.join(_base(data: false), 'ArtCraft', 'flags.toml'));
  File get _suiteApps =>
      File(p.join(_base(data: false), 'ArtCraft', 'mcp', 'apps.json'));

  bool get _toml => door.file.endsWith('.toml');

  Future<CraftLeave?> read() async {
    try {
      if (door.join != null) {
        final folder = (await _json(_ours))[app.id];
        return folder is String && p.isAbsolute(folder)
            ? (read: folder, write: folder)
            : null;
      }
      final Map<String, Object?> agents;
      if (_toml) {
        agents = _section(await _text(_file), door.at.single);
      } else {
        final json = await _json(_file);
        agents = {..._at(json, door.at)};
        if (door.switchAt case final up?) {
          agents['connectAgents'] = _at(json, up)['connectAgents'];
        }
      }
      // A missing `allowAgentControl` is a yes for the apps.
      if (agents['allowAgentControl'] == false) return null;
      if (door.suite ? !await _suiteOn() : agents['connectAgents'] != true) {
        return null;
      }
      return switch (agents) {
        {'readRoot': final String read, 'writeRoot': final String write}
            when p.isAbsolute(read) && p.isAbsolute(write) =>
          (read: read, write: write),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  /// Lets agents in, with [leave] as their folder, or keeps them out when it
  /// is null. Every other setting stays as it is. Throws [FormatException],
  /// with nothing written, for a file that is not what is expected.
  Future<void> write(String? leave) async {
    if (door.join != null) {
      final json = await _json(_ours);
      leave == null ? json.remove(app.id) : json[app.id] = leave;
      return _replace(_ours, _pretty(json));
    }
    final agents = <String, Object>{
      'allowAgentControl': leave != null,
      if (!door.suite) 'connectAgents': leave != null,
      if (leave != null) ...{'readRoot': leave, 'writeRoot': leave},
    };
    final String text;
    if (_toml) {
      text = _withSection(await _text(_file), door.at.single, agents);
    } else {
      final json = await _json(_file);
      if (door.switchAt case final up?) {
        _at(json, up)['connectAgents'] = agents.remove('connectAgents');
      }
      _at(json, door.at).addAll(agents);
      text = _pretty(json);
    }
    if (door.suite && leave != null) await _turnSuiteOn();
    await _replace(_file, text);
  }

  Future<bool> _suiteOn() async {
    if (_section(await _text(_suiteFlags), 'flags')['AI-MCP'] != true) {
      return false;
    }
    final apps = (await _json(_suiteApps))['apps'];
    return apps is List && apps.any((a) => a is Map && a['id'] == app.id);
  }

  Future<void> _turnSuiteOn() async {
    if (await _suiteOn()) return;
    final flags = _withSection(await _text(_suiteFlags), 'flags', const {
      'AI-MCP': true,
    });
    final json = await _json(_suiteApps);
    final apps = json['apps'] ??= <Object?>[];
    if (apps is! List) throw const FormatException('unexpected settings');
    json['version'] ??= 1;
    apps
      ..removeWhere((a) => a is Map && a['id'] == app.id)
      ..add({
        'id': app.id,
        'name': app.name,
        'command': kFlatpakPath,
        'args': ['run', '--command=${app.cliName}', app.flatpakId, 'mcp'],
      });
    await _replace(_suiteApps, _pretty(json));
    await _replace(_suiteFlags, flags);
  }
}

Future<String> _text(File file) async =>
    await file.exists() ? await file.readAsString() : '';

Future<Map<String, Object?>> _json(File file) async {
  if (!await file.exists()) return {};
  final json = jsonDecode(await file.readAsString());
  if (json is Map<String, Object?>) return json;
  throw const FormatException('unexpected settings');
}

/// The object at [path] in [json], made on the way when missing.
Map<String, Object?> _at(Map<String, Object?> json, List<String> path) {
  var here = json;
  for (final key in path) {
    final next = here[key] ??= <String, Object?>{};
    if (next is! Map<String, Object?>) {
      throw const FormatException('unexpected settings');
    }
    here = next;
  }
  return here;
}

String _pretty(Object json) => const JsonEncoder.withIndent('  ').convert(json);

Future<void> _replace(File file, String text) async {
  await file.parent.create(recursive: true);
  final part = File('${file.path}.tmp');
  await part.writeAsString(text, flush: true);
  await part.rename(file.path);
}

final _header = RegExp(r'^\s*\[+\s*([^\[\]]+?)\s*\]+\s*(#.*)?$');
final _pair = RegExp(r'^\s*([A-Za-z0-9_-]+)\s*=\s*(.*?)\s*$');

/// The switches and texts of one `[section]` of a TOML file, as these apps
/// write them: one per line. Anything else in it is skipped.
Map<String, Object?> _section(String toml, String section) {
  final out = <String, Object?>{};
  var inside = false;
  for (final line in const LineSplitter().convert(toml)) {
    if (_header.firstMatch(line) case final header?) {
      inside = header[1] == section;
    } else if (inside) {
      final pair = _pair.firstMatch(line);
      if (pair == null) continue;
      final value = pair[2]!;
      if (value == 'true' || value == 'false') {
        out[pair[1]!] = value == 'true';
      } else if (value.length > 1 &&
          value.startsWith("'") &&
          value.endsWith("'")) {
        out[pair[1]!] = value.substring(1, value.length - 1);
      } else if (value.startsWith('"')) {
        try {
          out[pair[1]!] = jsonDecode(value);
        } on FormatException {
          // Not a text on one line: not one of ours.
        }
      }
    }
  }
  return out;
}

/// [toml] with [values] in its `[section]`, and every other line as it was.
String _withSection(String toml, String section, Map<String, Object> values) {
  // The same thing written another way: two would make the file invalid.
  if (RegExp('^\\s*$section\\s*[.=]', multiLine: true).hasMatch(toml)) {
    throw const FormatException('unexpected settings');
  }
  // JSON writes a switch and a text as TOML does.
  final ours = [
    for (final e in values.entries) '${e.key} = ${jsonEncode(e.value)}',
  ];
  final out = <String>[];
  var inside = false;
  var placed = false;
  for (final line in const LineSplitter().convert(toml)) {
    if (_header.firstMatch(line) case final header?) {
      inside = header[1] == section;
      out.add(line);
      if (inside && !placed) {
        out.addAll(ours);
        placed = true;
      }
    } else if (!inside || !values.containsKey(_pair.firstMatch(line)?[1])) {
      out.add(line);
    }
  }
  if (!placed) out.addAll([if (out.isNotEmpty) '', '[$section]', ...ours]);
  return '${out.join('\n')}\n';
}
