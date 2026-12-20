/// «Il mio catalogo»: le creazioni che la persona salva dalla stanza per
/// rimetterle quando vuole. Un file a parte (`catalog.json`) con la sua
/// versione: la scena non cambia schema.
///
/// Non è un confine di sicurezza: ogni voce che torna nella stanza ripassa
/// da `addEntity` e dal validatore. Qui si tiene fuori solo quello che non
/// deve mai entrare: una postazione (il suo nome è quello dell'agente, due
/// postazioni per lo stesso agente non esistono).
///
/// Dart puro: i file li tocca `WorkspaceStore`.
library;

import '../math/vec3.dart';
import '../scene/components.dart';
import '../scene/editing.dart' show cleanName;
import '../scene/entity.dart';
import '../scene/scene_codec.dart' show NewerSchemaException;

/// La versione del file del catalogo che questa app scrive.
const kCatalogSchemaVersion = 1;

/// Quante creazioni tiene il catalogo.
const kCatalogMax = 64;

/// Una creazione salvata: il suo id nel catalogo, il nome che la persona le
/// ha dato, quando, e l'oggetto com'era (senza il posto nella stanza).
class CatalogItem {
  final String id;
  final String name;
  final DateTime savedAt;
  final SceneEntity entity;

  const CatalogItem({
    required this.id,
    required this.name,
    required this.savedAt,
    required this.entity,
  });

  CatalogItem copyWith({String? name}) => CatalogItem(
    id: id,
    name: name ?? this.name,
    savedAt: savedAt,
    entity: name == null
        ? entity
        : SceneEntity(
            id: entity.id,
            name: name,
            components: entity.components.values,
          ),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'savedAt': savedAt.toUtc().toIso8601String(),
    'entity': entity.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is CatalogItem &&
      other.id == id &&
      other.name == name &&
      other.savedAt.isAtSameMomentAs(savedAt) &&
      other.entity == entity;

  @override
  int get hashCode =>
      Object.hash(id, name, savedAt.microsecondsSinceEpoch, entity);

  @override
  String toString() => 'CatalogItem($id, «$name»)';
}

/// [e] pronto per il catalogo, col nome [name] e l'id [id]; null per una
/// postazione. Il posto nella stanza non conta: torna davanti al Core
/// (`(0, y, 2,5)`), con la sua altezza, la sua rotazione e la sua scala.
CatalogItem? templateOf(
  SceneEntity e, {
  required String id,
  required String name,
  required DateTime now,
}) {
  if (e.get<Workstation>() != null) return null;
  final place = e.get<Placement>();
  final components = [
    for (final c in e.components.values)
      if (c is! Placement) c,
    if (place != null)
      Placement(
        pos: Vec3(0, place.pos.y, 2.5),
        rotY: place.rotY,
        scale: place.scale,
      ),
  ];
  return CatalogItem(
    id: id,
    name: name,
    savedAt: now,
    entity: SceneEntity(id: id, name: name, components: components),
  );
}

Map<String, Object?> encodeCatalog(List<CatalogItem> items) => {
  'schemaVersion': kCatalogSchemaVersion,
  'items': [for (final i in items) i.toJson()],
};

/// Legge il catalogo. Uno schema più nuovo è un [NewerSchemaException] (il
/// file non si tocca); un file senza versione o senza «items» è un
/// [FormatException] (rovinato). Una voce che non va (rotta, doppia, una
/// postazione, oltre [kCatalogMax]) si salta, con un avviso: le altre
/// restano. [skipped] dice quante: il file ne ha di più di [items], e
/// riscriverlo le perderebbe (chi salva deve prima metterlo da parte).
({List<CatalogItem> items, List<String> notices, int skipped}) decodeCatalog(
  Map<String, Object?> json,
) {
  final v = json['schemaVersion'];
  if (v is! int) {
    throw const FormatException('«schemaVersion» manca o non è un intero');
  }
  if (v > kCatalogSchemaVersion) throw NewerSchemaException(v);
  if (v < 1) throw FormatException('«schemaVersion» $v non esiste');
  final raw = json['items'];
  if (raw is! List) throw const FormatException('manca «items»');

  final items = <CatalogItem>[];
  final notices = <String>[];
  final ids = <String>{};
  var over = 0;
  var skipped = 0;
  for (final (i, e) in raw.indexed) {
    final where = _whereOf(e, i);
    try {
      final item = _decodeItem(e);
      if (item.entity.get<Workstation>() != null) {
        skipped++;
        notices.add(
          'La voce $where di «Il mio catalogo» è una postazione: le postazioni '
          'non si salvano nel catalogo, saltata.',
        );
        continue;
      }
      if (!ids.add(item.id)) {
        skipped++;
        notices.add(
          'La voce $where è in «Il mio catalogo» due volte: saltata.',
        );
        continue;
      }
      if (items.length >= kCatalogMax) {
        skipped++;
        over++;
        continue;
      }
      items.add(item);
    } on FormatException catch (err) {
      skipped++;
      notices.add(
        'La voce $where di «Il mio catalogo» è rovinata (${err.message}): '
        'saltata.',
      );
    }
  }
  if (over > 0) {
    notices.add(
      '«Il mio catalogo» tiene al massimo $kCatalogMax creazioni: '
      '${over == 1 ? 'una è rimasta fuori' : '$over sono rimaste fuori'}.',
    );
  }
  return (items: items, notices: notices, skipped: skipped);
}

/// Il bidi di un file scritto a mano non arriva fino allo schermo.
final _bidi = RegExp('[\u200E\u200F\u202A-\u202E\u2066-\u2069]');

/// Come l'avviso chiama la voce [i]: il suo nome, pulito e corto come ogni
/// nome della stanza (finisce nello schermo e in Orca), o il suo numero.
String _whereOf(Object? e, int i) {
  final raw = e is Map ? e['name'] : null;
  final name = raw is String ? cleanName(raw.replaceAll(_bidi, '')) : null;
  return name == null ? 'n° ${i + 1}' : '«$name»';
}

CatalogItem _decodeItem(Object? e) {
  if (e is! Map) throw const FormatException('non è un oggetto JSON');
  final j = e.cast<String, Object?>();
  final id = j['id'];
  if (id is! String || !isValidEntityId(id)) {
    throw const FormatException('«id» non è un id valido');
  }
  final rawName = j['name'];
  final name = rawName is String ? cleanName(rawName) : null;
  if (name == null) throw const FormatException('manca il nome');
  final at = j['savedAt'];
  final savedAt = at is String ? DateTime.tryParse(at) : null;
  if (savedAt == null) throw const FormatException('manca la data');
  final entity = j['entity'];
  if (entity is! Map) throw const FormatException('manca l\'oggetto');
  final parsed = SceneEntity.fromJson(entity.cast<String, Object?>());
  return CatalogItem(
    id: id,
    name: name,
    savedAt: savedAt,
    entity: SceneEntity(
      id: id,
      name: name,
      components: parsed.components.values,
    ),
  );
}
