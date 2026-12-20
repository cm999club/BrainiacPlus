/// La lingua con cui l'agente propone modifiche alla stanza, in Dart puro.
///
/// L'agente non scrive `SceneOp` (componenti annidati, un `kind` per
/// ognuno): scrive righe piatte, «add», «panel», «move», «color»,
/// «rename», «remove», che qui diventano le modifiche vere. Tutto quello
/// che arriva è testo di un modello: ogni campo si controlla, e il confine
/// resta il validatore della stanza (`validateOps`, `fromAgent`).
library;

import 'dart:convert';
import 'dart:math' as math;

import '../math/vec3.dart';
import '../scene/components.dart';
import '../scene/entity.dart';
import '../scene/layers.dart';
import '../scene/scene_ops.dart';
import '../scene/validator.dart';
import '../scene/wall_panels.dart';

/// Quanto può essere lungo il testo delle modifiche di una proposta.
const int kMaxAgentOpsChars = 16000;

/// Quanto può essere lunga la motivazione di una proposta.
const int kMaxRationaleChars = 400;

/// Le modifiche lette, o perché non si leggono (in inglese: lo legge il
/// modello).
typedef AgentOpsRead = ({List<SceneOp> ops, String? error});

AgentOpsRead _bad(String why) => (ops: const [], error: why);

/// Legge [text], una lista JSON di righe, contro [scene] (la stanza di
/// adesso: «move» e «color» partono dall'oggetto com'è). [editable] sono
/// gli oggetti che una proposta può cambiare: quelli messi dall'agente.
/// Quelli della persona stanno sopra ogni proposta, e una modifica lì non
/// avrebbe effetto: si rifiuta dicendolo. Null: tutti.
AgentOpsRead parseAgentOps(
  String text,
  ResolvedScene scene, {
  Set<String>? editable,
}) {
  if (text.length > kMaxAgentOpsChars) {
    return _bad('"content" is too long: at most $kMaxAgentOpsChars chars.');
  }
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return _bad('"content" is not valid JSON: send a JSON array of ops.');
  }
  if (json is! List || json.isEmpty) {
    return _bad('"content" must be a non-empty JSON array of ops.');
  }
  final ops = <SceneOp>[];
  // Gli oggetti come saranno dopo le righe già lette: una riga può
  // spostare quello che la precedente ha messo.
  final now = Map<String, SceneEntity>.of(scene.entities);
  final mine = <String>{...?editable};
  for (final (i, row) in json.indexed) {
    if (row is! Map) return _bad('op ${i + 1} is not a JSON object.');
    final String? why;
    try {
      why = _row(
        row.cast<String, Object?>(),
        now,
        ops,
        editable == null ? null : mine,
      );
    } on FormatException catch (e) {
      return _bad('op ${i + 1}: ${e.message}');
    }
    if (why != null) return _bad('op ${i + 1}: $why');
  }
  return (ops: ops, error: null);
}

String? _row(
  Map<String, Object?> row,
  Map<String, SceneEntity> now,
  List<SceneOp> out,
  Set<String>? mine,
) {
  final op = row['op'];
  final id = row['id'];
  if (id is! String || id.isEmpty) return 'missing "id".';
  if (op == 'add' || op == 'panel') {
    if (!now.containsKey(id)) mine?.add(id);
  } else if (mine != null && now.containsKey(id) && !mine.contains(id)) {
    return '«$id» belongs to the user (or is the room itself): a proposal '
        'cannot change it. Propose something next to it instead.';
  }
  void put(SceneOp o, SceneEntity? after) {
    out.add(o);
    if (after == null) {
      now.remove(id);
    } else {
      now[id] = after;
    }
  }

  switch (op) {
    case 'add':
      if (now.containsKey(id)) return '«$id» already exists: pick a new id.';
      final shape = _enum(row['shape'], ShapeKind.values, ShapeKind.box);
      if (shape == null) {
        return '"shape" must be one of: '
            '${ShapeKind.values.map((s) => s.name).join(', ')}.';
      }
      final size = _vec(row['size'], 'size') ?? Shape.defaultSize;
      final token = _enum(row['color'], HudToken.values, HudToken.indigo);
      if (token == null) return _colors;
      final glow = _num(row['glow'], 'glow') ?? 0;
      // Senza posto: appoggiato al pavimento, davanti al Core.
      final pos = _vec(row['pos'], 'pos') ?? Vec3(0, size.y / 2, 2);
      final label = row['label'];
      if (label != null && label is! String) return '"label" must be text.';
      final entity = SceneEntity(
        id: id,
        name: _name(row['name']),
        components: [
          Placement(pos: pos, rotY: _degrees(row['rotY']), scale: 1),
          Shape(shape: shape, size: size),
          Finish(token: token, emissive: glow),
          if (label is String && label.isNotEmpty) Label3d(label),
        ],
      );
      put(AddEntity(entity), entity);
    case 'panel':
      if (now.containsKey(id)) return '«$id» already exists: pick a new id.';
      final tile = row['tile'];
      if (tile is! String || tile.isEmpty) return 'missing "tile".';
      final wall = _enum(row['wall'], Wall.values, Wall.back);
      if (wall == null) return '"wall" must be one of: back, left, right.';
      final panel = WallPanel(tile, width: _num(row['width'], 'width') ?? 1.6);
      final along = _num(row['along'], 'along') ?? 0;
      final height = _num(row['height'], 'height') ?? kPanelHeight;
      final entity = SceneEntity(
        id: id,
        name: _name(row['name']),
        components: [
          hugWall(
            Placement(
              pos: wall == Wall.back
                  ? Vec3(along, height, 0)
                  : Vec3(0, height, along),
            ),
            panel,
            wall: wall,
          ),
          panel,
        ],
      );
      put(AddEntity(entity), entity);
    case 'move':
      final e = now[id];
      if (e == null) return '«$id» is not in the room.';
      final was = e.get<Placement>() ?? const Placement();
      var next = Placement(
        pos: _vec(row['pos'], 'pos') ?? was.pos,
        rotY: row['rotY'] == null ? was.rotY : _degrees(row['rotY']),
        scale: _num(row['scale'], 'scale') ?? was.scale,
      );
      // Un pannello resta alla sua parete.
      if (e.get<WallPanel>() case final panel?) next = hugWall(next, panel);
      put(SetComponent(id, next), e.withComponent(next));
    case 'color':
      final e = now[id];
      if (e == null) return '«$id» is not in the room.';
      final was = e.get<Finish>() ?? const Finish();
      final token = _enum(row['color'], HudToken.values, was.token);
      if (token == null) return _colors;
      final next = Finish(
        token: token,
        emissive: _num(row['glow'], 'glow') ?? was.emissive,
      );
      put(SetComponent(id, next), e.withComponent(next));
    case 'rename':
      final e = now[id];
      if (e == null) return '«$id» is not in the room.';
      final name = row['name'];
      if (name is! String || name.trim().isEmpty) return 'missing "name".';
      put(RenameEntity(id, name.trim()), e.renamed(name.trim()));
    case 'remove':
      if (!now.containsKey(id)) return '«$id» is not in the room.';
      put(RemoveEntity(id), null);
    default:
      return '"op" must be one of: add, panel, move, color, rename, remove.';
  }
  return null;
}

final String _colors =
    '"color" must be one of: '
    '${HudToken.values.map((t) => t.name).join(', ')}.';

String _name(Object? v) => v is String ? v.trim() : '';

T? _enum<T extends Enum>(Object? v, List<T> values, T fallback) {
  if (v == null) return fallback;
  for (final e in values) {
    if (e.name == v) return e;
  }
  return null;
}

double? _num(Object? v, String field) {
  if (v == null) return null;
  if (v is num && v.isFinite) return v.toDouble();
  throw FormatException('"$field" must be a finite number.');
}

Vec3? _vec(Object? v, String field) {
  if (v == null) return null;
  if (v is List && v.length == 3 && v.every((n) => n is num && n.isFinite)) {
    return Vec3(
      (v[0] as num).toDouble(),
      (v[1] as num).toDouble(),
      (v[2] as num).toDouble(),
    );
  }
  throw FormatException('"$field" must be [x, y, z] in metres.');
}

/// I gradi che scrive il modello, in radianti.
double _degrees(Object? v) => ((_num(v, 'rotY') ?? 0) * math.pi) / 180;

String _n(double v) {
  final s = v.toStringAsFixed(2);
  return s.contains('.')
      ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')
      : s;
}

String _v(Vec3 v) => '[${_n(v.x)}, ${_n(v.y)}, ${_n(v.z)}]';

/// Una modifica come la legge la persona nella revisione, in una riga.
String agentOpLine(SceneOp op, ResolvedScene before) {
  String called(String id) {
    final name = before.entities[id]?.name;
    return name == null || name.isEmpty ? '«$id»' : '«$name»';
  }

  return switch (op) {
    AddEntity(:final entity) => switch (entity.get<WallPanel>()) {
      final panel? =>
        'Nuovo pannello «${entity.name.isEmpty ? entity.id : entity.name}»: ${panel.tileType}, '
            'parete ${_wallWord(wallOfRot((entity.get<Placement>() ?? const Placement()).rotY))}',
      null =>
        'Nuovo oggetto «${entity.name.isEmpty ? entity.id : entity.name}»: '
            '${_shapeWord(entity.get<Shape>()?.shape ?? ShapeKind.box)} in '
            '${_v((entity.get<Placement>() ?? const Placement()).pos)}',
    },
    SetComponent(:final entityId, component: final Placement p) =>
      'Sposta ${called(entityId)} in ${_v(p.pos)}',
    SetComponent(:final entityId, component: final Finish f) =>
      'Colora ${called(entityId)}: ${f.token.name}',
    SetComponent(:final entityId) => 'Cambia ${called(entityId)}',
    RemoveComponent(:final entityId) => 'Cambia ${called(entityId)}',
    RemoveEntity(:final entityId) => 'Toglie ${called(entityId)}',
    RenameEntity(:final entityId, :final name) =>
      'Rinomina ${called(entityId)} in «$name»',
    GroupOp(:final label) => label,
  };
}

String _wallWord(Wall w) => switch (w) {
  Wall.back => 'di fondo',
  Wall.left => 'sinistra',
  Wall.right => 'destra',
};

String _shapeWord(ShapeKind s) => switch (s) {
  ShapeKind.box => 'cubo',
  ShapeKind.cylinder => 'cilindro',
  ShapeKind.sphere => 'sfera',
  ShapeKind.torus => 'anello',
  ShapeKind.plane => 'piano',
};

/// La stanza come la legge il modello: misure, oggetti, quanto resta, e
/// come si scrive una proposta. In inglese e breve: ogni carattere è
/// contesto.
String describeRoomForAgent(
  ResolvedScene scene, {
  required String roomName,
  required Set<String> tileTypes,
  required int pendingProposals,
  required int maxProposals,
  Set<String>? editable,
  Map<String, AssetShape> assets = const {},
  SceneBudgets budgets = const SceneBudgets(),
}) {
  final usage = usageOf(scene, assets);
  final b = StringBuffer()
    ..writeln('Room «$roomName» (Workspace V.3D).')
    ..writeln(
      'Space: floor x and z from -4 to 4 m, height y from 0 to 3.2 m; the '
      'Core is a sphere at the centre [0, 1.2, 0], keep about 1.5 m clear '
      'around it. "pos" is the CENTRE of an object: on the floor, y = half '
      'its height. Walls: back (z = -4), left (x = -4), right (x = 4); the '
      'front is open.',
    )
    ..writeln(
      'Used: ${usage.objects} of ${budgets.entities} objects, '
      '${scene.entities.values.where((e) => e.get<WallPanel>() != null).length} '
      'of ${budgets.panels} wall panels. Proposals waiting for the user: '
      '$pendingProposals of $maxProposals.',
    )
    ..writeln('Objects:');
  final ids = scene.entities.keys.where((id) => id != 'core').toList()..sort();
  if (ids.isEmpty) b.writeln('- (none)');
  var locked = false;
  for (final id in ids) {
    final e = scene.entities[id]!;
    final place = e.get<Placement>() ?? const Placement();
    final what = e.get<Workstation>() != null
        ? 'workstation (the user\'s: never touch it)'
        : switch (e.get<WallPanel>()) {
            final p? =>
              'panel ${p.tileType} on the ${wallOfRot(place.rotY).name} wall',
            null =>
              e.get<MeshRef>() != null
                  ? 'model'
                  : e.get<Furniture>() != null
                  ? 'furniture'
                  : (e.get<Shape>()?.shape ?? ShapeKind.box).name,
          };
    final size = baseSizeOf(e, assets);
    final theirs = editable != null && !editable.contains(id);
    locked = locked || theirs;
    b.writeln(
      '- $id${e.name.isEmpty ? '' : ' «${e.name}»'}${theirs ? ' *' : ''}: '
      '$what, pos ${_v(place.pos)}, size ${_v(size * place.scale)}',
    );
  }
  if (locked) {
    b.writeln(
      '* = the user\'s own: you cannot move, recolour, rename or remove it.',
    );
  }
  final tiles = tileTypes.where((t) => t != 'core').toList()..sort();
  b
    ..writeln(
      'To change the room call action "propose" with "reason" (why, one '
      'sentence, Italian) and "content": a JSON array of at most '
      '${budgets.opsPerProposal} ops. Nothing changes until the user '
      'accepts the proposal in the room. Objects must not overlap each '
      'other. Ops:',
    )
    ..writeln(
      '{"op":"add","id":"lampada","name":"Lampada","shape":"'
      '${ShapeKind.values.map((s) => s.name).join('|')}","pos":[x,y,z],'
      '"size":[w,h,d],"color":"'
      '${HudToken.values.map((t) => t.name).join('|')}","glow":0..1,'
      '"rotY":degrees,"label":"text"}',
    )
    ..writeln(
      '{"op":"panel","id":"pannello-x","tile":"${tiles.join('|')}",'
      '"wall":"back|left|right","along":metres from the wall\'s centre,'
      '"height":metres,"width":metres}  (a live dashboard widget)',
    )
    ..writeln('{"op":"move","id":"...","pos":[x,y,z],"rotY":degrees,"scale":n}')
    ..writeln('{"op":"color","id":"...","color":"...","glow":0..1}')
    ..writeln('{"op":"rename","id":"...","name":"..."}')
    ..write('{"op":"remove","id":"..."}  ids: lowercase, digits, hyphens.');
  return '$b';
}
