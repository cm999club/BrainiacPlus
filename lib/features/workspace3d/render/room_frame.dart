/// Il fotogramma della stanza 3D in una passata, in Dart puro (niente
/// `dart:ui`: lo compila `dart compile exe` per il banco).
///
/// Prima i due pittori (lontano e vicino del Core) percorrevano ognuno
/// tutti i triangoli, ricalcolando per ognuno quattro volte la base della
/// camera, centroide, normale della faccia e luce, con un record, un
/// `Offset` e un `Color` per vertice. Qui:
///
/// - la base della camera si calcola **una volta** per fotogramma;
/// - i triangoli di ogni oggetto stanno in buffer tipizzati in cache
///   (vertici, centroidi, normali della faccia, luce), accanto alle cache
///   delle forme; i colori illuminati davanti e dietro si fanno una volta
///   per colore (la luce è fissa nel mondo);
/// - un oggetto tutto dietro il piano vicino o tutto fuori da un lato
///   dell'inquadratura non costa niente per triangolo (cull per entità);
/// - retro, profondità, proiezione e ordine (dal più lontano, stabile) si
///   fanno una volta per i due lati; la divisione alla profondità del Core
///   è un indice nell'ordine;
/// - il taglio al piano vicino solo per i triangoli che lo attraversano.
///
/// Il risultato sono due viste ([RoomFrame.positionsOf],
/// [RoomFrame.colorsOf]) pronte per `ui.Vertices.raw`. Le regole di prima
/// restano: ordine per triangolo (un tappeto largo non copre la scatola
/// sopra), divisione per triangolo, un triangolo tagliato si taglia e non
/// si butta; i numeri sono gli stessi del pittore di prima
/// (`room_frame_test.dart`, parità con `tool/workspace3d_legacy_frame.dart`).
library;

import 'dart:developer' show Timeline;
import 'dart:math' as math;
import 'dart:typed_data';

import '../assets/glb_reader.dart';
import '../live/live_readings.dart';
import '../office/status_tint.dart';
import '../office/workstation_parts.dart';
import '../scene/components.dart';
import '../scene/entity.dart';
import 'room_camera.dart';
import 'room_counters.dart';
import 'room_look.dart';
import 'room_quality.dart';
import 'shape_mesh.dart';

/// Da che parte del Core disegna un pittore.
enum CoreSide {
  /// Più lontano del Core: sotto il suo widget.
  far,

  /// Più vicino: sopra il suo widget.
  near,
}

/// La profondità del Core vista da [camera]: il confine fra i due lati.
double coreDepthOf(OrbitCamera camera, Vec3 core) => camera.toView(core).depth;

/// Il centro di [e] nella stanza.
Vec3 entityCenter(SceneEntity e) =>
    (e.get<Placement>() ?? const Placement()).pos;

/// La luce di «Plancia»: dall'alto, un po' da destra e da davanti.
const _plainLight = RoomLight();

/// La luce pronta per i conti: la direzione normalizzata e, per canale,
/// quanto pesa la luce di sempre e quanto quella diretta.
final class _Lamp {
  final double x, y, z;
  final double ar, ag, ab;
  final double dr, dg, db;

  _Lamp._(
    this.x,
    this.y,
    this.z,
    this.ar,
    this.ag,
    this.ab,
    this.dr,
    this.dg,
    this.db,
  );

  factory _Lamp.of(RoomLight l) {
    final d = l.dir.normalized();
    final a = _rgba(l.ambientArgb), c = _rgba(l.lightArgb);
    return _Lamp._(
      d.x,
      d.y,
      d.z,
      l.ambient * a.r,
      l.ambient * a.g,
      l.ambient * a.b,
      l.diffuse * c.r,
      l.diffuse * c.g,
      l.diffuse * c.b,
    );
  }
}

final _lamps = Expando<_Lamp>('workspace3d.lamp');

_Lamp _lampOf(RoomLight l) => _lamps[l] ??= _Lamp.of(l);

// --- Le forme di ogni oggetto, fatte una volta sola ---------------------

/// I triangoli di ogni oggetto, fatti una volta sola per livello: gli
/// oggetti sono immutabili, e la camera che gira ridisegna senza rifare le
/// forme. Un posto per livello ([RoomTier]).
final _meshes = Expando<List<List<Tri>?>>('workspace3d.mesh');

List<Tri> _meshOf(SceneEntity e, Shape shape, RoomTier tier) {
  // Un box e un piano non hanno spicchi: la stessa forma a ogni livello.
  final t = shape.shape == ShapeKind.box || shape.shape == ShapeKind.plane
      ? RoomTier.full
      : tier;
  final slots = _meshes[e] ??= List<List<Tri>?>.filled(
    RoomTier.values.length,
    null,
  );
  return slots[t.index] ??= shapeTris(
    shape,
    e.get<Placement>() ?? const Placement(),
    detail: kRoomTiers[t]!,
  );
}

/// Lo stesso per le postazioni: tutte le parti, una volta sola per oggetto,
/// livello e testa (intera o piccola).
final _stations = Expando<List<List<WorkstationPartTris>?>>(
  'workspace3d.station',
);

/// Le parti di [e] coi loro triangoli al livello [tier] (con [smallHead]
/// la testa piccola, senza accessori), se è una postazione; fatte una
/// volta per istanza di [e], livello e testa.
List<WorkstationPartTris>? stationTrisOf(
  SceneEntity e, {
  RoomTier tier = RoomTier.full,
  bool smallHead = false,
}) {
  final station = e.get<Workstation>();
  if (station == null) return null;
  final slots = _stations[e] ??= List<List<WorkstationPartTris>?>.filled(
    2 * RoomTier.values.length,
    null,
  );
  return slots[2 * tier.index + (smallHead ? 1 : 0)] ??= workstationTris(
    station,
    e.get<Placement>() ?? const Placement(),
    detail: kRoomTiers[tier]!,
    smallHead: smallHead,
  );
}

/// Lo stesso per gli arredi: tutte le parti, una volta sola per oggetto e
/// livello.
final _furniture = Expando<List<List<FurniturePartTris>?>>(
  'workspace3d.furniture',
);

/// Le parti di [e] coi loro triangoli al livello [tier], se è un arredo
/// (e non una postazione, che vince); fatte una volta per istanza di [e] e
/// livello.
List<FurniturePartTris>? furnitureTrisOf(
  SceneEntity e, {
  RoomTier tier = RoomTier.full,
}) {
  if (e.get<Workstation>() != null) return null;
  final furniture = e.get<Furniture>();
  if (furniture == null) return null;
  final slots = _furniture[e] ??= List<List<FurniturePartTris>?>.filled(
    RoomTier.values.length,
    null,
  );
  return slots[tier.index] ??= furnitureTris(
    furniture,
    e.get<Placement>() ?? const Placement(),
    detail: kRoomTiers[tier]!,
  );
}

/// Dove sta la testa di una postazione e quanto è alta, in metri della
/// stanza (x, y, z del centro, altezza): per sapere quanti pixel fa.
final _heads = Expando<Float64List>('workspace3d.head');

Float64List? _headOf(SceneEntity e) {
  final cached = _heads[e];
  if (cached != null) return cached;
  final station = e.get<Workstation>();
  if (station == null) return null;
  final place = e.get<Placement>() ?? const Placement();
  for (final part in workstationParts(station.body, station.desk)) {
    if (part.role != 'head') continue;
    final at = place.pos + (part.offset * place.scale).rotateY(place.rotY);
    final head = Float64List(4)
      ..[0] = at.x
      ..[1] = at.y
      ..[2] = at.z
      ..[3] = part.size.y * place.scale;
    _heads[e] = head;
    return head;
  }
  return null;
}

/// Lo stesso per i modelli: col modello accanto, perché lo stesso oggetto
/// può avere prima il segnaposto e poi, letto il file, il modello.
final _modelMeshes = Expando<(GlbModel, List<Tri>)>('workspace3d.model');

List<Tri> _modelMeshOf(SceneEntity e, GlbModel model) {
  final cached = _modelMeshes[e];
  if (cached != null && identical(cached.$1, model)) return cached.$2;
  final tris = meshTris(model, e.get<Placement>() ?? const Placement());
  _modelMeshes[e] = (model, tris);
  return tris;
}

/// L'avatar di una postazione, coi triangoli al loro posto: fatto una
/// volta per oggetto e modello.
final _avatarMeshes = Expando<(GlbModel, List<Tri>)>('workspace3d.avatar');

/// Il modello che fa da corpo alla postazione [e], se la persona ne ha
/// scelto uno ed è letto.
GlbModel? avatarOf(SceneEntity e, Map<String, GlbModel> models) =>
    switch (e.get<Workstation>()?.body.avatar) {
      final id? => models[id],
      null => null,
    };

/// Vero se [model] non porta colori suoi: nessun colore dei vertici, e
/// ogni pezzo bianco o del grigio di chi non ha un materiale.
bool _plainModel(GlbModel model) => _plain[model] ??= model.parts.every(
  (q) => q.colors == null && (q.argb == 0xFFFFFFFF || q.argb == 0xFFD8DCE6),
);

final _plain = Expando<bool>('workspace3d.plain');

List<Tri> _avatarMeshOf(SceneEntity e, GlbModel model) {
  final cached = _avatarMeshes[e];
  if (cached != null && identical(cached.$1, model)) return cached.$2;
  final tris = avatarTris(
    model,
    e.get<Placement>() ?? const Placement(),
    e.get<Workstation>()!.body.stature,
  );
  _avatarMeshes[e] = (model, tris);
  return tris;
}

/// Il modello che [e] disegna, se è letto: un `MeshRef` senza forma,
/// arredo né postazione.
GlbModel? modelOf(SceneEntity e, Map<String, GlbModel> models) {
  if (e.get<Workstation>() != null ||
      e.get<Furniture>() != null ||
      e.get<Shape>() != null) {
    return null;
  }
  final mesh = e.get<MeshRef>();
  return mesh == null ? null : models[mesh.assetId];
}

/// Le versioni più basse di un oggetto collegato all'altezza, per
/// livello del valore: fatte una volta per lista di triangoli (cioè per
/// oggetto, livello di dettaglio e modello) e livello del valore.
final _lowered = Expando<Map<int, List<Tri>>>('workspace3d.lowered');

/// [tris] alti la frazione [f] (0 < f ≤ 1) della loro altezza, attorno
/// alla loro base ([floor] se c'è: la base comune delle parti di un
/// arredo): solo più bassi, mai oltre la misura validata. Le normali
/// seguono la scala (inversa trasposta), così la luce resta giusta.
List<Tri> _lowerTris(List<Tri> tris, double f, {double? floor}) {
  if (tris.isEmpty || f >= 1) return tris;
  var base = floor ?? double.infinity;
  if (floor == null) {
    for (final t in tris) {
      for (final v in [t.a, t.b, t.c]) {
        if (v.y < base) base = v.y;
      }
    }
  }
  Vec3 squash(Vec3 v) => Vec3(v.x, base + (v.y - base) * f, v.z);
  return [
    for (final t in tris)
      Tri(
        squash(t.a),
        squash(t.b),
        squash(t.c),
        Vec3(t.normal.x * f, t.normal.y, t.normal.z * f).normalized(),
        twoSided: t.twoSided,
        argb: t.argb,
      ),
  ];
}

/// [floor] è sempre lo stesso per la stessa lista (le parti di un arredo
/// sono in cache per oggetto): la cache resta per lista e livello.
List<Tri> _loweredOf(List<Tri> tris, int level, {double? floor}) =>
    (_lowered[tris] ??= {})[level] ??= _lowerTris(
      tris,
      math.max(level, 0.5) / 10,
      floor: floor,
    );

/// Cosa si dipinge di un oggetto che non è una postazione: i triangoli, il
/// token del colore (`violetSoft` velato per un segnaposto), la luce
/// propria e se i colori vengono dal file.
typedef EntityLook = ({
  List<Tri> tris,
  HudToken token,
  bool placeholder,
  double emissive,
  bool fileColors,
});

/// Come si disegna [e] con l'aspetto vivo [look] (`DataBinding`): null se
/// non c'è niente da disegnare (una postazione o un arredo li disegnano le
/// loro parti) o se il collegamento la nasconde.
///
/// - `visible`: livello 0 → non si disegna;
/// - `emissive`: la luce propria è livello/10, al posto di `Finish.emissive`;
/// - `scaleY`: alta `max(livello, 0,5)/10` della sua altezza, attorno alla
///   base: solo più bassa, mai oltre la misura che il validatore ha visto;
/// - `labelText`: niente nel disegno (la scritta è un widget sopra).
///
/// Un livello null (la sorgente non si legge) lascia l'aspetto salvato.
/// [tier] dà gli spicchi delle forme (i modelli restano come sono).
EntityLook? entityLookOf(
  SceneEntity e, {
  Map<String, GlbModel> models = const {},
  BindingLook? look,
  RoomTier tier = RoomTier.full,
}) {
  if (e.get<Workstation>() != null || e.get<Furniture>() != null) return null;
  final level = look?.level;
  final target = level == null ? null : look!.target;
  if (target == BindingTarget.visible && level == 0) return null;
  final model = modelOf(e, models);
  final shape = model == null ? drawableShapeOf(e) : null;
  if (model == null && shape == null) return null;
  final placeholder = model == null && e.get<Shape>() == null;
  final finish = e.get<Finish>();
  // Un modello col suo `Finish` prende il token; senza, i colori del file.
  final fileColors = model != null && finish == null;
  final token = placeholder
      ? HudToken.violetSoft
      : (finish ?? const Finish()).token;
  final emissive = target == BindingTarget.emissive
      ? level! / 10
      : (placeholder ? 0.0 : (finish?.emissive ?? 0.0));
  var tris = model != null ? _modelMeshOf(e, model) : _meshOf(e, shape!, tier);
  if (target == BindingTarget.scaleY) tris = _loweredOf(tris, level!);
  return (
    tris: tris,
    token: token,
    placeholder: placeholder,
    emissive: emissive,
    fileColors: fileColors,
  );
}

/// L'opacità di un segnaposto: si vede che non è l'oggetto vero.
const kPlaceholderAlpha = 0.6;

/// L'opacità di un fantasma, sopra quella che l'oggetto avrebbe: un
/// oggetto di un lotto in anteprima, che non c'è ancora.
const kGhostAlpha = 0.45;

/// [argb] con l'opacità per [kGhostAlpha].
int _ghosted(int argb) =>
    ((((argb >> 24) & 0xff) * kGhostAlpha).round() << 24) | (argb & 0xffffff);

// --- I colori, in ARGB ---------------------------------------------------

/// Un colore coi canali in double da 0 a 1, come `Color`: si arrotonda a 8
/// bit solo alla fine, come fa `ui.Vertices`.
typedef _Rgba = ({double a, double r, double g, double b});

_Rgba _rgba(int argb) => (
  a: ((argb >> 24) & 0xff) / 255,
  r: ((argb >> 16) & 0xff) / 255,
  g: ((argb >> 8) & 0xff) / 255,
  b: (argb & 0xff) / 255,
);

int _byte(double x) => (x * 255.0).round().clamp(0, 255);

int _argbOf(double a, double r, double g, double b) =>
    _byte(a) << 24 | _byte(r) << 16 | _byte(g) << 8 | _byte(b);

double _lerp(double a, double b, double t) => a * (1.0 - t) + b * t;

/// Quanto la faccia con normale ([nx], [ny], [nz]) guarda la luce, da 0 a 1.
double _lambert(_Lamp l, double nx, double ny, double nz) =>
    (nx * l.x + ny * l.y + nz * l.z).clamp(0.0, 1.0);

int _lit(_Lamp l, _Rgba c, double lambert, double emissive) {
  final e = emissive * 0.5;
  final kr = (l.ar + l.dr * lambert + e).clamp(0.0, 1.2);
  final kg = (l.ag + l.dg * lambert + e).clamp(0.0, 1.2);
  final kb = (l.ab + l.db * lambert + e).clamp(0.0, 1.2);
  return _argbOf(
    c.a,
    (c.r * kr).clamp(0.0, 1.0),
    (c.g * kg).clamp(0.0, 1.0),
    (c.b * kb).clamp(0.0, 1.0),
  );
}

/// La luce su una faccia: con la luce di «Plancia» 35 % sempre, il resto
/// secondo quanto guarda la luce, più la luce propria ([emissive]) verso
/// il colore pieno. L'opacità resta quella di [base].
int shadeArgb(
  int base,
  Vec3 normal,
  double emissive, {
  RoomLight light = _plainLight,
}) {
  final lamp = _lampOf(light);
  return _lit(
    lamp,
    _rgba(base),
    _lambert(lamp, normal.x, normal.y, normal.z),
    emissive,
  );
}

/// [color] sfumato verso la foschia di [look] alla profondità [depth];
/// l'opacità resta la sua.
int _fogged(int color, double depth, RoomLook look, _Rgba fog) {
  final t = ((depth - look.fogNear) / (look.fogFar - look.fogNear)).clamp(
    0.0,
    1.0,
  );
  if (t <= 0) return color;
  final k = look.fog * t * t * (3 - 2 * t);
  final c = _rgba(color);
  return _argbOf(
    c.a,
    _lerp(c.r, fog.r, k),
    _lerp(c.g, fog.g, k),
    _lerp(c.b, fog.b, k),
  );
}

_Rgba _tinted(int base, StatusTint tint, List<int> tokenArgb) {
  final a = _rgba(base), b = _rgba(tokenArgb[tint.token.index]);
  final t = tint.mix;
  return (
    a: _lerp(a.a, b.a, t).clamp(0.0, 1.0),
    r: _lerp(a.r, b.r, t).clamp(0.0, 1.0),
    g: _lerp(a.g, b.g, t).clamp(0.0, 1.0),
    b: _lerp(a.b, b.b, t).clamp(0.0, 1.0),
  );
}

({_Rgba color, double emissive}) _partLook(
  WorkstationPart part,
  StatusTint? tint,
  List<int> tokenArgb,
) {
  final base = tokenArgb[part.token.index];
  if (tint == null || !kBodyRoles.contains(part.role)) {
    return (color: _rgba(base), emissive: part.emissive);
  }
  return (
    color: _tinted(base, tint, tokenArgb),
    emissive: part.emissive + tint.emissive,
  );
}

/// Il colore e la luce propria di [part] con la tinta di stato [tint]: la
/// tinta va solo sul corpo (`kBodyRoles`), scrivania e sedia restano come
/// sono. [tokenArgb] è il colore di ogni `HudToken`, per indice.
({int argb, double emissive}) partLookArgb(
  WorkstationPart part,
  StatusTint? tint,
  List<int> tokenArgb,
) {
  final look = _partLook(part, tint, tokenArgb);
  final c = look.color;
  return (argb: _argbOf(c.a, c.r, c.g, c.b), emissive: look.emissive);
}

// --- I triangoli in buffer tipizzati ------------------------------------

/// I triangoli di una lista, in buffer: fatti una volta per lista (le liste
/// delle forme sono già in cache per oggetto, livello e modello).
final class _Mesh {
  final int count;

  /// 9 per triangolo: a, b, c.
  final Float64List v;

  /// 3 per triangolo.
  final Float64List c;

  /// La normale della faccia piatta (decide il retro), 3 per triangolo.
  final Float64List fn;

  /// La normale liscia (decide la luce), 3 per triangolo.
  final Float64List sn;

  /// 1 se il triangolo si vede dai due lati.
  final Uint8List twoSided;

  /// Il colore del file, se c'è ([hasArgb]).
  final Int32List argb;
  final Uint8List hasArgb;

  /// La luce propria del triangolo, in più di quella dell'oggetto.
  final Float64List glow;

  /// La scatola dei vertici: min x, y, z, max x, y, z.
  final Float64List box;

  /// Gli ultimi colori illuminati (davanti, dietro) e la loro chiave.
  Object? _litKey;
  Int32List? _front;
  Int32List? _back;

  _Mesh._(int n)
    : count = n,
      v = Float64List(9 * n),
      c = Float64List(3 * n),
      fn = Float64List(3 * n),
      sn = Float64List(3 * n),
      twoSided = Uint8List(n),
      argb = Int32List(n),
      hasArgb = Uint8List(n),
      glow = Float64List(n),
      box = Float64List(6);

  factory _Mesh.of(List<Tri> tris) {
    final m = _Mesh._(tris.length);
    var minX = double.infinity, minY = double.infinity;
    var minZ = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    var maxZ = double.negativeInfinity;
    for (var i = 0; i < tris.length; i++) {
      final t = tris[i];
      final o = 9 * i;
      for (final (k, p) in [t.a, t.b, t.c].indexed) {
        m.v[o + 3 * k] = p.x;
        m.v[o + 3 * k + 1] = p.y;
        m.v[o + 3 * k + 2] = p.z;
        if (p.x < minX) minX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.z < minZ) minZ = p.z;
        if (p.x > maxX) maxX = p.x;
        if (p.y > maxY) maxY = p.y;
        if (p.z > maxZ) maxZ = p.z;
      }
      final centroid = t.centroid, face = t.faceNormal, n = t.normal;
      m.c[3 * i] = centroid.x;
      m.c[3 * i + 1] = centroid.y;
      m.c[3 * i + 2] = centroid.z;
      m.fn[3 * i] = face.x;
      m.fn[3 * i + 1] = face.y;
      m.fn[3 * i + 2] = face.z;
      m.sn[3 * i] = n.x;
      m.sn[3 * i + 1] = n.y;
      m.sn[3 * i + 2] = n.z;
      m.twoSided[i] = t.twoSided ? 1 : 0;
      m.glow[i] = t.glow;
      if (t.argb case final argb?) {
        m.argb[i] = argb;
        m.hasArgb[i] = 1;
      }
    }
    m.box
      ..[0] = minX
      ..[1] = minY
      ..[2] = minZ
      ..[3] = maxX
      ..[4] = maxY
      ..[5] = maxZ;
    return m;
  }

  /// I colori illuminati davanti e dietro col colore [base], la luce
  /// propria [emissive] e, con [fileColors], i colori del file dove ci
  /// sono, sotto la luce [light]: fatti una volta per colore e luce.
  (Int32List, Int32List) lit(
    _Rgba base,
    double emissive,
    bool fileColors,
    RoomLight light,
  ) {
    final key = (base, emissive, fileColors, light);
    if (_litKey == key) return (_front!, _back!);
    final lamp = _lampOf(light);
    final front = Int32List(count), back = Int32List(count);
    for (var i = 0; i < count; i++) {
      final color = fileColors && hasArgb[i] == 1 ? _rgba(argb[i]) : base;
      final nx = sn[3 * i], ny = sn[3 * i + 1], nz = sn[3 * i + 2];
      // La luce propria del file vale coi suoi colori.
      final e = fileColors ? emissive + glow[i] : emissive;
      front[i] = _lit(lamp, color, _lambert(lamp, nx, ny, nz), e);
      // Lo stesso conto di prima sul vettore girato (`n * -1`).
      back[i] = _lit(lamp, color, _lambert(lamp, nx * -1, ny * -1, nz * -1), e);
    }
    _litKey = key;
    _front = front;
    _back = back;
    return (front, back);
  }
}

final _typed = Expando<_Mesh>('workspace3d.typed');

_Mesh _typedOf(List<Tri> tris) => _typed[tris] ??= _Mesh.of(tris);

/// Un pezzo da dipingere: i triangoli e i loro colori davanti e dietro.
typedef _Chunk = ({_Mesh mesh, Int32List front, Int32List back});

// --- Il fotogramma -------------------------------------------------------

/// Tutto quello che decide un fotogramma: camera, misure, Core, oggetti,
/// modelli, tinte, aspetti vivi, il livello di dettaglio ([RoomTier]), la
/// navigazione leggera (la camera si muove: le forme di «Essenziale») e i
/// fantasmi (gli oggetti di un lotto non ancora confermato, a
/// [kGhostAlpha]).
typedef FrameInput = ({
  OrbitCamera camera,
  double width,
  double height,
  Vec3 core,
  List<SceneEntity> entities,
  Map<String, GlbModel> models,
  Map<String, StatusTint> tints,
  Map<String, BindingLook> looks,
  RoomTier tier,
  bool lightNav,
  Set<String> ghosts,
});

/// Quanto lavoro ha fatto un fotogramma: oggetti con qualcosa da
/// dipingere, quanti scartati interi, triangoli entrati (degli oggetti non
/// scartati), girati di spalle, tagliati al piano vicino, emessi; µs.
typedef FrameStats = ({
  int entities,
  int culled,
  int entered,
  int backfaced,
  int clipped,
  int emitted,
  int micros,
});

/// Un fotogramma: i triangoli dal più lontano al più vicino, 6 float
/// (x, y di tre punti, in pixel) e 3 colori ARGB ciascuno, più la
/// profondità del centroide; i primi [farTriangles] stanno più lontano del
/// Core.
class RoomFrame {
  final Float32List positions;
  final Int32List colors;

  /// La profondità del centroide di ogni triangolo.
  final Float64List depths;

  final int triangles;
  final int farTriangles;
  final FrameStats stats;

  /// Le ombre di contatto, 7 numeri l'una: il centro sul pavimento in
  /// pixel, la punta del suo raggio lungo x e lungo z, e quanto è scura.
  final Float32List shadows;

  const RoomFrame({
    required this.positions,
    required this.colors,
    required this.depths,
    required this.triangles,
    required this.farTriangles,
    required this.stats,
    required this.shadows,
  });

  /// I punti dei triangoli dal lato [s] del Core: una vista, non una copia.
  Float32List positionsOf(CoreSide s) => s == CoreSide.far
      ? Float32List.sublistView(positions, 0, 6 * farTriangles)
      : Float32List.sublistView(positions, 6 * farTriangles, 6 * triangles);

  /// I colori dei triangoli dal lato [s] del Core: una vista.
  Int32List colorsOf(CoreSide s) => s == CoreSide.far
      ? Int32List.sublistView(colors, 0, 3 * farTriangles)
      : Int32List.sublistView(colors, 3 * farTriangles, 3 * triangles);
}

/// I buffer di lavoro di [buildRoomFrame], da riusare fra un fotogramma e
/// l'altro: la capacità raddoppia quando serve e non si restringe mai.
class FrameBuffers {
  Float64List _depth = Float64List(0);
  Int32List _color = Int32List(0);
  Int32List _start = Int32List(0);
  Uint8List _tris = Uint8List(0);
  Int32List _order = Int32List(0);
  Int32List _spare = Int32List(0);

  /// 12 float per triangolo d'ingresso: un triangolo tagliato al piano
  /// vicino può diventarne due.
  Float32List _xy = Float32List(0);

  /// Il poligono tagliato: fino a 4 punti di (destra, su, profondità).
  final _clipIn = Float64List(9);
  final _clipOut = Float64List(12);

  /// Quanti triangoli d'ingresso ci stanno.
  int get capacity => _depth.length;

  void _ensure(int triangles) {
    if (triangles <= capacity) return;
    var cap = math.max(capacity * 2, 1024);
    while (cap < triangles) {
      cap *= 2;
    }
    _depth = Float64List(cap);
    _color = Int32List(cap);
    _start = Int32List(cap);
    _tris = Uint8List(cap);
    _order = Int32List(cap);
    _spare = Int32List(cap);
    _xy = Float32List(12 * cap);
  }
}

/// Lo stesso ingresso per il disegno: camera, misure e Core uguali, le
/// stesse entità (per valore), gli stessi modelli (per identità), le
/// stesse tinte, gli aspetti vivi uguali per effetto e livello (le parole
/// non si dipingono).
bool sameFrameInput(FrameInput a, FrameInput b) {
  if (identical(a, b)) return true;
  return a.camera == b.camera &&
      a.width == b.width &&
      a.height == b.height &&
      a.core == b.core &&
      a.tier == b.tier &&
      a.lightNav == b.lightNav &&
      _sameIds(a.ghosts, b.ghosts) &&
      identical(a.models, b.models) &&
      _sameTints(a.tints, b.tints) &&
      _samePainted(a.looks, b.looks) &&
      _sameEntities(a.entities, b.entities);
}

bool _sameEntities(List<SceneEntity> a, List<SceneEntity> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _sameIds(Set<String> a, Set<String> b) =>
    identical(a, b) || (a.length == b.length && a.containsAll(b));

bool _sameTints(Map<String, StatusTint> a, Map<String, StatusTint> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final MapEntry(:key, :value) in a.entries) {
    if (b[key] != value) return false;
  }
  return true;
}

bool _samePainted(Map<String, BindingLook> a, Map<String, BindingLook> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final MapEntry(:key, value: x) in a.entries) {
    final y = b[key];
    if (y == null || y.target != x.target || y.level != x.level) return false;
  }
  return true;
}

/// [input] con le misure [width]×[height]: lo stesso record se sono già
/// quelle.
FrameInput sizedFrameInput(FrameInput input, double width, double height) {
  if (input.width == width && input.height == height) return input;
  return (
    camera: input.camera,
    width: width,
    height: height,
    core: input.core,
    entities: input.entities,
    models: input.models,
    tints: input.tints,
    looks: input.looks,
    tier: input.tier,
    lightNav: input.lightNav,
    ghosts: input.ghosts,
  );
}

/// L'ultimo fotogramma e il suo ingresso: i due pittori (lontano e vicino)
/// chiedono lo stesso, il primo lo costruisce e il secondo lo riusa; finché
/// l'ingresso è lo stesso ([sameFrameInput]) non si rifà.
class RoomFrameCache {
  /// Il colore di ogni `HudToken`, per indice: il tema resta fuori dal Dart
  /// puro.
  final List<int> tokenArgb;

  RoomFrameCache({required this.tokenArgb});

  final _buffers = FrameBuffers();
  FrameInput? _input;
  RoomLook? _look;
  RoomFrame? _frame;

  /// Il fotogramma di [input] nel tema [look] (luce, foschia, ombre).
  RoomFrame frameFor(FrameInput input, {RoomLook look = kPlanciaLook}) {
    final last = _input, frame = _frame;
    if (last != null &&
        frame != null &&
        identical(_look, look) &&
        sameFrameInput(last, input)) {
      return frame;
    }
    final built = Timeline.timeSync(
      'workspace3d.frame',
      () => buildRoomFrame(
        input,
        tokenArgb: tokenArgb,
        reuse: _buffers,
        look: look,
      ),
    );
    _look = look;
    _input = input;
    _frame = built;
    return built;
  }
}

const _noStats = (
  entities: 0,
  culled: 0,
  entered: 0,
  backfaced: 0,
  clipped: 0,
  emitted: 0,
  micros: 0,
);

final _empty = RoomFrame(
  positions: Float32List(0),
  colors: Int32List(0),
  depths: Float64List(0),
  triangles: 0,
  farTriangles: 0,
  stats: _noStats,
  shadows: Float32List(0),
);

/// Il fotogramma di [input]: una passata per i due lati del Core.
/// [tokenArgb] è il colore di ogni `HudToken`, per indice; [reuse] i buffer
/// di lavoro da riusare (il fotogramma restituito non li tocca: i suoi
/// buffer sono suoi). Con [lod] (predefinito) le riduzioni per distanza:
/// la testa piccola sotto `headMinPx`, gli oggetti sotto `itemMinPx` che
/// non si disegnano; senza, ogni oggetto com'è al suo livello (il
/// confronto col pittore di prima).
RoomFrame buildRoomFrame(
  FrameInput input, {
  required List<int> tokenArgb,
  FrameBuffers? reuse,
  bool lod = true,
  RoomLook look = kPlanciaLook,
}) {
  final sw = Stopwatch()..start();
  final light = look.light;
  final foggy = look.fog > 0;
  final fogColor = _rgba(look.fogArgb);
  // Le ombre: mai in «Essenziale», mai sotto un fantasma.
  final shady = look.shadow > 0 && input.tier != RoomTier.essential;
  final lamp = _lampOf(light);
  final shadows = <double>[];
  assert(() {
    RoomCounters.frameBuilds++;
    return true;
  }());
  final w = input.width, h = input.height;
  if (w <= 0 || h <= 0 || input.entities.isEmpty) {
    RoomCounters.last = _noStats;
    return _empty;
  }
  final buffers = reuse ?? FrameBuffers();
  final camera = input.camera;
  final coreDepth = coreDepthOf(camera, input.core);

  // La base della camera, una volta: gli stessi conti di `toView`.
  final eye = camera.eye;
  final forward = (camera.target - eye).normalized();
  final right = forward.cross(const Vec3(0, 1, 0)).normalized();
  final up = right.cross(forward);
  final ex = eye.x, ey = eye.y, ez = eye.z;
  final fx = forward.x, fy = forward.y, fz = forward.z;
  final rx = right.x, ry = right.y, rz = right.z;
  final ux = up.x, uy = up.y, uz = up.z;
  final f = camera.focal(h);
  // Le pendenze dei lati dell'inquadratura.
  final slopeX = (w / 2) / f, slopeY = (h / 2) / f;
  const near = OrbitCamera.near;

  // Il livello: in navigazione leggera le forme e la soglia degli oggetti
  // piccoli di «Essenziale».
  final spec = kRoomTiers[input.tier]!;
  final meshTier = input.lightNav ? RoomTier.essential : input.tier;
  final itemMinPx = input.lightNav
      ? math.max(spec.itemMinPx, kEssentialDetail.itemMinPx)
      : spec.itemMinPx;

  /// La testa di [e] fa meno di `headMinPx` sullo schermo.
  bool smallHead(SceneEntity e) {
    final head = _headOf(e);
    if (head == null) return false;
    final depth =
        (head[0] - ex) * fx + (head[1] - ey) * fy + (head[2] - ez) * fz;
    if (depth <= near) return false;
    return head[3] * f / depth < spec.headMinPx;
  }

  // I pezzi da dipingere, per oggetto.
  final chunks = <_Chunk>[];
  final groups = <int>[]; // dove finisce ogni oggetto in [chunks]
  final isStation = <bool>[];
  final isGhost = <bool>[];
  var total = 0;
  for (final e in input.entities) {
    if (e.get<Workstation>() != null) {
      final station = stationTrisOf(
        e,
        tier: meshTier,
        smallHead: lod && smallHead(e),
      )!;
      final tint = input.tints[e.id];
      final avatar = avatarOf(e, input.models);
      if (avatar != null) {
        // Il corpo è il modello scelto dalla persona, coi colori del file;
        // lo stato dell'agente lo accende, come per il corpo disegnato.
        final mesh = _typedOf(_avatarMeshOf(e, avatar));
        // Un modello senza colori suoi (di solito li aveva in una texture,
        // che qui non si legge) prende il colore del corpo: due agenti con
        // lo stesso modello restano distinti.
        final plain = _plainModel(avatar);
        final (front, back) = mesh.lit(
          plain
              ? _rgba(tokenArgb[e.get<Workstation>()!.body.primary.index])
              : (a: 255, r: 255, g: 255, b: 255),
          tint?.emissive ?? 0,
          !plain,
          light,
        );
        chunks.add((mesh: mesh, front: front, back: back));
        total += mesh.count;
      }
      for (final (:part, :tris) in station) {
        if (avatar != null &&
            (kBodyRoles.contains(part.role) ||
                kChairRoles.contains(part.role))) {
          continue;
        }
        final look = _partLook(part, tint, tokenArgb);
        final mesh = _typedOf(tris);
        final (front, back) = mesh.lit(look.color, look.emissive, false, light);
        chunks.add((mesh: mesh, front: front, back: back));
        total += mesh.count;
      }
      groups.add(chunks.length);
      isStation.add(true);
      isGhost.add(input.ghosts.contains(e.id));
      continue;
    }
    if (furnitureTrisOf(e, tier: meshTier) case final parts?) {
      // Un arredo: ogni parte col suo colore. Il valore vivo vale per
      // tutto l'arredo: nasconde, accende o abbassa attorno alla base
      // dell'ingombro, come un oggetto solo.
      final binding = input.looks[e.id];
      final level = binding?.level;
      final target = level == null ? null : binding!.target;
      if (target == BindingTarget.visible && level == 0) continue;
      final place = e.get<Placement>() ?? const Placement();
      final floor = place.pos.y - e.get<Furniture>()!.size.y * place.scale / 2;
      for (final (:part, :tris) in parts) {
        final shown = target == BindingTarget.scaleY
            ? _loweredOf(tris, level!, floor: floor)
            : tris;
        final mesh = _typedOf(shown);
        final (front, back) = mesh.lit(
          _rgba(tokenArgb[part.token.index]),
          target == BindingTarget.emissive ? level! / 10 : part.emissive,
          false,
          light,
        );
        chunks.add((mesh: mesh, front: front, back: back));
        total += mesh.count;
      }
      groups.add(chunks.length);
      isStation.add(false);
      isGhost.add(input.ghosts.contains(e.id));
      continue;
    }
    final look = entityLookOf(
      e,
      models: input.models,
      look: input.looks[e.id],
      tier: meshTier,
    );
    if (look == null) continue;
    final token = _rgba(tokenArgb[look.token.index]);
    final base = look.placeholder
        ? (a: kPlaceholderAlpha, r: token.r, g: token.g, b: token.b)
        : token;
    final mesh = _typedOf(look.tris);
    final (front, back) = mesh.lit(base, look.emissive, look.fileColors, light);
    chunks.add((mesh: mesh, front: front, back: back));
    total += mesh.count;
    groups.add(chunks.length);
    isStation.add(false);
    isGhost.add(input.ghosts.contains(e.id));
  }
  buffers._ensure(total);

  final depthOf = buffers._depth, colorOf = buffers._color;
  final startOf = buffers._start, trisOf = buffers._tris;
  final xy = buffers._xy;
  final clipIn = buffers._clipIn, clipOut = buffers._clipOut;

  var candidates = 0, outTris = 0;
  var culled = 0, entered = 0, backfaced = 0, clipped = 0;

  var first = 0;
  for (final (g, last) in groups.indexed) {
    // Cull per entità: la scatola tutta dietro il piano vicino, o tutta
    // fuori da un lato dell'inquadratura.
    var minX = double.infinity, minY = double.infinity;
    var minZ = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    var maxZ = double.negativeInfinity;
    for (var k = first; k < last; k++) {
      final b = chunks[k].mesh.box;
      if (b[0] < minX) minX = b[0];
      if (b[1] < minY) minY = b[1];
      if (b[2] < minZ) minZ = b[2];
      if (b[3] > maxX) maxX = b[3];
      if (b[4] > maxY) maxY = b[4];
      if (b[5] > maxZ) maxZ = b[5];
    }
    if (shady && !isGhost[g] && maxY - minY > 0.04) {
      // L'ombra sta sul pavimento sotto l'ingombro, spostata via dalla
      // luce quanto l'oggetto è alto da terra; più è sospeso, più è larga
      // e chiara.
      final lift = math.max(0.0, minY);
      final shift = 0.06 + lift * 0.45;
      final sx = (minX + maxX) / 2 - lamp.x * shift;
      final sz = (minZ + maxZ) / 2 - lamp.z * shift;
      final radX = (maxX - minX) / 2 * 1.3 + 0.06 + lift * 0.25;
      final radZ = (maxZ - minZ) / 2 * 1.3 + 0.06 + lift * 0.25;
      final dark = look.shadow * (1 - lift / 2.4).clamp(0.2, 1.0);
      var ok = true;
      final at = shadows.length;
      for (final (px, pz) in [(sx, sz), (sx + radX, sz), (sx, sz + radZ)]) {
        final dx = px - ex, dy = 0.012 - ey, dz = pz - ez;
        final depth = dx * fx + dy * fy + dz * fz;
        if (depth < near) {
          ok = false;
          break;
        }
        shadows
          ..add(w / 2 + (dx * rx + dy * ry + dz * rz) * f / depth)
          ..add(h / 2 - (dx * ux + dy * uy + dz * uz) * f / depth);
      }
      if (ok) {
        shadows.add(dark);
      } else {
        shadows.length = at;
      }
    }
    var behind = 0, outL = 0, outR = 0, outB = 0, outT = 0;
    for (var corner = 0; corner < 8; corner++) {
      final px = (corner & 1) == 0 ? minX : maxX;
      final py = (corner & 2) == 0 ? minY : maxY;
      final pz = (corner & 4) == 0 ? minZ : maxZ;
      final dx = px - ex, dy = py - ey, dz = pz - ez;
      final depth = dx * fx + dy * fy + dz * fz;
      final r = dx * rx + dy * ry + dz * rz;
      final u = dx * ux + dy * uy + dz * uz;
      if (depth < near) behind++;
      if (r > depth * slopeX) outR++;
      if (r < -depth * slopeX) outL++;
      if (u > depth * slopeY) outT++;
      if (u < -depth * slopeY) outB++;
    }
    if (behind == 8 || outR == 8 || outL == 8 || outT == 8 || outB == 8) {
      culled++;
      first = last;
      continue;
    }
    // Un oggetto piccolo da lontano (la diagonale della scatola sotto
    // `itemMinPx`) non si disegna; una postazione sì, ridotta.
    if (lod && !isStation[g]) {
      final cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
      final cz = (minZ + maxZ) / 2;
      final depth = (cx - ex) * fx + (cy - ey) * fy + (cz - ez) * fz;
      if (depth > near) {
        final dx = maxX - minX, dy = maxY - minY, dz = maxZ - minZ;
        final diagonal = math.sqrt(dx * dx + dy * dy + dz * dz);
        if (diagonal * f / depth < itemMinPx) {
          culled++;
          first = last;
          continue;
        }
      }
    }

    final ghost = isGhost[g];
    for (var k = first; k < last; k++) {
      final chunk = chunks[k];
      final mesh = chunk.mesh;
      final v = mesh.v, c = mesh.c, fn = mesh.fn, two = mesh.twoSided;
      final front = chunk.front, back = chunk.back;
      final n = mesh.count;
      entered += n;
      for (var i = 0; i < n; i++) {
        final i3 = 3 * i;
        final cx = c[i3], cy = c[i3 + 1], cz = c[i3 + 2];
        // Il retro, con la normale della faccia (come prima).
        final facing =
            fn[i3] * (ex - cx) +
            fn[i3 + 1] * (ey - cy) +
            fn[i3 + 2] * (ez - cz);
        int color;
        if (facing <= 0) {
          if (two[i] == 0) {
            backfaced++;
            continue;
          }
          color = back[i];
        } else {
          color = front[i];
        }
        if (ghost) color = _ghosted(color);
        final depth = (cx - ex) * fx + (cy - ey) * fy + (cz - ez) * fz;
        if (foggy) color = _fogged(color, depth, look, fogColor);

        final i9 = 9 * i;
        final ax = v[i9] - ex, ay = v[i9 + 1] - ey, az = v[i9 + 2] - ez;
        final bx = v[i9 + 3] - ex, by = v[i9 + 4] - ey, bz = v[i9 + 5] - ez;
        final qx = v[i9 + 6] - ex, qy = v[i9 + 7] - ey, qz = v[i9 + 8] - ez;
        final ad = ax * fx + ay * fy + az * fz;
        final bd = bx * fx + by * fy + bz * fz;
        final qd = qx * fx + qy * fy + qz * fz;
        final ar = ax * rx + ay * ry + az * rz;
        final br = bx * rx + by * ry + bz * rz;
        final qr = qx * rx + qy * ry + qz * rz;
        final au = ax * ux + ay * uy + az * uz;
        final bu = bx * ux + by * uy + bz * uz;
        final qu = qx * ux + qy * uy + qz * uz;

        final start = outTris;
        if (ad >= near && bd >= near && qd >= near) {
          final o = 6 * outTris;
          xy[o] = w / 2 + ar * f / ad;
          xy[o + 1] = h / 2 - au * f / ad;
          xy[o + 2] = w / 2 + br * f / bd;
          xy[o + 3] = h / 2 - bu * f / bd;
          xy[o + 4] = w / 2 + qr * f / qd;
          xy[o + 5] = h / 2 - qu * f / qd;
          outTris++;
        } else {
          // Sutherland–Hodgman al piano vicino, come `clipToNear`.
          clipped++;
          clipIn
            ..[0] = ar
            ..[1] = au
            ..[2] = ad
            ..[3] = br
            ..[4] = bu
            ..[5] = bd
            ..[6] = qr
            ..[7] = qu
            ..[8] = qd;
          var points = 0;
          for (var p = 0; p < 3; p++) {
            final a = 3 * p, b = 3 * ((p + 1) % 3);
            final aDepth = clipIn[a + 2], bDepth = clipIn[b + 2];
            final aIn = aDepth >= near, bIn = bDepth >= near;
            if (aIn) {
              clipOut[3 * points] = clipIn[a];
              clipOut[3 * points + 1] = clipIn[a + 1];
              clipOut[3 * points + 2] = aDepth;
              points++;
            }
            if (aIn != bIn) {
              final t = (near - aDepth) / (bDepth - aDepth);
              clipOut[3 * points] = clipIn[a] + (clipIn[b] - clipIn[a]) * t;
              clipOut[3 * points + 1] =
                  clipIn[a + 1] + (clipIn[b + 1] - clipIn[a + 1]) * t;
              clipOut[3 * points + 2] = near;
              points++;
            }
          }
          if (points < 3) continue;
          for (var p = 1; p + 1 < points; p++) {
            final o = 6 * outTris;
            for (var slot = 0; slot < 3; slot++) {
              final q = 3 * (slot == 0 ? 0 : p + slot - 1);
              final d = clipOut[q + 2];
              xy[o + 2 * slot] = w / 2 + clipOut[q] * f / d;
              xy[o + 2 * slot + 1] = h / 2 - clipOut[q + 1] * f / d;
            }
            outTris++;
          }
        }
        depthOf[candidates] = depth;
        colorOf[candidates] = color;
        startOf[candidates] = start;
        trisOf[candidates] = outTris - start;
        candidates++;
      }
    }
    first = last;
  }

  // L'ordine: dal più lontano, a parità nell'ordine d'ingresso.
  final order = _sortByDepth(buffers, candidates);

  final positions = Float32List(6 * outTris);
  final colors = Int32List(3 * outTris);
  final depths = Float64List(outTris);
  var out = 0;
  var far = -1;
  for (var k = 0; k < candidates; k++) {
    final i = order[k];
    final depth = depthOf[i];
    if (far < 0 && !(depth > coreDepth)) far = out;
    final color = colorOf[i];
    final from = 6 * startOf[i];
    for (var t = 0; t < trisOf[i]; t++) {
      final o = 6 * out;
      for (var j = 0; j < 6; j++) {
        positions[o + j] = xy[from + 6 * t + j];
      }
      colors[3 * out] = color;
      colors[3 * out + 1] = color;
      colors[3 * out + 2] = color;
      depths[out] = depth;
      out++;
    }
  }
  if (far < 0) far = out;

  final stats = (
    entities: groups.length,
    culled: culled,
    entered: entered,
    backfaced: backfaced,
    clipped: clipped,
    emitted: out,
    micros: sw.elapsedMicroseconds,
  );
  RoomCounters.last = stats;
  return RoomFrame(
    positions: positions,
    colors: colors,
    depths: depths,
    triangles: out,
    farTriangles: far,
    stats: stats,
    shadows: Float32List.fromList(shadows),
  );
}

/// Gli indici `0..n-1` ordinati per profondità decrescente, stabili (a
/// parità resta l'ordine d'ingresso): fusioni dal basso, senza chiusure.
Int32List _sortByDepth(FrameBuffers buffers, int n) {
  final depth = buffers._depth;
  var src = buffers._order, dst = buffers._spare;
  for (var i = 0; i < n; i++) {
    src[i] = i;
  }
  // Pezzi da 16 per inserzione.
  const run = 16;
  for (var lo = 0; lo < n; lo += run) {
    final hi = math.min(lo + run, n);
    for (var i = lo + 1; i < hi; i++) {
      final x = src[i];
      final d = depth[x];
      var j = i - 1;
      while (j >= lo && depth[src[j]] < d) {
        src[j + 1] = src[j];
        j--;
      }
      src[j + 1] = x;
    }
  }
  for (var width = run; width < n; width *= 2) {
    for (var lo = 0; lo < n; lo += 2 * width) {
      final mid = math.min(lo + width, n), hi = math.min(lo + 2 * width, n);
      var i = lo, j = mid, k = lo;
      while (i < mid && j < hi) {
        // Il sinistro vince a parità: stabile.
        if (depth[src[i]] >= depth[src[j]]) {
          dst[k++] = src[i++];
        } else {
          dst[k++] = src[j++];
        }
      }
      while (i < mid) {
        dst[k++] = src[i++];
      }
      while (j < hi) {
        dst[k++] = src[j++];
      }
    }
    final swap = src;
    src = dst;
    dst = swap;
  }
  return src;
}
