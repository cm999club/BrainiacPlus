import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/run_tone.dart';
import 'vault_names.dart';
import 'vault_recap.dart';
import 'vault_run_note.dart';
import 'vault_text.dart';

// One JSON Canvas 1.0 board per project (F6 spec §6, D17). Pure Dart
// (D20), written by hand: no dependency.
//
// Obsidian rewrites a `.canvas` when it closes it, unless the bytes are the
// ones it would write: `{`, a tab, `"nodes":[`, one node per line after two
// tabs, compact, its keys in the order they came; the same for the edges;
// `}` with no line break after it; text that is not ASCII as it is (1.14.4,
// read in the bundle and seen in a scratch instance). The board is written
// that way, and the test compares it with what Obsidian wrote back.
//
// On the left, in a column, the runs of the project that wrote or proposed
// files — the 30 that ended last, the oldest at the top — each with its
// tone's colour; on the right a group per folder with a card per file. An
// edge goes to the group when a run touched more than 3 files of that
// folder, to each file otherwise: a run of 17 files draws one edge per
// folder, not 17. The head counts the runs left out. Ids come from what a
// node stands for, so a board keeps them across exports.

/// The colour of each tone on a board, as the app draws a run
/// (`RunToneStyle`): RGB. A Flutter test keeps the two equal.
const Map<RunTone, int> runToneRgb = {
  RunTone.passed: 0x4ADE80, // HudTheme.ok
  RunTone.attention: 0xF59E0B, // HudTheme.amber
  RunTone.failed: 0xEF4444, // HudTheme.danger
  RunTone.external: 0xC4C1E6, // GraphNodeStyle.neutral
  RunTone.unknown: 0xC4C1E6, // GraphNodeStyle.neutral
};

/// `#RRGGBB`, upper case, for an RGB [rgb].
String rgbHex(int rgb) =>
    '#${(rgb & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}';

/// How many runs a board draws at most (§12).
const int boardMaxRuns = 30;

/// The label of the group of the files at the project's root.
const String rootGroupLabel = '(radice del progetto)';

/// More files than this of one folder, and the run's edge goes to the
/// folder's group.
const int _filesBeforeGroupEdge = 3;

/// One file on a board.
class VaultBoardFile {
  const VaultBoardFile({
    required this.key,
    required this.folder,
    required this.note,
  });

  /// What the file is (its manifest source): its card's id comes from it.
  final String key;

  /// Its folder in the project, `''` at the root; for a file outside the
  /// project, where it is: the group's label.
  final String folder;

  /// Its note, as the card links it.
  final VaultRef note;
}

/// One run of a project, on its board or counted in the head.
class VaultBoardRun {
  const VaultBoardRun({
    required this.id,
    required this.note,
    required this.tone,
    this.startedAt,
    this.endedAt,
    this.files = const [],
    this.proposed = false,
  });

  final String id;

  /// Its note, the link showing its day and time.
  final VaultRef note;

  final RunToneInfo tone;
  final DateTime? startedAt;
  final DateTime? endedAt;

  /// The files it wrote, or proposed in Plan mode: the ones a board draws.
  final List<VaultBoardFile> files;

  /// Recorded in Plan mode: its files are proposals.
  final bool proposed;
}

/// What a project's board shows.
class VaultBoard {
  const VaultBoard({required this.project, required this.runs, this.runsView});

  /// The project's note, linked in the head.
  final VaultRef project;

  /// Its runs, in any order; a team's container is not one of them (its
  /// parts are, with their files: F4 D15).
  final List<VaultBoardRun> runs;

  /// `Esecuzioni.base`, where the runs a board leaves out are.
  final VaultRef? runsView;
}

// The layout, in canvas units.
const int _runX = 0;
const int _runWidth = 400;
const int _runHeight = 110;
const int _runStep = 130;
const int _headY = -200;
const int _headHeight = 120;
const int _moreHeight = 60;
const int _groupX = 560;
const int _groupWidth = 400;
const int _groupTop = 40;
const int _groupBottom = 20;
const int _groupGap = 40;
const int _fileInset = 20;
const int _fileWidth = 360;
const int _fileHeight = 60;
const int _fileGap = 20;

/// The board of [board] (§6), in Obsidian's format.
String renderProjectCanvas(VaultBoard board) {
  final taken = <String>{'head', 'more'};
  final drawable = board.runs.where((r) => r.files.isNotEmpty).toList();
  final left = board.runs.where((r) => r.files.isEmpty).toList();

  // The 30 that ended last, shown oldest first.
  DateTime? end(VaultBoardRun r) => r.endedAt ?? r.startedAt;
  final latest = drawable.toList()
    ..sort((a, b) {
      final byEnd = _compareDates(end(b), end(a));
      return byEnd != 0 ? byEnd : a.id.compareTo(b.id);
    });
  final drawn = latest.take(boardMaxRuns).toList()
    ..sort(
      (a, b) => compareRunsForNaming(a.startedAt, a.id, b.startedAt, b.id),
    );

  final nodes = <Map<String, Object>>[
    _text('head', _runX, _headY, _runWidth, _headHeight, _head(board, left)),
  ];

  final runIds = <String, String>{};
  for (var i = 0; i < drawn.length; i++) {
    final r = drawn[i];
    final id = _stableId('run', r.id, taken);
    runIds[r.id] = id;
    final n = r.files.length;
    final count = r.proposed
        ? (n == 1 ? '1 file proposto' : '$n file proposti')
        : '$n file';
    nodes.add(
      _text(
        id,
        _runX,
        i * _runStep,
        _runWidth,
        _runHeight,
        '**${r.note.link}**\n${mdText(r.tone.text)}\n$count',
        color: rgbHex(runToneRgb[r.tone.tone]!),
      ),
    );
  }
  final hidden = drawable.length - drawn.length;
  if (hidden > 0) {
    final where = board.runsView == null ? '' : ' in ${board.runsView!.link}';
    nodes.add(
      _text(
        'more',
        _runX,
        drawn.length * _runStep,
        _runWidth,
        _moreHeight,
        'e altre $hidden$where',
      ),
    );
  }

  // The files of the drawn runs, a group per folder: the folders by name,
  // the project's root last; the files by name.
  final byFolder = <String, Map<String, VaultBoardFile>>{};
  for (final r in drawn) {
    for (final f in r.files) {
      byFolder.putIfAbsent(f.folder, () => {})[f.key] ??= f;
    }
  }
  final folders = byFolder.keys.where((f) => f.isNotEmpty).toList()..sort();
  if (byFolder.containsKey('')) folders.add('');

  final groupIds = <String, String>{};
  final fileIds = <String, String>{};
  final sorted = <String, List<VaultBoardFile>>{};
  var y = 0;
  for (final folder in folders) {
    final files = sorted[folder] = byFolder[folder]!.values.toList()
      ..sort((a, b) {
        final byName = a.note.text.compareTo(b.note.text);
        return byName != 0 ? byName : a.key.compareTo(b.key);
      });
    final height =
        _groupTop +
        files.length * _fileHeight +
        (files.length - 1) * _fileGap +
        _groupBottom;
    final groupId = _stableId('group', folder, taken);
    groupIds[folder] = groupId;
    nodes.add({
      'id': groupId,
      'type': 'group',
      'x': _groupX,
      'y': y,
      'width': _groupWidth,
      'height': height,
      'label': folder.isEmpty ? rootGroupLabel : folder,
    });
    for (var j = 0; j < files.length; j++) {
      final f = files[j];
      final id = _stableId('file', f.key, taken);
      fileIds[f.key] = id;
      nodes.add(
        _text(
          id,
          _groupX + _fileInset,
          y + _groupTop + j * (_fileHeight + _fileGap),
          _fileWidth,
          _fileHeight,
          f.note.link,
        ),
      );
    }
    y += height + _groupGap;
  }

  // An edge per folder a run touched more than 3 files of, one per file
  // otherwise; in the order of the runs, then of the groups and files.
  final edges = <Map<String, Object>>[];
  void edge(String from, String to) => edges.add({
    'id': _stableId('edge', '$from\u0000$to', taken),
    'fromNode': from,
    'fromSide': 'right',
    'toNode': to,
    'toSide': 'left',
  });
  for (final r in drawn) {
    final mine = <String, Set<String>>{};
    for (final f in r.files) {
      mine.putIfAbsent(f.folder, () => {}).add(f.key);
    }
    for (final folder in folders) {
      final keys = mine[folder];
      if (keys == null) continue;
      if (keys.length > _filesBeforeGroupEdge) {
        edge(runIds[r.id]!, groupIds[folder]!);
        continue;
      }
      for (final f in sorted[folder]!) {
        if (keys.contains(f.key)) edge(runIds[r.id]!, fileIds[f.key]!);
      }
    }
  }
  return _canvasText(nodes, edges);
}

/// «14 esecuzioni · +8 senza file (4 da guardare, 4 fermate da fuori)».
String _head(VaultBoard board, List<VaultBoardRun> left) {
  final n = board.runs.length;
  final line = StringBuffer(n == 1 ? '1 esecuzione' : '$n esecuzioni');
  if (left.isNotEmpty) {
    final counts = <RunTone, int>{};
    for (final r in left) {
      counts[r.tone.tone] = (counts[r.tone.tone] ?? 0) + 1;
    }
    final parts = [
      for (final (tone, _, one, many) in runToneCounts)
        if (counts[tone] case final c?) '$c ${c == 1 ? one : many}',
    ];
    line.write(' · +${left.length} senza file (${parts.join(', ')})');
  }
  return '## ${board.project.link}\n$line';
}

int _compareDates(DateTime? a, DateTime? b) {
  if (a == null || b == null) {
    return a == null ? (b == null ? 0 : -1) : 1;
  }
  return a.compareTo(b);
}

Map<String, Object> _text(
  String id,
  int x,
  int y,
  int width,
  int height,
  String text, {
  String? color,
}) => {
  'id': id,
  'type': 'text',
  'x': x,
  'y': y,
  'width': width,
  'height': height,
  'text': text,
  'color': ?color,
};

/// `<prefix>-` and the first 6 hexadecimal digits of the SHA-256 of [key];
/// 8, 10 … on the rare id already [taken] by another key of this board.
String _stableId(String prefix, String key, Set<String> taken) {
  final hex = sha256.convert(utf8.encode(key)).toString();
  for (var n = 6; n <= hex.length; n += 2) {
    final id = '$prefix-${hex.substring(0, n)}';
    if (taken.add(id)) return id;
  }
  throw StateError('two keys of one board with one SHA-256: $key');
}

/// The canvas as Obsidian writes it back.
String _canvasText(
  List<Map<String, Object>> nodes,
  List<Map<String, Object>> edges,
) {
  String list(List<Map<String, Object>> items) => items.isEmpty
      ? '[]'
      : '[\n${[for (final item in items) '\t\t${jsonEncode(item)}'].join(',\n')}\n\t]';
  return '{\n\t"nodes":${list(nodes)},\n\t"edges":${list(edges)}\n}';
}

// ── Checking ────────────────────────────────────────────────────────────

const Set<String> _nodeTypes = {'text', 'file', 'link', 'group'};
const Set<String> _sides = {'top', 'right', 'bottom', 'left'};
const Set<String> _ends = {'none', 'arrow'};
final RegExp _presetColour = RegExp(r'^[1-6]$');
final RegExp _hexColour = RegExp(r'^#[0-9A-Fa-f]{6}$');

/// What is wrong with [text] as a JSON Canvas 1.0 file: one sentence per
/// problem, none when it is a canvas. Ids must be unique across nodes and
/// edges; coordinates and sizes integers; every edge between two nodes of
/// the canvas; a colour `"1"`–`"6"` or `#RRGGBB`.
List<String> validateJsonCanvas(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException catch (e) {
    return ['not JSON: ${e.message}'];
  }
  if (json is! Map) return ['not a JSON object'];
  final problems = <String>[];
  final ids = <String>{};
  final nodeIds = <String>{};

  void checkColour(Map<dynamic, dynamic> item, String id) {
    if (!item.containsKey('color')) return;
    final c = item['color'];
    if (c is! String ||
        !(_presetColour.hasMatch(c) || _hexColour.hasMatch(c))) {
      problems.add('$id: colour $c is not "1"–"6" or #RRGGBB');
    }
  }

  String? idOf(Map<dynamic, dynamic> item, String what) {
    final id = item['id'];
    if (id is! String || id.isEmpty) {
      problems.add('a $what without an id');
      return null;
    }
    if (!ids.add(id)) problems.add('$id: the id is used twice');
    return id;
  }

  final nodes = json['nodes'] ?? const [];
  final edges = json['edges'] ?? const [];
  if (nodes is! List) problems.add('nodes is not a list');
  if (edges is! List) problems.add('edges is not a list');

  for (final node in nodes is List ? nodes : const []) {
    if (node is! Map) {
      problems.add('a node is not an object');
      continue;
    }
    final id = idOf(node, 'node');
    if (id == null) continue;
    nodeIds.add(id);
    final type = node['type'];
    if (!_nodeTypes.contains(type)) problems.add('$id: unknown type $type');
    for (final key in const ['x', 'y', 'width', 'height']) {
      if (node[key] is! int) problems.add('$id: $key is not an integer');
    }
    final required = switch (type) {
      'text' => 'text',
      'file' => 'file',
      'link' => 'url',
      _ => null,
    };
    if (required != null && node[required] is! String) {
      problems.add('$id: a $type node without its $required');
    }
    if (node.containsKey('label') && node['label'] is! String) {
      problems.add('$id: label is not text');
    }
    checkColour(node, id);
  }

  for (final edge in edges is List ? edges : const []) {
    if (edge is! Map) {
      problems.add('an edge is not an object');
      continue;
    }
    final id = idOf(edge, 'edge');
    if (id == null) continue;
    for (final end in const ['fromNode', 'toNode']) {
      final target = edge[end];
      if (target is! String || !nodeIds.contains(target)) {
        problems.add('$id: $end $target is not a node of the canvas');
      }
    }
    for (final side in const ['fromSide', 'toSide']) {
      if (edge.containsKey(side) && !_sides.contains(edge[side])) {
        problems.add('$id: $side ${edge[side]} is not a side');
      }
    }
    for (final end in const ['fromEnd', 'toEnd']) {
      if (edge.containsKey(end) && !_ends.contains(edge[end])) {
        problems.add('$id: $end ${edge[end]} is not an end');
      }
    }
    if (edge.containsKey('label') && edge['label'] is! String) {
      problems.add('$id: label is not text');
    }
    checkColour(edge, id);
  }
  return problems;
}
