import 'dart:typed_data';
import 'dart:ui';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/office/status_tint.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_counters.dart';
import 'package:brainiac_plus/features/workspace3d/render/scene_painter.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:flutter_test/flutter_test.dart';

import '../assets/glb_fixtures.dart';

SceneEntity at(
  String id,
  Vec3 pos, {
  Iterable<SceneComponent> extra = const [Shape()],
}) => SceneEntity(
  id: id,
  components: [
    Placement(pos: pos),
    ...extra,
  ],
);

/// Dipinge e restituisce i pixel, per guardare cosa copre cosa.
Future<ByteData> render(ScenePainter painter, Size size) async {
  final recorder = PictureRecorder();
  painter.paint(Canvas(recorder), size);
  final image = await recorder.endRecording().toImage(
    size.width.toInt(),
    size.height.toInt(),
  );
  final data = (await image.toByteData())!;
  image.dispose();
  return data;
}

Color pixel(ByteData d, int width, Offset o) {
  final i = ((o.dy.round() * width) + o.dx.round()) * 4;
  return Color.fromARGB(
    d.getUint8(i + 3),
    d.getUint8(i),
    d.getUint8(i + 1),
    d.getUint8(i + 2),
  );
}

/// Una cache sola per tutto il file: due pittori si confrontano solo se
/// condividono la cache, come i due dello schermo.
final _frames = RoomFrameCache(tokenArgb: kHudTokenArgb);

/// Il punto alla profondità [depth] davanti a [camera]: il Core messo lì
/// divide i due lati a quella profondità (-1: tutto è «lontano»).
Vec3 coreAt(OrbitCamera camera, double depth) =>
    camera.eye + (camera.target - camera.eye).normalized() * depth;

ScenePainter painterFor(
  List<SceneEntity> entities, {
  OrbitCamera? camera,
  CoreSide side = CoreSide.far,
  double coreDepth = -1,
  Map<String, GlbModel> models = const {},
  Map<String, StatusTint> tints = const {},
  RoomFrameCache? frames,
}) {
  final cam = camera ?? OrbitCamera.home;
  final FrameInput input = (
    camera: cam,
    width: 0,
    height: 0,
    core: coreAt(cam, coreDepth),
    entities: entities,
    models: models,
    tints: tints,
    looks: const {},
    tier: RoomTier.full,
    lightNav: false,
    ghosts: const {},
  );
  return ScenePainter(
    frames: frames ?? _frames,
    input: () => input,
    side: side,
  );
}

void main() {
  test('ogni token ha il suo colore del tema', () {
    expect(
      HudToken.values.map(hudTokenColor).toSet(),
      hasLength(HudToken.values.length),
    );
    expect(hudTokenColor(HudToken.accent), HudTheme.accent);
    expect(kHudTokenArgb[HudToken.accent.index], HudTheme.accent.toARGB32());
  });

  test('un tappeto largo non copre la scatola che ci sta sopra', () async {
    // Il centro del tappeto è più vicino alla camera di quello della
    // scatola: ordinando per oggetto il tappeto si disegnava sopra.
    const size = Size(800, 600);
    const cam = OrbitCamera.home;
    final rug = at(
      'tappeto',
      const Vec3(0, 0.001, 2.2),
      extra: const [
        Shape(shape: ShapeKind.plane, size: Vec3(6, 0, 4)),
        Finish(token: HudToken.ok),
      ],
    );
    final box = at(
      'scatola',
      const Vec3(0, 0.3, 1.5),
      extra: const [
        Shape(size: Vec3(0.6, 0.6, 0.6)),
        Finish(token: HudToken.danger),
      ],
    );
    final pixels = await render(painterFor([rug, box]), size);
    final top = cam.project(const Vec3(0, 0.6, 1.5), size.width, size.height)!;
    final c = pixel(pixels, 800, Offset(top.x, top.y + 3));
    // Rosso della scatola, non verde del tappeto.
    expect(c.r, greaterThan(c.g), reason: '$c');
  });

  test('un oggetto accanto al Core si divide: dietro sotto, davanti sopra', () {
    const cam = OrbitCamera.home;
    final coreDepth = coreDepthOf(cam, const Vec3(0, 1.4, 0));
    final long = at(
      'trave',
      const Vec3(2.5, 0.25, 0),
      extra: const [Shape(size: Vec3(0.5, 0.5, 6))],
    );
    int drawn(CoreSide side) {
      final recorder = PictureRecorder();
      final canvas = _CountingCanvas(Canvas(recorder));
      painterFor(
        [long],
        side: side,
        coreDepth: coreDepth,
      ).paint(canvas, const Size(800, 600));
      recorder.endRecording().dispose();
      return canvas.vertices;
    }

    expect(drawn(CoreSide.far), greaterThan(0));
    expect(drawn(CoreSide.near), greaterThan(0));
  });

  test('il lato vicino si dipinge dalla sua vista del fotogramma', () async {
    const cam = OrbitCamera.home;
    final coreDepth = coreDepthOf(cam, const Vec3(0, 1.4, 0));
    final long = at(
      'trave',
      const Vec3(2.5, 0.25, 0),
      extra: const [Shape(size: Vec3(0.5, 0.5, 6))],
    );
    Future<int> ink(CoreSide side) async {
      final data = await render(
        painterFor([long], side: side, coreDepth: coreDepth),
        const Size(400, 300),
      );
      var n = 0;
      for (var i = 3; i < data.lengthInBytes; i += 4) {
        if (data.getUint8(i) != 0) n++;
      }
      return n;
    }

    final far = await ink(CoreSide.far), near = await ink(CoreSide.near);
    expect(far, greaterThan(0));
    expect(near, greaterThan(0));
    final all = await render(painterFor([long]), const Size(400, 300));
    var whole = 0;
    for (var i = 3; i < all.lengthInBytes; i += 4) {
      if (all.getUint8(i) != 0) whole++;
    }
    // I due lati insieme fanno la trave intera (a meno dei bordi).
    expect(far + near, closeTo(whole, whole * 0.05));
  });

  test(
    'un triangolo tagliato dal piano vicino si taglia, non si butta',
    () async {
      // Una lastra lunga che passa sotto la camera fin dietro di lei.
      final camera = OrbitCamera(distance: 4.5, pitch: 0.08);
      final slab = at(
        'lastra',
        Vec3(0, 0.05, camera.eye.z - 1),
        extra: const [
          Shape(size: Vec3(2, 0.1, 6)),
          Finish(token: HudToken.danger),
        ],
      );
      final pixels = await render(
        painterFor([slab], camera: camera),
        const Size(800, 600),
      );
      // In basso al centro, dove passa la lastra davanti alla camera.
      final c = pixel(pixels, 800, const Offset(400, 590));
      expect(c.a, greaterThan(0));
    },
  );

  test(
    'un modello si disegna coi colori del file; un Finish li copre',
    () async {
      const size = Size(800, 600);
      final sha = 'e' * 64;
      final model = readGlb(cubeGlb(side: 0.8, color: const [0, 1, 0, 1]));
      final e = at('vaso', const Vec3(-2.5, 0.4, 2.5), extra: [MeshRef(sha)]);
      final centre = OrbitCamera.home.project(
        const Vec3(-2.5, 0.4, 2.5),
        size.width,
        size.height,
      )!;
      Future<Color> colourWith(SceneEntity entity) async {
        final pixels = await render(
          painterFor([entity], models: {sha: model}),
          size,
        );
        return pixel(pixels, 800, Offset(centre.x, centre.y));
      }

      final green = await colourWith(e);
      expect(green.g, greaterThan(green.r + 0.2), reason: '$green');
      final red = await colourWith(
        e.withComponent(const Finish(token: HudToken.danger)),
      );
      expect(red.r, greaterThan(red.g + 0.2), reason: '$red');
      // Senza modello letto: il segnaposto, non il nulla.
      final placeholder = await render(painterFor([e]), size);
      expect(
        pixel(placeholder, 800, Offset(centre.x, centre.y)).a,
        greaterThan(0),
      );
    },
  );

  test('una postazione si disegna con le sue parti, senza forma', () async {
    const size = Size(800, 600);
    const pos = Vec3(-2.5, 0.9, 2.5);
    final station = at(
      'postazione',
      pos,
      extra: const [
        Workstation(
          agent: AgentRef(kind: AgentRefKind.generalist, projectPath: '/p'),
          body: BodySpec(
            archetype: BodyArchetype.robot,
            primary: HudToken.violet,
          ),
        ),
      ],
    );
    int drawn(List<SceneEntity> entities) {
      final recorder = PictureRecorder();
      final canvas = _CountingCanvas(Canvas(recorder));
      painterFor(entities).paint(canvas, size);
      recorder.endRecording().dispose();
      return canvas.vertices;
    }

    expect(drawn([station]), 1);
    final pixels = await render(painterFor([station]), size);
    // Il torso, viola, sta sopra il centro dell'ingombro.
    final torso = OrbitCamera.home.project(
      pos + const Vec3(0, -0.2, -0.25),
      size.width,
      size.height,
    )!;
    final c = pixel(pixels, 800, Offset(torso.x, torso.y));
    expect(c.a, greaterThan(0));
    // Una postazione non è un segnaposto: niente violetSoft trasparente.
    expect(c.a, 1.0, reason: '$c');
  });

  test('i triangoli di una postazione si fanno una volta sola', () {
    final station = at(
      'postazione',
      const Vec3(-2.5, 0.9, 2.5),
      extra: const [
        Workstation(
          agent: AgentRef(kind: AgentRefKind.generalist, projectPath: '/p'),
          body: BodySpec(),
        ),
      ],
    );
    expect(identical(stationTrisOf(station), stationTrisOf(station)), isTrue);
    // Un oggetto nuovo (un'altra istanza) si rifà.
    final moved = station.withComponent(
      const Placement(pos: Vec3(2.5, 0.9, 2.5)),
    );
    expect(identical(stationTrisOf(station), stationTrisOf(moved)), isFalse);
  });

  test('dipinge forme, segnaposto e niente senza errori', () {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    final painter = painterFor([
      at('box', const Vec3(2.5, 0.25, 2.5)),
      at(
        'sfera',
        const Vec3(-2.5, 0.5, 2.5),
        extra: const [
          Shape(shape: ShapeKind.sphere),
          Finish(token: HudToken.amber, emissive: 0.5),
        ],
      ),
      at(
        'toro',
        const Vec3(2.5, 1, -2.5),
        extra: const [Shape(shape: ShapeKind.torus, size: Vec3(0.8, 0.2, 0.8))],
      ),
      at(
        'cilindro',
        const Vec3(0, 0.5, 3),
        extra: const [
          Shape(shape: ShapeKind.cylinder, size: Vec3(0.4, 1, 0.4)),
        ],
      ),
      at('pannello', const Vec3(0, 1.5, -3.7), extra: const [WallPanel('cpu')]),
      at('scritta', const Vec3(1, 1, 1), extra: const [Label3d('x')]),
      at('dietro', const Vec3(0, 3, 12)),
    ]);
    painter.paint(canvas, const Size(800, 600));
    painter.paint(canvas, Size.zero);
    painterFor(const []).paint(canvas, const Size(800, 600));
    recorder.endRecording().dispose();
  });

  test('ridisegna solo se cambia qualcosa: una lista nuova uguale no', () {
    final list = [at('a', const Vec3(2.5, 0.25, 2.5))];
    final p = painterFor(list);
    expect(p.shouldRepaint(painterFor([...list])), isFalse);
    expect(
      p.shouldRepaint(painterFor(list, camera: OrbitCamera.home.orbit(0.1, 0))),
      isTrue,
    );
    expect(p.shouldRepaint(painterFor(list, side: CoreSide.near)), isTrue);
    expect(p.shouldRepaint(painterFor(list, coreDepth: 3)), isTrue);
    expect(p.shouldRepaint(painterFor(const [])), isTrue);
    // Un'altra cache: un altro fotogramma.
    expect(
      p.shouldRepaint(
        painterFor(list, frames: RoomFrameCache(tokenArgb: kHudTokenArgb)),
      ),
      isTrue,
    );
  });

  test('i due lati chiedono lo stesso fotogramma: si costruisce una volta', () {
    final list = [at('a', const Vec3(2.5, 0.25, 2.5))];
    final frames = RoomFrameCache(tokenArgb: kHudTokenArgb);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    RoomCounters.reset();
    for (final side in CoreSide.values) {
      painterFor(
        list,
        side: side,
        frames: frames,
      ).paint(canvas, const Size(800, 600));
    }
    recorder.endRecording().dispose();
    expect(RoomCounters.scenePaints, 2);
    expect(RoomCounters.frameBuilds, 1);
    expect(RoomCounters.last!.emitted, greaterThan(0));
  });

  group('tinte di stato', () {
    test('il disegno usa la tinta della postazione: il torso cambia', () async {
      const size = Size(800, 600);
      const pos = Vec3(-2.5, 0.9, 2.5);
      final station = at(
        'postazione',
        pos,
        extra: const [
          Workstation(
            agent: AgentRef(kind: AgentRefKind.generalist, projectPath: '/p'),
            body: BodySpec(
              archetype: BodyArchetype.robot,
              primary: HudToken.violet,
            ),
          ),
        ],
      );
      final point = OrbitCamera.home.project(
        pos + const Vec3(0, -0.2, -0.25),
        size.width,
        size.height,
      )!;
      final o = Offset(point.x, point.y);
      final plain = pixel(await render(painterFor([station]), size), 800, o);
      final tinted = pixel(
        await render(
          painterFor([station], tints: const {'postazione': StatusTint.failed}),
          size,
        ),
        800,
        o,
      );
      expect(tinted, isNot(plain));
      // Verso il rosso del «Fermo».
      expect(tinted.r, greaterThan(plain.r));
    });

    test('ridisegna quando cambia uno stato, non per una mappa nuova '
        'uguale', () {
      final list = [at('a', const Vec3(2.5, 0.25, 2.5))];
      ScenePainter withTints(Map<String, StatusTint> tints) =>
          painterFor(list, tints: tints);
      final p = withTints(statusTints({'a': PresenceKind.working}));
      expect(
        p.shouldRepaint(withTints(statusTints({'a': PresenceKind.working}))),
        isFalse,
      );
      expect(
        p.shouldRepaint(withTints(statusTints({'a': PresenceKind.done}))),
        isTrue,
      );
      expect(p.shouldRepaint(withTints(const {})), isTrue);
    });
  });
}

/// Conta i vertici disegnati, per sapere se un pittore ha disegnato.
class _CountingCanvas implements Canvas {
  final Canvas inner;
  int vertices = 0;

  _CountingCanvas(this.inner);

  @override
  void drawVertices(Vertices v, BlendMode mode, Paint paint) {
    vertices++;
    inner.drawVertices(v, mode, paint);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
