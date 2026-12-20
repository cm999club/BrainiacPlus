/// File di condivisione locali: una creazione della stanza in un
/// `.brainiac3d.json`, coi suoi modelli `.glb` dentro (in base64), da
/// passare a mano a un'altra macchina. Niente rete.
///
/// Chi legge non si fida del file: ogni impronta si ricalcola dai byte,
/// ogni modello ripassa da [readGlb], ogni oggetto da
/// [SceneEntity.fromJson] e, alla posa, dal validatore. Un tipo di
/// componente che questa app non conosce resta fuori (non si può
/// controllare, e nello strato della persona diventerebbe suo); nomi e
/// scritte perdono il bidi. Le postazioni non viaggiano: legano gli agenti di
/// questa macchina. Un modello che non passa resta fuori con gli oggetti
/// che lo usano: in `dropped` una riga per oggetto, con la causa («Vaso»
/// resta fuori: il suo modello è rovinato.).
///
/// Dart puro: i file li toccano lo schermo (quello scelto dalla persona) e
/// `WorkspaceStore` (la libreria).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../assets/asset_info.dart';
import '../assets/glb_reader.dart';
import '../scene/components.dart';
import '../scene/editing.dart' show cleanName;
import '../scene/entity.dart';
import '../scene/scene_codec.dart' show NewerSchemaException;

/// Il valore di «format»: un file che dice altro non è una creazione.
const kShareFormat = 'brainiac3d';

/// La versione del file che questa app scrive e la più alta che legge.
const kShareSchemaVersion = 1;

/// Il file più grande che si legge: oltre, non si decodifica nemmeno.
const kShareMaxBytes = 48 * 1024 * 1024;

/// Quanti oggetti al massimo in una creazione (e quanti modelli).
const kShareMaxEntities = 16;

/// La fine del nome dei file di condivisione.
const kShareExtension = '.brainiac3d.json';

/// Un modello dentro un file: il nome per la persona e i byte del `.glb`.
typedef ShareModel = ({String name, Uint8List bytes});

/// Una creazione letta da un file: il nome, gli oggetti che passano, i
/// modelli (per impronta) che quegli oggetti usano, già riletti, e cosa
/// resta fuori, a parole, una riga per cosa.
typedef ShareRead = ({
  String name,
  List<SceneEntity> entities,
  Map<String, ({String name, Uint8List bytes, GlbModel model})> models,
  List<String> dropped,
});

/// La frase per un file che non è una creazione.
const kShareNotOurs = 'Non è una creazione di BrainiacPlus.';

/// La riga per le postazioni del file, una volta sola.
const kStationsStayHome =
    'Le postazioni non viaggiano: legano gli agenti di questa macchina.';

/// Un file di [bytes] byte, troppo grande da leggere.
String shareTooBigWords(int bytes) =>
    'Il file è troppo grande (${(bytes / 1048576).toStringAsFixed(1).replaceAll('.', ',')} '
    'MB, al massimo ${kShareMaxBytes ~/ 1048576}).';

/// Una creazione di uno schema più nuovo di quello che questa app legge.
String shareNewerWords(int version) =>
    'Questa creazione è stata salvata da una versione più nuova di '
    'BrainiacPlus (schema $version): aggiorna l\'app per aprirla.';

/// La domanda della barra dell'anteprima: all'infinito, come le conferme
/// dei dialoghi.
String shareQuestion(String name, int n) =>
    'Mettere «$name» nella stanza? (${n == 1 ? '1 oggetto' : '$n oggetti'})';

/// Il nome proposto per il file di [name]: minuscole senza accenti, cifre e
/// trattini, poi [kShareExtension].
String shareFileName(String name) {
  const accents = {
    'à': 'a', 'á': 'a', 'è': 'e', 'é': 'e', 'ì': 'i', 'í': 'i', //
    'ò': 'o', 'ó': 'o', 'ù': 'u', 'ú': 'u',
  };
  final lower = name.toLowerCase().split('').map((c) => accents[c] ?? c).join();
  var slug = lower
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > 40) {
    slug = slug.substring(0, 40).replaceAll(RegExp(r'-+$'), '');
  }
  return '${slug.isEmpty ? 'creazione' : slug}$kShareExtension';
}

/// [entities] e i loro [models] (per impronta) in un file. Una postazione
/// non si esporta: è un [ArgumentError], come più di [kShareMaxEntities]
/// oggetti.
Uint8List encodeShare({
  required String name,
  required List<SceneEntity> entities,
  required Map<String, ShareModel> models,
}) {
  if (entities.length > kShareMaxEntities) {
    throw ArgumentError.value(
      entities.length,
      'entities',
      'al massimo $kShareMaxEntities',
    );
  }
  for (final e in entities) {
    if (e.get<Workstation>() != null) {
      throw ArgumentError.value(e.id, 'entities', 'una postazione');
    }
  }
  final json = {
    'format': kShareFormat,
    'schemaVersion': kShareSchemaVersion,
    'name': name,
    'entities': [for (final e in entities) e.toJson()],
    'models': [
      for (final m in models.entries)
        {
          'sha256': m.key,
          'name': m.value.name,
          'glb': base64Encode(m.value.bytes),
        },
    ],
  };
  return Uint8List.fromList(
    utf8.encode(const JsonEncoder.withIndent('  ').convert(json)),
  );
}

/// Il bidi di un file scritto a mano non arriva fino allo schermo.
final _bidi = RegExp('[\u200E\u200F\u202A-\u202E\u2066-\u2069]');

/// [raw] come nome sullo schermo e per Orca: senza bidi né caratteri di
/// controllo, corto; null se non resta niente.
String? _clean(Object? raw) =>
    raw is String ? cleanName(raw.replaceAll(_bidi, '')) : null;

/// Legge una creazione. Uno schema più nuovo è un [NewerSchemaException];
/// un file che non è una creazione, troppo grande o con troppi oggetti è
/// un [FormatException] col perché. Un modello o un oggetto che non va
/// resta fuori, in `dropped`.
ShareRead decodeShare(Uint8List bytes) {
  if (bytes.length > kShareMaxBytes) {
    throw FormatException(shareTooBigWords(bytes.length));
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const FormatException(kShareNotOurs);
  }
  if (decoded is! Map || decoded['format'] != kShareFormat) {
    throw const FormatException(kShareNotOurs);
  }
  final json = decoded.cast<String, Object?>();
  final v = json['schemaVersion'];
  if (v is! int || v < 1) {
    throw const FormatException(
      'La creazione non dice la sua versione: non la apro.',
    );
  }
  if (v > kShareSchemaVersion) {
    throw NewerSchemaException(v, readsUpTo: kShareSchemaVersion);
  }
  final rawEntities = json['entities'];
  if (rawEntities is! List) {
    throw const FormatException('La creazione non ha oggetti.');
  }
  if (rawEntities.length > kShareMaxEntities) {
    throw FormatException(
      'La creazione ha ${rawEntities.length} oggetti: al massimo '
      '$kShareMaxEntities.',
    );
  }
  final rawModels = json['models'] ?? const [];
  if (rawModels is! List) {
    throw const FormatException('L\'elenco dei modelli è rovinato.');
  }
  if (rawModels.length > kShareMaxEntities) {
    throw FormatException(
      'La creazione ha ${rawModels.length} modelli: al massimo '
      '$kShareMaxEntities.',
    );
  }

  final dropped = <String>[];
  final models = <String, ({String name, Uint8List bytes, GlbModel model})>{};
  // Perché un modello resta fuori, per impronta: lo dice la riga di ogni
  // oggetto che lo usa («Vaso» resta fuori: il suo modello è rovinato.),
  // una riga per oggetto e mai una per il modello.
  final failed = <String, String>{};
  for (final (i, raw) in rawModels.indexed) {
    final m = raw is Map
        ? raw.cast<String, Object?>()
        : const <String, Object?>{};
    final id = m['sha256'];
    final name =
        _clean(m['name']) ??
        (id is String && isAssetId(id)
            ? 'Modello ${id.substring(0, 8)}'
            : 'Modello n° ${i + 1}');
    String? why;
    Uint8List? glb;
    GlbModel? model;
    final text = m['glb'];
    if (id is! String || !isAssetId(id)) {
      // Nessun oggetto lo può nominare: chi lo cercava «non è nel file».
      continue;
    } else if (text is! String) {
      why = 'è vuoto nel file';
    } else if (text.length > (kMaxGlbBytes + 2) ~/ 3 * 4) {
      why = 'pesa più di ${kMaxGlbBytes ~/ 1048576} MB';
    } else {
      try {
        glb = base64Decode(text);
      } on FormatException {
        why = 'è rovinato';
      }
      if (glb != null) {
        if (glb.length > kMaxGlbBytes) {
          why = 'pesa più di ${kMaxGlbBytes ~/ 1048576} MB';
        } else if (sha256.convert(glb).toString() != id) {
          why = 'è cambiato dopo l\'esportazione';
        } else if (models.containsKey(id)) {
          continue;
        } else {
          try {
            model = readGlb(glb);
          } on AssetFormatException catch (e) {
            why = 'non si legge (${_withoutStop(e.message)})';
          }
        }
      }
    }
    if (why != null || glb == null || model == null) {
      failed[id] = why ?? 'non si legge';
      continue;
    }
    models[id] = (name: name, bytes: glb, model: model);
  }

  final entities = <SceneEntity>[];
  final used = <String>{};
  var stations = false;
  for (final (i, raw) in rawEntities.indexed) {
    final where = raw is Map
        ? (_clean(raw['name']) ?? 'n° ${i + 1}')
        : 'n° ${i + 1}';
    final SceneEntity parsed;
    try {
      if (raw is! Map) throw const FormatException('non è un oggetto JSON');
      parsed = SceneEntity.fromJson(raw.cast<String, Object?>());
    } on FormatException catch (e) {
      dropped.add(
        'L\'oggetto «$where» è rovinato (${e.message}): resta fuori.',
      );
      continue;
    }
    if (parsed.get<Workstation>() != null) {
      stations = true;
      continue;
    }
    final name = _clean(parsed.name) ?? '';
    final shown = name.isEmpty ? where : name;
    final mesh = parsed.get<MeshRef>();
    if (mesh != null && !models.containsKey(mesh.assetId)) {
      final why = failed[mesh.assetId] ?? 'non è nel file';
      dropped.add('«$shown» resta fuori: il suo modello $why.');
      continue;
    }
    if (mesh != null) used.add(mesh.assetId);
    // Un tipo che questa app non conosce non si controlla: da un file di
    // fuori non entra nello strato della persona, dove una build futura lo
    // leggerebbe come suo. La scritta perde il bidi, come i nomi.
    final unknown = parsed.components.values.whereType<UnknownComponent>();
    final known = [
      for (final c in parsed.components.values)
        if (c is Label3d)
          Label3d(c.text.replaceAll(_bidi, ''))
        else if (c is! UnknownComponent)
          c,
    ];
    if (unknown.isNotEmpty) {
      final kinds = unknown.map((c) => _clean(c.kind) ?? '?').join(', ');
      dropped.add(
        known.isEmpty
            ? '«$shown» è fatto solo di cose che questa versione non conosce '
                  '($kinds): resta fuori.'
            : 'Di «$shown» resta fuori quello che questa versione non '
                  'conosce ($kinds).',
      );
      if (known.isEmpty) continue;
    }
    entities.add(
      SceneEntity(
        // Un id che non va diventa uno buono: la posa lo numera comunque.
        id: isValidEntityId(parsed.id) ? parsed.id : 'creazione',
        name: name,
        components: known,
      ),
    );
  }
  if (stations) dropped.add(kStationsStayHome);

  return (
    name: _clean(json['name']) ?? 'Creazione',
    entities: List.unmodifiable(entities),
    models: Map.unmodifiable({
      for (final e in models.entries)
        if (used.contains(e.key)) e.key: e.value,
    }),
    dropped: List.unmodifiable(dropped),
  );
}

/// [text] senza il punto in fondo: una frase che entra fra parentesi.
String _withoutStop(String text) {
  final t = text.trim();
  return t.endsWith('.') ? t.substring(0, t.length - 1) : t;
}
