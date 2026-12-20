import 'dart:typed_data';

import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_frame.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_look.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart';
import 'package:brainiac_plus/features/workspace3d/render/scene_painter.dart'
    show kHudTokenArgb;
import 'package:brainiac_plus/features/workspace3d/render/shape_mesh.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:flutter_test/flutter_test.dart';

SceneEntity _cube(String id, Vec3 pos) => SceneEntity(
  id: id,
  components: [
    Placement(pos: pos),
    const Shape(size: Vec3(1, 1, 1)),
  ],
);

FrameInput _input(
  List<SceneEntity> entities, {
  RoomTier tier = RoomTier.full,
  Set<String> ghosts = const {},
}) => (
  camera: OrbitCamera.home,
  width: 1440.0,
  height: 900.0,
  core: kCorePosition,
  entities: entities,
  models: const {},
  tints: const {},
  looks: const {},
  tier: tier,
  lightNav: false,
  ghosts: ghosts,
);

RoomFrame _frame(FrameInput input, RoomLook look) =>
    buildRoomFrame(input, tokenArgb: kHudTokenArgb, look: look);

void main() {
  final scene = [
    _cube('vicino', const Vec3(2, 0.5, 2.5)),
    _cube('lontano', const Vec3(-2, 0.5, -3)),
  ];

  test('i temi: uno per id, con «Plancia» senza cielo, foschia né ombre', () {
    expect(kRoomLooks.keys, RoomLookId.values);
    for (final MapEntry(:key, :value) in kRoomLooks.entries) {
      expect(value.id, key);
      expect(value.fogFar, greaterThan(value.fogNear));
      expect(value.fog, inInclusiveRange(0, 1));
      expect(value.shadow, inInclusiveRange(0, 1));
      // La luce arriva dall'alto: un pavimento mai al buio.
      expect(value.light.dir.y, greaterThan(0));
    }
    expect(kPlanciaLook.hasSky, isFalse);
    expect(kPlanciaLook.fog, 0);
    expect(kPlanciaLook.shadow, 0);
    expect(kPlanciaLook.floorArgb, isNull);
    for (final id in RoomLookId.values.skip(1)) {
      final look = kRoomLooks[id]!;
      expect(look.hasSky, isTrue, reason: id.name);
      expect(look.shadow, greaterThan(0), reason: id.name);
      expect(look.floorArgb, isNotNull, reason: id.name);
    }
  });

  test('un nome sconosciuto o mancante è «Plancia»', () {
    expect(roomLookIdFrom(null), RoomLookId.plancia);
    expect(roomLookIdFrom('aurora'), RoomLookId.plancia);
    expect(roomLookIdFrom('neon'), RoomLookId.neon);
  });

  test('«Plancia» senza dirlo è «Plancia»: lo stesso fotogramma, '
      'senza ombre', () {
    final plain = buildRoomFrame(_input(scene), tokenArgb: kHudTokenArgb);
    final named = _frame(_input(scene), kPlanciaLook);
    expect(named.positions, plain.positions);
    expect(named.colors, plain.colors);
    expect(plain.shadows, isEmpty);
  });

  test('la luce di «Plancia» è quella di sempre: 35 % al buio, pieno di '
      'fronte', () {
    // Una faccia girata dall'altra parte: solo la luce di sempre.
    expect(shadeArgb(0xFFC86432, const Vec3(0, -1, 0), 0), 0xFF462311);
    // Una faccia che guarda la luce in pieno: il colore com'è.
    final toLight = const Vec3(0.4, 1, 0.6).normalized();
    expect(shadeArgb(0xFFC86432, toLight, 0), 0xFFC86432);
  });

  test('una luce colorata tinge, e l\'opacità resta', () {
    const warm = RoomLight(ambient: 0.5, diffuse: 0, ambientArgb: 0xFFFF8000);
    final c = shadeArgb(0x80FFFFFF, const Vec3(0, 1, 0), 0, light: warm);
    expect(c >> 24 & 0xff, 0x80);
    expect(c >> 16 & 0xff, 128);
    expect(c >> 8 & 0xff, 64);
    expect(c & 0xff, 0);
  });

  test('un altro tema cambia i colori, mai la geometria', () {
    final plain = _frame(_input(scene), kPlanciaLook);
    final neon = _frame(_input(scene), kNeonLook);
    expect(neon.positions, plain.positions);
    expect(neon.triangles, plain.triangles);
    expect(neon.colors, isNot(plain.colors));
  });

  test('la foschia sfuma solo chi è lontano', () {
    const foggy = RoomLook(
      id: RoomLookId.studio,
      fog: 1,
      fogArgb: 0xFF00FF00,
      fogNear: 8,
      fogFar: 9,
    );
    final plain = _frame(_input(scene), kPlanciaLook);
    final fog = _frame(_input(scene), foggy);
    var same = 0, green = 0;
    for (var i = 0; i < plain.triangles; i++) {
      final depth = plain.depths[i];
      if (depth <= 8) {
        expect(fog.colors[3 * i], plain.colors[3 * i]);
        same++;
      } else if (depth >= 9) {
        // Tutto nella foschia: il suo colore, con l'opacità dell'oggetto.
        expect(fog.colors[3 * i] & 0xFFFFFF, 0x00FF00);
        green++;
      }
    }
    expect(same, greaterThan(0));
    expect(green, greaterThan(0));
  });

  test('un\'ombra per oggetto, sul pavimento sotto di lui', () {
    final frame = _frame(_input(scene), kNeonLook);
    expect(frame.shadows, hasLength(7 * 2));
    for (var i = 0; i < frame.shadows.length; i += 7) {
      expect(frame.shadows[i + 6], closeTo(kNeonLook.shadow, 1e-6));
      // Il raggio lungo x va a destra sullo schermo, dalla vista di casa.
      expect(frame.shadows[i + 2], greaterThan(frame.shadows[i]));
    }
  });

  test('un oggetto sospeso ha l\'ombra più chiara; un tappeto piatto, un '
      'fantasma e «Essenziale» non ne hanno', () {
    final high = _frame(
      _input([_cube('alto', const Vec3(2, 1.7, 2))]),
      kNeonLook,
    );
    expect(high.shadows, hasLength(7));
    expect(high.shadows[6], lessThan(kNeonLook.shadow));
    expect(high.shadows[6], greaterThan(0));

    final rug = SceneEntity(
      id: 'tappeto',
      components: const [
        Placement(pos: Vec3(0, 0.01, 2.5)),
        Shape(shape: ShapeKind.plane, size: Vec3(2, 0, 1)),
      ],
    );
    expect(_frame(_input([rug]), kNeonLook).shadows, isEmpty);
    expect(
      _frame(_input(scene, ghosts: {'vicino', 'lontano'}), kNeonLook).shadows,
      isEmpty,
    );
    expect(
      _frame(_input(scene, tier: RoomTier.essential), kNeonLook).shadows,
      isEmpty,
    );
  });

  test('la cache rifà il fotogramma quando cambia il tema', () {
    final cache = RoomFrameCache(tokenArgb: kHudTokenArgb);
    final input = _input(scene);
    final a = cache.frameFor(input);
    expect(identical(cache.frameFor(input), a), isTrue);
    final b = cache.frameFor(input, look: kNeonLook);
    expect(identical(b, a), isFalse);
    expect(identical(cache.frameFor(input, look: kNeonLook), b), isTrue);
  });

  test('un modello: il colore del triangolo è la media dei vertici, e la '
      'luce propria del file lo accende', () {
    final part = MeshPart(
      positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]),
      indices: Uint32List.fromList([0, 1, 2]),
      argb: 0xFF000000,
      colors: Uint32List.fromList([0xFFFF0000, 0xFF00FF00, 0xFF0000FF]),
      emissive: 1,
    );
    final model = GlbModel(
      parts: [part],
      min: Vec3.zero,
      max: const Vec3(1, 1, 0),
    );
    final tri = meshTris(model, const Placement()).single;
    expect(tri.argb, 0xFF555555);
    expect(tri.glow, 1);

    SceneEntity lamp(double emissive) => SceneEntity(
      id: 'lampada',
      components: const [
        Placement(pos: Vec3(0, 1, 2.5)),
        MeshRef('a'),
      ],
    );
    GlbModel glowing(double emissive) => GlbModel(
      parts: [
        MeshPart(
          positions: part.positions,
          indices: part.indices,
          argb: 0xFF808080,
          doubleSided: true,
          emissive: emissive,
        ),
      ],
      min: Vec3.zero,
      max: const Vec3(1, 1, 0),
    );
    int colorOf(double emissive) => _frame((
      camera: OrbitCamera.home,
      width: 1440.0,
      height: 900.0,
      core: kCorePosition,
      entities: [lamp(emissive)],
      models: {'a': glowing(emissive)},
      tints: const {},
      looks: const {},
      tier: RoomTier.full,
      lightNav: false,
      ghosts: const {},
    ), kPlanciaLook).colors.first;
    expect(colorOf(1) & 0xff, greaterThan(colorOf(0) & 0xff));
  });
}
