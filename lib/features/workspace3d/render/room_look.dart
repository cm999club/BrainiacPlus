/// L'aspetto della stanza 3D: cielo, luce, guscio, foschia e ombre, come
/// dati. Dart puro (lo legge anche il fotogramma, `room_frame.dart`).
///
/// Quattro temi pronti ([kRoomLooks]). «Plancia» è la stanza com'era
/// prima dei temi, uguale al byte: niente cielo, la luce di sempre, niente
/// foschia né ombre. Gli altri colori sono qui, non nel tema dell'app: la
/// stanza non cambia col tema chiaro o scuro.
///
/// La scelta è una comodità di chi guarda (preferenze, come la qualità),
/// non sta nel file della stanza.
library;

import '../math/vec3.dart';

/// I temi della stanza.
enum RoomLookId { plancia, neon, notte, studio }

/// La luce: da dove arriva ([dir], verso la luce), quanta ce n'è sempre
/// ([ambient]) e quanta secondo quanto la faccia la guarda ([diffuse]),
/// coi loro colori (ARGB, l'alfa non conta).
final class RoomLight {
  final Vec3 dir;
  final double ambient;
  final double diffuse;
  final int ambientArgb;
  final int lightArgb;

  const RoomLight({
    this.dir = const Vec3(0.4, 1, 0.6),
    this.ambient = 0.35,
    this.diffuse = 0.65,
    this.ambientArgb = 0xFFFFFFFF,
    this.lightArgb = 0xFFFFFFFF,
  });
}

/// Una nube nel cielo: dove sta (una direzione), quanto è larga (la
/// tangente del suo mezzo angolo) e il colore al centro.
typedef RoomNebula = ({Vec3 dir, double spread, int argb});

/// Un tema della stanza.
final class RoomLook {
  final RoomLookId id;
  final RoomLight light;

  /// Il cielo dall'alto al basso; null = niente cielo (si vede la pagina).
  final int? skyTop;
  final int? skyBottom;
  final bool stars;
  final List<RoomNebula> nebulae;

  /// I colori del guscio (con l'alfa); null = quelli del tema della
  /// plancia, come prima dei temi.
  final int? floorArgb;
  final int? wallArgb;
  final int? gridArgb;
  final int? edgeArgb;

  /// La foschia: quanto, al massimo, un oggetto lontano sfuma verso
  /// [fogArgb] (0 = niente), fra [fogNear] e [fogFar] metri dalla camera.
  final double fog;
  final int fogArgb;
  final double fogNear;
  final double fogFar;

  /// L'ombra di contatto sotto gli oggetti: quanto è scura al centro
  /// (0 = niente ombre).
  final double shadow;

  const RoomLook({
    required this.id,
    this.light = const RoomLight(),
    this.skyTop,
    this.skyBottom,
    this.stars = false,
    this.nebulae = const [],
    this.floorArgb,
    this.wallArgb,
    this.gridArgb,
    this.edgeArgb,
    this.fog = 0,
    this.fogArgb = 0xFF000000,
    this.fogNear = 6,
    this.fogFar = 18,
    this.shadow = 0,
  });

  bool get hasSky => skyTop != null && skyBottom != null;
}

/// «Plancia»: la stanza di prima dei temi.
const kPlanciaLook = RoomLook(id: RoomLookId.plancia);

/// «Neon cosmico»: il cielo dell'app (viola profondo, stelle, nubi viola,
/// magenta e arancio), vetro scuro, luce calda dall'alto e ombra viola.
const kNeonLook = RoomLook(
  id: RoomLookId.neon,
  light: RoomLight(
    dir: Vec3(0.55, 1, 0.45),
    ambient: 0.42,
    diffuse: 0.72,
    ambientArgb: 0xFFD9CCFF,
    lightArgb: 0xFFFFF3E6,
  ),
  skyTop: 0xFF0B0717,
  skyBottom: 0xFF1D0F3F,
  stars: true,
  nebulae: [
    (dir: Vec3(-0.55, 0.32, -1), spread: 0.55, argb: 0x667D44F1),
    (dir: Vec3(0.7, 0.12, -1), spread: 0.42, argb: 0x4DE040FB),
    (dir: Vec3(0.15, -0.28, -1), spread: 0.5, argb: 0x33FF7A1A),
    (dir: Vec3(-1, 0.1, -0.2), spread: 0.5, argb: 0x403B5BFF),
    (dir: Vec3(1, 0.3, -0.1), spread: 0.45, argb: 0x407D44F1),
  ],
  floorArgb: 0xE61B1138,
  wallArgb: 0x5C24154C,
  gridArgb: 0x477D44F1,
  edgeArgb: 0x99C9B5FF,
  fog: 0.26,
  fogArgb: 0xFF2A1858,
  fogNear: 6.5,
  fogFar: 16,
  shadow: 0.5,
);

/// «Notte»: cielo blu quasi nero, luce fredda di lato, ombre lunghe.
const kNotteLook = RoomLook(
  id: RoomLookId.notte,
  light: RoomLight(
    dir: Vec3(-0.6, 0.9, 0.35),
    ambient: 0.3,
    diffuse: 0.66,
    ambientArgb: 0xFFB4C4FF,
    lightArgb: 0xFFE2EAFF,
  ),
  skyTop: 0xFF04050D,
  skyBottom: 0xFF0B1330,
  stars: true,
  nebulae: [
    (dir: Vec3(0.5, 0.35, -1), spread: 0.6, argb: 0x403B5BFF),
    (dir: Vec3(-0.8, 0.15, -0.8), spread: 0.4, argb: 0x269FB0FF),
  ],
  floorArgb: 0xEB080B1A,
  wallArgb: 0x4710193A,
  gridArgb: 0x383B5BFF,
  edgeArgb: 0x809FB0FF,
  fog: 0.46,
  fogArgb: 0xFF0B1330,
  fogNear: 6,
  fogFar: 15,
  shadow: 0.55,
);

/// «Studio»: grigio neutro e luce piena, per guardare bene forme e
/// modelli.
const kStudioLook = RoomLook(
  id: RoomLookId.studio,
  light: RoomLight(dir: Vec3(0.3, 1, 0.7), ambient: 0.5, diffuse: 0.6),
  skyTop: 0xFF30343F,
  skyBottom: 0xFF171A21,
  floorArgb: 0xF52B2F3A,
  wallArgb: 0xB8353A47,
  gridArgb: 0x24FFFFFF,
  edgeArgb: 0x59FFFFFF,
  fog: 0.16,
  fogArgb: 0xFF22252E,
  fogNear: 7,
  fogFar: 18,
  shadow: 0.5,
);

/// I temi, per id.
const Map<RoomLookId, RoomLook> kRoomLooks = {
  RoomLookId.plancia: kPlanciaLook,
  RoomLookId.neon: kNeonLook,
  RoomLookId.notte: kNotteLook,
  RoomLookId.studio: kStudioLook,
};

/// Il tema salvato sotto [saved]; un nome sconosciuto (di una build più
/// nuova, o rovinato) è «Plancia».
RoomLookId roomLookIdFrom(String? saved) {
  for (final id in RoomLookId.values) {
    if (id.name == saved) return id;
  }
  return RoomLookId.plancia;
}
