/// Come la stanza va su disco e torna: versione dello schema, migrazioni,
/// e i tre tipi di file. Dart puro; i file li tocca `WorkspaceStore`.
library;

import 'components.dart';
import 'layers.dart';
import 'scene_ops.dart';

/// La versione più alta dei file che questa app legge.
///
/// - 1: le op `add`, `set`, `unset`, `remove`.
/// - 2: in più `rename` e `group` (il lotto). Lo stesso formato: la 1 si
///   legge com'è, niente da convertire. Un file si scrive con la 2 solo se
///   contiene un'op della 2 ([layerSchemaVersion]): così una build di
///   prima, che legge fino alla 1, lo vede «più nuovo» (sola lettura) e
///   non «rovinato» (`.bad`).
const kSceneSchemaVersion = 2;

/// Un file scritto da una versione più nuova dell'app: non si legge e non
/// si sovrascrive, per non perdere quello che questa versione non capisce.
class NewerSchemaException implements Exception {
  final int version;

  /// La versione più alta che chi legge conosce.
  final int readsUpTo;

  const NewerSchemaException(
    this.version, {
    this.readsUpTo = kSceneSchemaVersion,
  });

  @override
  String toString() =>
      'File della stanza scritto da una versione più nuova (schema $version, '
      'questa app legge fino al $readsUpTo).';
}

/// [json] portato alla versione [kSceneSchemaVersion]. La 2 aggiunge solo
/// un'op, così la 1 passa com'è. [readsUpTo] serve ai test per fingere una
/// build vecchia.
Map<String, Object?> migrate(
  Map<String, Object?> json, {
  int readsUpTo = kSceneSchemaVersion,
}) {
  final v = json['schemaVersion'];
  if (v is! int) throw sceneFormat('«schemaVersion» manca o non è un intero.');
  if (v > readsUpTo) throw NewerSchemaException(v, readsUpTo: readsUpTo);
  if (v < 1) throw sceneFormat('«schemaVersion» $v non esiste.');
  return json;
}

/// La versione con cui si scrive [l]: 2 se ha un'op che la 1 non conosce
/// (`rename`, anche dentro un lotto, o un lotto), altrimenti 1.
int layerSchemaVersion(SceneLayer l) =>
    l.ops.any((o) => o is GroupOp) ||
        flatOps(l.ops).any((o) => o is RenameEntity)
    ? 2
    : 1;

final _layerId = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');

/// Un id di strato che può diventare un nome di file: niente `/`, `..`,
/// maiuscole o spazi.
bool isSafeLayerId(String id) => _layerId.hasMatch(id) && id != 'user';

/// L'indice: quali strati dell'agente, in che ordine, accesi o no.
typedef StateIndex = ({int seq, List<({String id, bool enabled})> layers});

/// L'indice non ha op: resta alla 1.
Map<String, Object?> encodeIndex(WorkspaceState s) => {
  'schemaVersion': 1,
  'seq': s.seq,
  'layers': [
    for (final l in s.agentLayers)
      {'id': l.id, if (!l.enabled) 'enabled': false},
  ],
};

StateIndex decodeIndex(Map<String, Object?> json) {
  final j = migrate(json);
  final seq = j['seq'] ?? 0;
  if (seq is! int || seq < 0) throw sceneFormat('«seq» dev\'essere un intero.');
  final raw = j['layers'] ?? const [];
  if (raw is! List) throw sceneFormat('«layers» deve essere una lista.');
  final layers = <({String id, bool enabled})>[];
  for (final e in raw) {
    if (e is! Map) {
      throw sceneFormat('Uno strato dell\'indice non è un oggetto.');
    }
    final id = stringFromJson(e['id'], 'id');
    final enabled = e['enabled'] ?? true;
    if (enabled is! bool) {
      throw sceneFormat('«enabled» deve essere vero o falso.');
    }
    layers.add((id: id, enabled: enabled));
  }
  return (seq: seq, layers: layers);
}

/// Un file di strato (dell'agente o della persona).
Map<String, Object?> encodeLayer(SceneLayer l) => {
  'schemaVersion': layerSchemaVersion(l),
  'layer': l.toJson(),
};

SceneLayer decodeLayer(Map<String, Object?> json) {
  final j = migrate(json);
  final layer = j['layer'];
  if (layer is! Map) throw sceneFormat('«layer» manca o non è un oggetto.');
  return SceneLayer.fromJson(layer.cast<String, Object?>());
}
