/// I pezzi di cui è fatto un oggetto della stanza, come dati.
///
/// Un oggetto (un'entità) è un nome e un componente per tipo: dove sta
/// ([Placement]), che forma ha ([Shape]), di che colore ([Finish]), e così
/// via. Ogni tipo ha i suoi valori di partenza, che nel JSON non si
/// scrivono: un file piccolo dice solo cosa cambia.
///
/// La classe è `sealed`: un tipo nuovo non compila finché chi disegna non
/// dice cosa farne (vedi `r1Support`). Un tipo che questa versione non
/// conosce (scritto da una versione più nuova) diventa [UnknownComponent]:
/// si conserva intero e non si disegna, così tornare indietro di versione
/// non perde niente.
///
/// Dart puro: niente Flutter, niente `dart:io`.
library;

import '../../ai_assistant/models/agent_ref.dart';
import '../math/vec3.dart';
import '../office/body_spec.dart';

/// Un errore di formato, con un messaggio in italiano che il modello e la
/// persona possono leggere.
FormatException sceneFormat(String message) => FormatException(message);

/// I colori ammessi: i token del tema della plancia, mai un esadecimale.
enum HudToken { accent, indigo, violet, violetSoft, amber, ok, danger, panel }

/// Le forme semplici che il disegno sa fare da sé.
enum ShapeKind { box, cylinder, sphere, torus, plane }

/// Le pareti a cui si appende un pannello.
enum Wall { back, left, right }

/// Da dove un oggetto legge un valore vivo. Elenco chiuso: solo misure che
/// l'app già fa, niente rete, niente scrittura.
enum BindingSource {
  cpu,
  memory,
  disk,
  gpu,
  agentsRunning,
  agentsQueued,
  generating,
}

/// Su cosa dell'oggetto agisce il valore letto.
enum BindingTarget { scaleY, emissive, visible, labelText }

sealed class SceneComponent {
  const SceneComponent();

  /// Il nome del tipo, nel JSON sotto `kind`.
  String get kind;

  /// Solo i campi diversi dal valore di partenza, più `kind`.
  Map<String, Object?> toJson();

  /// Legge un componente; un `kind` sconosciuto dà [UnknownComponent].
  /// Un campo del tipo sbagliato è un [FormatException].
  static SceneComponent fromJson(Map<String, Object?> json) {
    final kind = json['kind'];
    if (kind is! String || kind.isEmpty) {
      throw sceneFormat('Componente senza «kind».');
    }
    return switch (kind) {
      Placement.kindName => Placement._fromJson(json),
      Shape.kindName => Shape._fromJson(json),
      Finish.kindName => Finish._fromJson(json),
      MeshRef.kindName => MeshRef._fromJson(json),
      WallPanel.kindName => WallPanel._fromJson(json),
      Label3d.kindName => Label3d._fromJson(json),
      DataBinding.kindName => DataBinding._fromJson(json),
      Workstation.kindName => Workstation._fromJson(json),
      Furniture.kindName => Furniture._fromJson(json),
      _ => UnknownComponent(kind, Map.unmodifiable(json)),
    };
  }
}

/// Dove sta l'oggetto: il suo centro, in metri; la rotazione attorno
/// all'asse verticale in radianti; la scala.
class Placement extends SceneComponent {
  static const kindName = 'placement';

  final Vec3 pos;
  final double rotY;
  final double scale;

  const Placement({this.pos = Vec3.zero, this.rotY = 0, this.scale = 1});

  @override
  String get kind => kindName;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    if (pos != Vec3.zero) 'pos': vecToJson(pos),
    if (rotY != 0) 'rotY': rotY,
    if (scale != 1) 'scale': scale,
  };

  static Placement _fromJson(Map<String, Object?> j) => Placement(
    pos: vecFromJson(j['pos'], 'pos', Vec3.zero),
    rotY: numFromJson(j['rotY'], 'rotY', 0),
    scale: numFromJson(j['scale'], 'scale', 1),
  );

  @override
  bool operator ==(Object other) =>
      other is Placement &&
      other.pos == pos &&
      other.rotY == rotY &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(pos, rotY, scale);
}

/// La forma, con le sue misure in metri (prima della scala): per un box
/// larghezza, altezza, profondità; per cilindro, sfera e toro la x è il
/// diametro e la y l'altezza; un piano usa x e z.
class Shape extends SceneComponent {
  static const kindName = 'shape';
  static const defaultSize = Vec3(0.5, 0.5, 0.5);

  final ShapeKind shape;
  final Vec3 size;

  const Shape({this.shape = ShapeKind.box, this.size = defaultSize});

  @override
  String get kind => kindName;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    if (shape != ShapeKind.box) 'shape': shape.name,
    if (size != defaultSize) 'size': vecToJson(size),
  };

  static Shape _fromJson(Map<String, Object?> j) => Shape(
    shape: enumFromJson(j['shape'], 'shape', ShapeKind.values, ShapeKind.box),
    size: vecFromJson(j['size'], 'size', defaultSize),
  );

  @override
  bool operator ==(Object other) =>
      other is Shape && other.shape == shape && other.size == size;

  @override
  int get hashCode => Object.hash(shape, size);
}

/// Il colore, come token del tema, e quanto brilla di luce propria (0..1).
class Finish extends SceneComponent {
  static const kindName = 'finish';

  final HudToken token;
  final double emissive;

  const Finish({this.token = HudToken.indigo, this.emissive = 0});

  @override
  String get kind => kindName;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    if (token != HudToken.indigo) 'token': token.name,
    if (emissive != 0) 'emissive': emissive,
  };

  static Finish _fromJson(Map<String, Object?> j) => Finish(
    token: enumFromJson(j['token'], 'token', HudToken.values, HudToken.indigo),
    emissive: numFromJson(j['emissive'], 'emissive', 0),
  );

  @override
  bool operator ==(Object other) =>
      other is Finish && other.token == token && other.emissive == emissive;

  @override
  int get hashCode => Object.hash(token, emissive);
}

/// Un modello 3D della libreria degli asset, per impronta sha256.
class MeshRef extends SceneComponent {
  static const kindName = 'mesh';

  final String assetId;

  const MeshRef(this.assetId);

  @override
  String get kind => kindName;

  @override
  Map<String, Object?> toJson() => {'kind': kind, 'assetId': assetId};

  static MeshRef _fromJson(Map<String, Object?> j) =>
      MeshRef(stringFromJson(j['assetId'], 'assetId'));

  @override
  bool operator ==(Object other) =>
      other is MeshRef && other.assetId == assetId;

  @override
  int get hashCode => assetId.hashCode;
}

/// Un widget della plancia appeso a una parete, largo [width] metri.
class WallPanel extends SceneComponent {
  static const kindName = 'panel';

  final String tileType;
  final Wall wall;
  final double width;

  const WallPanel(this.tileType, {this.wall = Wall.back, this.width = 1.6});

  @override
  String get kind => kindName;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    'tileType': tileType,
    if (wall != Wall.back) 'wall': wall.name,
    if (width != 1.6) 'width': width,
  };

  static WallPanel _fromJson(Map<String, Object?> j) => WallPanel(
    stringFromJson(j['tileType'], 'tileType'),
    wall: enumFromJson(j['wall'], 'wall', Wall.values, Wall.back),
    width: numFromJson(j['width'], 'width', 1.6),
  );

  @override
  bool operator ==(Object other) =>
      other is WallPanel &&
      other.tileType == tileType &&
      other.wall == wall &&
      other.width == width;

  @override
  int get hashCode => Object.hash(tileType, wall, width);
}

/// Una scritta sull'oggetto: testo semplice.
class Label3d extends SceneComponent {
  static const kindName = 'label';

  final String text;

  const Label3d(this.text);

  @override
  String get kind => kindName;

  @override
  Map<String, Object?> toJson() => {'kind': kind, 'text': text};

  static Label3d _fromJson(Map<String, Object?> j) =>
      Label3d(stringFromJson(j['text'], 'text'));

  @override
  bool operator ==(Object other) => other is Label3d && other.text == text;

  @override
  int get hashCode => text.hashCode;
}

/// Un valore vivo dell'app ([source]) che muove l'oggetto ([target]):
/// [min] e [max] sono gli estremi della lettura, riportati su 0..1.
class DataBinding extends SceneComponent {
  static const kindName = 'binding';

  final BindingSource source;
  final BindingTarget target;
  final double min;
  final double max;

  const DataBinding({
    required this.source,
    required this.target,
    this.min = 0,
    this.max = 100,
  });

  @override
  String get kind => kindName;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    'source': source.name,
    'target': target.name,
    if (min != 0) 'min': min,
    if (max != 100) 'max': max,
  };

  static DataBinding _fromJson(Map<String, Object?> j) => DataBinding(
    source: enumFromJson(j['source'], 'source', BindingSource.values, null),
    target: enumFromJson(j['target'], 'target', BindingTarget.values, null),
    min: numFromJson(j['min'], 'min', 0),
    max: numFromJson(j['max'], 'max', 100),
  );

  @override
  bool operator ==(Object other) =>
      other is DataBinding &&
      other.source == source &&
      other.target == target &&
      other.min == min &&
      other.max == max;

  @override
  int get hashCode => Object.hash(source, target, min, max);
}

/// Una postazione dell'ufficio: la scrivania, la sedia e il corpo di un
/// agente ([agent]), disegnati dentro un ingombro fisso
/// (`kWorkstationSize` per `Placement.scale`) che è tutto quello che il
/// validatore vede. La scrive solo la persona: una proposta dell'agente che
/// la tocca si rifiuta (`validateOps`). Il legame con l'agente sta qui,
/// non nell'id dell'oggetto.
class Workstation extends SceneComponent {
  static const kindName = 'workstation';

  final AgentRef agent;
  final BodySpec body;
  final DeskStyle desk;

  const Workstation({
    required this.agent,
    required this.body,
    this.desk = DeskStyle.classic,
  });

  @override
  String get kind => kindName;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    'agent': agent.toJson(),
    'body': body.toJson(),
    if (desk != DeskStyle.classic) 'desk': desk.name,
  };

  /// Qui solo i tipi: i valori (percorso, id, accessori, statura) li
  /// controlla il validatore, come per le altre forme.
  static Workstation _fromJson(Map<String, Object?> j) => Workstation(
    agent: AgentRef.fromJson(j['agent']),
    body: BodySpec.fromJson(j['body']),
    desk: enumFromJson(j['desk'], 'desk', DeskStyle.values, DeskStyle.classic),
  );

  @override
  bool operator ==(Object other) =>
      other is Workstation &&
      other.agent == agent &&
      other.body == body &&
      other.desk == desk;

  @override
  int get hashCode => Object.hash(agent, body, desk);
}

/// Quante forme al più fanno un arredo.
const kFurnitureMaxParts = 8;

/// Una forma di un arredo: tipo e misure (come [Shape]), il centro
/// nell'ingombro dell'arredo ([offset], prima della scala e della
/// rotazione), il colore e la luce propria (come [Finish]).
class FurniturePart {
  final ShapeKind shape;
  final Vec3 size;
  final Vec3 offset;
  final HudToken token;
  final double emissive;

  const FurniturePart({
    this.shape = ShapeKind.box,
    this.size = Shape.defaultSize,
    this.offset = Vec3.zero,
    this.token = HudToken.indigo,
    this.emissive = 0,
  });

  /// Solo i campi diversi dal valore di partenza.
  Map<String, Object?> toJson() => {
    if (shape != ShapeKind.box) 'shape': shape.name,
    if (size != Shape.defaultSize) 'size': vecToJson(size),
    if (offset != Vec3.zero) 'offset': vecToJson(offset),
    if (token != HudToken.indigo) 'token': token.name,
    if (emissive != 0) 'emissive': emissive,
  };

  static FurniturePart fromJson(Object? raw) {
    if (raw is! Map) {
      throw sceneFormat('Ogni parte di un arredo dev\'essere un oggetto.');
    }
    final j = raw.cast<String, Object?>();
    return FurniturePart(
      shape: enumFromJson(j['shape'], 'shape', ShapeKind.values, ShapeKind.box),
      size: vecFromJson(j['size'], 'size', Shape.defaultSize),
      offset: vecFromJson(j['offset'], 'offset', Vec3.zero),
      token: enumFromJson(
        j['token'],
        'token',
        HudToken.values,
        HudToken.indigo,
      ),
      emissive: numFromJson(j['emissive'], 'emissive', 0),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FurniturePart &&
      other.shape == shape &&
      other.size == size &&
      other.offset == offset &&
      other.token == token &&
      other.emissive == emissive;

  @override
  int get hashCode => Object.hash(shape, size, offset, token, emissive);

  @override
  String toString() => 'FurniturePart($shape, $size @ $offset, $token)';
}

/// Un arredo: fino a [kFurnitureMaxParts] forme ([parts]) dentro un
/// ingombro solo ([size], prima di `Placement.scale`), che è tutto quello
/// che il validatore vede, come per una postazione. Le parti stanno dentro
/// l'ingombro e si toccano soltanto. Con una postazione sulla stessa
/// entità vince la postazione; con una forma, vince l'arredo.
///
/// Un tipo nuovo che non cambia lo schema: una build che non lo conosce
/// lo legge come [UnknownComponent] e lo riscrive intero.
final class Furniture extends SceneComponent {
  static const kindName = 'furniture';

  final Vec3 size;
  final List<FurniturePart> parts;

  const Furniture({this.size = Shape.defaultSize, required this.parts});

  @override
  String get kind => kindName;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    if (size != Shape.defaultSize) 'size': vecToJson(size),
    'parts': [for (final p in parts) p.toJson()],
  };

  /// Qui solo i tipi: quante parti, misure e posti li controlla il
  /// validatore.
  static Furniture _fromJson(Map<String, Object?> j) {
    final raw = j['parts'];
    if (raw is! List) {
      throw sceneFormat('«parts» deve essere una lista.');
    }
    return Furniture(
      size: vecFromJson(j['size'], 'size', Shape.defaultSize),
      parts: List.unmodifiable(raw.map(FurniturePart.fromJson)),
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! Furniture ||
        other.size != size ||
        other.parts.length != parts.length) {
      return false;
    }
    for (var i = 0; i < parts.length; i++) {
      if (other.parts[i] != parts[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(size, Object.hashAll(parts));
}

/// Un tipo che questa versione non conosce: tenuto com'era, mai disegnato.
class UnknownComponent extends SceneComponent {
  @override
  final String kind;
  final Map<String, Object?> raw;

  const UnknownComponent(this.kind, this.raw);

  @override
  Map<String, Object?> toJson() => {...raw, 'kind': kind};

  @override
  bool operator ==(Object other) =>
      other is UnknownComponent &&
      other.kind == kind &&
      _jsonEquals(other.raw, raw);

  @override
  int get hashCode => kind.hashCode;
}

// ---------------------------------------------------------------- JSON

List<double> vecToJson(Vec3 v) => [v.x, v.y, v.z];

Vec3 vecFromJson(Object? v, String field, Vec3 fallback) {
  if (v == null) return fallback;
  if (v is List && v.length == 3 && v.every((e) => e is num)) {
    return Vec3(
      (v[0] as num).toDouble(),
      (v[1] as num).toDouble(),
      (v[2] as num).toDouble(),
    );
  }
  throw sceneFormat('«$field» deve essere una lista di tre numeri.');
}

double numFromJson(Object? v, String field, double fallback) {
  if (v == null) return fallback;
  if (v is num) return v.toDouble();
  throw sceneFormat('«$field» deve essere un numero.');
}

String stringFromJson(Object? v, String field) {
  if (v is String) return v;
  throw sceneFormat('«$field» manca o non è un testo.');
}

/// Un valore di [values] per nome; [fallback] null = il campo è obbligatorio.
T enumFromJson<T extends Enum>(
  Object? v,
  String field,
  List<T> values,
  T? fallback,
) {
  if (v == null && fallback != null) return fallback;
  if (v is String) {
    for (final e in values) {
      if (e.name == v) return e;
    }
  }
  throw sceneFormat(
    '«$field» deve essere uno fra: ${values.map((e) => e.name).join(', ')}.',
  );
}

bool _jsonEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_jsonEquals(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_jsonEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
