/// La stanza a strati: la base, un strato per ogni proposta dell'agente
/// accettata, e in cima le modifiche della persona.
///
/// Nessuno strato cancella quello sotto: togliere un contributo dell'agente
/// è togliere il suo strato, e la stanza base resta sempre lì. Lo stato è
/// immutabile; [resolve] ne fa la stanza da disegnare.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'base_room.dart';
import 'components.dart';
import 'entity.dart';
import 'scene_ops.dart';

/// Quante modifiche può avere uno strato letto da un file: ben oltre l'uso
/// vero, abbastanza poche perché un file ostile non blocchi l'app.
const kMaxLayerOps = 5000;

/// Chi ha fatto uno strato.
sealed class LayerOrigin {
  const LayerOrigin();

  Map<String, Object?> toJson();

  static LayerOrigin fromJson(Object? json) {
    if (json is! Map) throw sceneFormat('«origin» deve essere un oggetto.');
    return switch (json['type']) {
      'user' => const UserOrigin(),
      'base' => const BaseOrigin(),
      'agent' => AgentOrigin(
        runId: stringFromJson(json['runId'], 'runId'),
        model: stringFromJson(json['model'], 'model'),
      ),
      _ => throw sceneFormat('«origin.type» deve essere user, agent o base.'),
    };
  }
}

class UserOrigin extends LayerOrigin {
  const UserOrigin();

  @override
  Map<String, Object?> toJson() => {'type': 'user'};
}

class BaseOrigin extends LayerOrigin {
  const BaseOrigin();

  @override
  Map<String, Object?> toJson() => {'type': 'base'};
}

/// Una run dell'agente, col motore e il modello che l'hanno scritta.
class AgentOrigin extends LayerOrigin {
  final String runId;
  final String model;

  const AgentOrigin({required this.runId, required this.model});

  @override
  Map<String, Object?> toJson() => {
    'type': 'agent',
    'runId': runId,
    'model': model,
  };
}

class SceneLayer {
  final String id;
  final LayerOrigin origin;

  /// Perché esiste: la motivazione della proposta, in italiano.
  final String reason;
  final bool enabled;
  final DateTime? acceptedAt;
  final List<SceneOp> ops;

  SceneLayer({
    required this.id,
    required this.origin,
    this.reason = '',
    this.enabled = true,
    this.acceptedAt,
    Iterable<SceneOp> ops = const [],
  }) : ops = List.unmodifiable(ops);

  SceneLayer copyWith({bool? enabled, Iterable<SceneOp>? ops}) => SceneLayer(
    id: id,
    origin: origin,
    reason: reason,
    enabled: enabled ?? this.enabled,
    acceptedAt: acceptedAt,
    ops: ops ?? this.ops,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'origin': origin.toJson(),
    if (reason.isNotEmpty) 'reason': reason,
    if (!enabled) 'enabled': false,
    if (acceptedAt != null) 'acceptedAt': acceptedAt!.toUtc().toIso8601String(),
    'ops': [for (final o in ops) o.toJson()],
  };

  static SceneLayer fromJson(Map<String, Object?> json) {
    final ops = json['ops'] ?? const [];
    if (ops is! List) throw sceneFormat('«ops» deve essere una lista.');
    // I figli di un lotto contano uno per uno, e si contano prima di
    // leggerli.
    var count = 0;
    for (final o in ops) {
      final inner = o is Map && o['op'] == 'group' ? o['ops'] : null;
      count += inner is List ? inner.length : 1;
    }
    if (count > kMaxLayerOps) {
      throw sceneFormat(
        'Troppe modifiche in uno strato: $count, al massimo '
        '$kMaxLayerOps.',
      );
    }
    final at = json['acceptedAt'];
    final enabled = json['enabled'] ?? true;
    if (enabled is! bool) {
      throw sceneFormat('«enabled» deve essere vero o falso.');
    }
    final reason = json['reason'] ?? '';
    if (reason is! String) throw sceneFormat('«reason» deve essere un testo.');
    return SceneLayer(
      id: stringFromJson(json['id'], 'id'),
      origin: LayerOrigin.fromJson(json['origin']),
      reason: reason,
      enabled: enabled,
      acceptedAt: at == null
          ? null
          : DateTime.tryParse(stringFromJson(at, 'acceptedAt')) ??
                (throw sceneFormat('«acceptedAt» non è una data.')),
      ops: [
        for (final o in ops)
          if (o is Map)
            SceneOp.fromJson(o.cast<String, Object?>())
          else
            throw sceneFormat('Una modifica non è un oggetto JSON.'),
      ],
    );
  }
}

/// Tutto quello che la persona e l'agente hanno aggiunto alla stanza base.
class WorkspaceState {
  /// Le proposte accettate, nell'ordine in cui sono state accettate.
  final List<SceneLayer> agentLayers;

  /// Le modifiche della persona: vincono su tutto.
  final SceneLayer user;

  /// Quante modifiche ha visto lo stato: cresce di uno per ogni cambio.
  final int seq;

  WorkspaceState({
    Iterable<SceneLayer> agentLayers = const [],
    SceneLayer? user,
    this.seq = 0,
  }) : agentLayers = List.unmodifiable(agentLayers),
       user = user ?? SceneLayer(id: 'user', origin: const UserOrigin());

  static final empty = WorkspaceState();

  WorkspaceState _next({Iterable<SceneLayer>? agentLayers, SceneLayer? user}) =>
      WorkspaceState(
        agentLayers: agentLayers ?? this.agentLayers,
        user: user ?? this.user,
        seq: seq + 1,
      );

  /// Una modifica della persona in cima.
  WorkspaceState withUserOp(SceneOp op) =>
      _next(user: user.copyWith(ops: [...user.ops, op]));

  /// Toglie l'ultima modifica della persona (un lotto intero è una
  /// modifica sola); uguale se non ce n'è.
  WorkspaceState undoUser() => user.ops.isEmpty
      ? this
      : _next(
          user: user.copyWith(ops: user.ops.sublist(0, user.ops.length - 1)),
        );

  /// Aggiunge lo strato di una proposta accettata.
  WorkspaceState accept(SceneLayer layer) {
    if (layer.id == user.id || agentLayers.any((l) => l.id == layer.id)) {
      throw StateError('Esiste già uno strato «${layer.id}».');
    }
    return _next(agentLayers: [...agentLayers, layer]);
  }

  /// Accende o spegne lo strato [id].
  WorkspaceState toggle(String id, bool enabled) => _next(
    agentLayers: [
      for (final l in agentLayers)
        l.id == id ? l.copyWith(enabled: enabled) : l,
    ],
  );

  /// Toglie lo strato [id].
  WorkspaceState drop(String id) =>
      _next(agentLayers: agentLayers.where((l) => l.id != id));
}

/// La stanza pronta da disegnare.
class ResolvedScene {
  final Map<String, SceneEntity> entities;

  /// Le modifiche saltate: su un oggetto che non c'è, o su un id bloccato.
  final List<String> skipped;

  /// L'impronta del contenuto: uguale se e solo se la stanza è uguale.
  final String hash;

  ResolvedScene._(this.entities, this.skipped, this.hash);
}

/// La stanza: la base, poi gli strati dell'agente accesi in ordine, poi
/// quello della persona.
ResolvedScene resolve(WorkspaceState state) => resolveLayers([
  kBaseRoom,
  ...state.agentLayers.where((l) => l.enabled),
  state.user,
]);

/// [layers] applicati in ordine, dal più debole al più forte. Il primo è
/// la base: solo lì gli id bloccati si possono scrivere.
ResolvedScene resolveLayers(List<SceneLayer> layers) {
  final entities = <String, SceneEntity>{};
  final skipped = <String>[];
  for (final (index, layer) in layers.indexed) {
    // La base è il primo strato, per posizione: mai per quello che un file
    // dice di sé (un `origin: base` scritto a mano non sblocca il Core).
    final isBase = index == 0;
    // Un lotto si applica in fila, come se i suoi figli fossero sciolti.
    for (final op in flatOps(layer.ops)) {
      final id = op.entityId;
      if (!isBase && isLockedId(id)) {
        skipped.add('«$id» è bloccato (strato ${layer.id})');
        continue;
      }
      final current = entities[id];
      switch (op) {
        case AddEntity(:final entity):
          entities[id] = entity;
        case SetComponent(:final component):
          if (current == null) {
            skipped.add('«$id» non c\'è (strato ${layer.id})');
          } else {
            entities[id] = current.withComponent(component);
          }
        case RemoveComponent(:final kind):
          if (current == null) {
            skipped.add('«$id» non c\'è (strato ${layer.id})');
          } else {
            entities[id] = current.withoutComponent(kind);
          }
        case RemoveEntity():
          if (entities.remove(id) == null) {
            skipped.add('«$id» non c\'è (strato ${layer.id})');
          }
        case RenameEntity(:final name):
          // Solo il nome: l'oggetto resta di chi l'ha messo.
          if (current == null) {
            skipped.add('«$id» non c\'è (strato ${layer.id})');
          } else {
            entities[id] = current.renamed(name);
          }
        case GroupOp():
          // [flatOps] non dà mai un lotto; uno dentro un lotto non si
          // legge né si valida.
          skipped.add('un lotto dentro un lotto (strato ${layer.id})');
      }
    }
  }
  final ids = entities.keys.toList()..sort();
  final canonical = _canonical([for (final id in ids) entities[id]!.toJson()]);
  final hash = sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
  return ResolvedScene._(
    Map.unmodifiable(entities),
    List.unmodifiable(skipped),
    hash,
  );
}

/// [v] con le chiavi di ogni mappa in ordine: lo stesso contenuto dà lo
/// stesso testo, qualunque sia l'ordine in cui è stato scritto.
Object? _canonical(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => '$k').toList()..sort();
    return {for (final k in keys) k: _canonical(v[k])};
  }
  if (v is List) return [for (final e in v) _canonical(e)];
  // JSON non ha NaN né infiniti: l'impronta li scrive come testo, così una
  // stanza sbagliata si può ancora risolvere e il validatore la rifiuta.
  if (v is double && !v.isFinite) return '$v';
  return v;
}
