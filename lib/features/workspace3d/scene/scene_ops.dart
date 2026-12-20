/// Le modifiche alla stanza, una per volta: aggiungi, cambia un pezzo,
/// togli un pezzo, togli l'oggetto, cambia il nome; e il lotto
/// ([GroupOp]), più modifiche che si annullano in un passo.
///
/// Una proposta dell'agente è una lista di queste, e così le modifiche
/// della persona: la stanza non si riscrive mai intera.
library;

import 'components.dart';
import 'entity.dart';

/// Come si scrive il nome di un'op, anche di una che questa versione non
/// conosce ancora.
final _opName = RegExp(r'^[a-z][a-z0-9_]{0,31}$');

/// Una modifica con un nome ben fatto che questa versione non conosce:
/// l'ha scritta una versione più nuova dell'app. Non è un file rovinato:
/// chi legge mette la stanza in sola lettura e lascia il file dov'è.
class UnknownOpException implements Exception {
  final String op;

  const UnknownOpException(this.op);

  @override
  String toString() =>
      'Modifica sconosciuta «$op»: scritta da una versione '
      'più nuova dell\'app.';
}

sealed class SceneOp {
  const SceneOp();

  /// L'oggetto toccato.
  String get entityId;

  Map<String, Object?> toJson();

  /// Legge una modifica. Un `op` che è un nome ben fatto ma che questa
  /// versione non conosce è un [UnknownOpException] (l'ha scritto una
  /// versione più nuova: il file non è rovinato); un `op` mancante, non
  /// testo o malformato, o un campo sbagliato, è un [FormatException].
  static SceneOp fromJson(Map<String, Object?> json) {
    final op = json['op'];
    final id = json['id'];
    return switch (op) {
      'add' => AddEntity(SceneEntity.fromJson(_map(json['entity'], 'entity'))),
      'set' => SetComponent(
        _id(id),
        SceneComponent.fromJson(_map(json['component'], 'component')),
      ),
      'unset' => RemoveComponent(_id(id), stringFromJson(json['kind'], 'kind')),
      'remove' => RemoveEntity(_id(id)),
      'rename' => RenameEntity(_id(id), stringFromJson(json['name'], 'name')),
      'group' => GroupOp._fromJson(json),
      String() when _opName.hasMatch(op) => throw UnknownOpException(op),
      _ => throw sceneFormat(
        '«op» deve essere uno fra: add, set, unset, remove, rename, group.',
      ),
    };
  }

  static String _id(Object? v) => stringFromJson(v, 'id');

  static Map<String, Object?> _map(Object? v, String field) {
    if (v is Map) return v.cast<String, Object?>();
    throw sceneFormat('«$field» deve essere un oggetto JSON.');
  }
}

/// Un oggetto nuovo (o, se l'id c'è già, al posto di quello).
class AddEntity extends SceneOp {
  final SceneEntity entity;

  const AddEntity(this.entity);

  @override
  String get entityId => entity.id;

  @override
  Map<String, Object?> toJson() => {'op': 'add', 'entity': entity.toJson()};
}

/// Mette [component] sull'oggetto [entityId], al posto di quello dello
/// stesso tipo.
class SetComponent extends SceneOp {
  @override
  final String entityId;
  final SceneComponent component;

  const SetComponent(this.entityId, this.component);

  @override
  Map<String, Object?> toJson() => {
    'op': 'set',
    'id': entityId,
    'component': component.toJson(),
  };
}

/// Toglie il componente di tipo [kind] dall'oggetto [entityId].
class RemoveComponent extends SceneOp {
  @override
  final String entityId;
  final String kind;

  const RemoveComponent(this.entityId, this.kind);

  @override
  Map<String, Object?> toJson() => {
    'op': 'unset',
    'id': entityId,
    'kind': kind,
  };
}

/// Toglie l'oggetto [entityId].
class RemoveEntity extends SceneOp {
  @override
  final String entityId;

  const RemoveEntity(this.entityId);

  @override
  Map<String, Object?> toJson() => {'op': 'remove', 'id': entityId};
}

/// Dà all'oggetto [entityId] il nome [name], e nient'altro: i componenti
/// restano quelli dello strato che l'ha messo. Così rinominare un oggetto
/// di uno strato dell'agente non lo adotta, e spegnere lo strato lo toglie.
final class RenameEntity extends SceneOp {
  @override
  final String entityId;
  final String name;

  const RenameEntity(this.entityId, this.name);

  @override
  Map<String, Object?> toJson() => {
    'op': 'rename',
    'id': entityId,
    'name': name,
  };
}

/// Quante modifiche può avere un lotto: ben oltre la stanza intera (64
/// oggetti), abbastanza poche perché un file ostile non pesi.
const kMaxGroupOps = 128;

/// Quanto può essere lunga l'etichetta di un lotto.
const kGroupLabelMax = 120;

final _labelControls = RegExp(r'[\u0000-\u001F\u007F]');

/// Perché [label] non va come etichetta di un lotto; null se va.
String? groupLabelProblem(String label) {
  if (label.trim().isEmpty) return 'l\'etichetta di un lotto è vuota';
  if (label.length > kGroupLabelMax) {
    return 'l\'etichetta di un lotto supera $kGroupLabelMax caratteri';
  }
  if (_labelControls.hasMatch(label)) {
    return 'l\'etichetta di un lotto ha caratteri di controllo';
  }
  return null;
}

/// Un lotto: [ops] applicate in fila come se fossero sciolte, scritte e
/// annullate come una modifica sola. Non tocca un oggetto suo
/// ([entityId] è vuoto): chi legge gli oggetti toccati passa da
/// [flatOps]. Mai un lotto dentro un lotto, mai vuoto, al massimo
/// [kMaxGroupOps] modifiche.
final class GroupOp extends SceneOp {
  /// Che cosa fa il lotto, come lo dice Annulla: «Duplica 2 oggetti».
  final String label;
  final List<SceneOp> ops;

  GroupOp(this.label, Iterable<SceneOp> ops) : ops = List.unmodifiable(ops);

  @override
  String get entityId => '';

  @override
  Map<String, Object?> toJson() => {
    'op': 'group',
    'label': label,
    'ops': [for (final o in ops) o.toJson()],
  };

  /// Un lotto letto da un file. Un figlio che è a sua volta un lotto si
  /// rifiuta prima di leggerlo: un file ostile non annida all'infinito.
  static GroupOp _fromJson(Map<String, Object?> json) {
    final label = stringFromJson(json['label'], 'label');
    if (groupLabelProblem(label) case final why?) throw sceneFormat('$why.');
    final raw = json['ops'];
    if (raw is! List) {
      throw sceneFormat('«ops» di un lotto dev\'essere una lista.');
    }
    if (raw.isEmpty) throw sceneFormat('Un lotto vuoto non è una modifica.');
    if (raw.length > kMaxGroupOps) {
      throw sceneFormat(
        'Troppe modifiche in un lotto: ${raw.length}, al massimo '
        '$kMaxGroupOps.',
      );
    }
    return GroupOp(label, [
      for (final o in raw)
        if (o is! Map)
          throw sceneFormat('Una modifica del lotto non è un oggetto JSON.')
        else if (o['op'] == 'group')
          throw sceneFormat('Un lotto non sta dentro un altro lotto.')
        else
          SceneOp.fromJson(o.cast<String, Object?>()),
    ]);
  }
}

/// [ops] con ogni lotto aperto: i suoi figli in fila al suo posto. Ogni
/// lettore degli oggetti toccati (`entityId`) passa da qui, così un lotto
/// non aggira nessun controllo.
Iterable<SceneOp> flatOps(Iterable<SceneOp> ops) sync* {
  for (final o in ops) {
    if (o is GroupOp) {
      yield* o.ops;
    } else {
      yield o;
    }
  }
}

/// Quante modifiche sono [ops], coi figli dei lotti contati uno per uno.
int flatCount(Iterable<SceneOp> ops) =>
    ops.fold(0, (n, o) => n + (o is GroupOp ? o.ops.length : 1));
