// Il banco dei fotogrammi della stanza 3D, in --profile: la stanza vera
// (`Workspace3dScreen`, negozio finto in memoria con la scena SCENE del
// banco della CPU, predefinita `affollato`), 10 s di orbita scritta (un
// trascinamento finto, un passo per vsync, avanti e indietro), con
// `SchedulerBinding.addTimingsCallback`. Stampa UNA riga JSON e chiude:
//
//   {"bench":"workspace3d_frames","scene":…,"frames":…,"ui_p50":…,
//    "ui_p90":…,"raster_p50":…,"raster_p90":…,"over_16ms":…}
//
//   flutter run --profile -d linux -t tool/workspace3d_frames_bench.dart
//   flutter run --profile -d linux -t tool/workspace3d_frames_bench.dart \
//       --dart-define=SCENE=dodici
//
// Non con l'app BrainiacPlus aperta: è la stessa GApplication, e la seconda
// istanza si limita a svegliare la prima. Con l'app aperta si può isolare
// il bus di sessione: `dbus-run-session -- flutter run --profile …`.
//
// Niente disco della persona: il negozio della stanza è in memoria, le
// preferenze sono finte, il ricordo dei progetti e la coda pure (gli stessi
// sostituti dei test della plancia). `tetto` non c'è: i suoi modelli
// sintetici non passano dal negozio (lo misura il banco della CPU).
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_counters.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/features/dashboard/dashboard_fakes.dart';
import '../test/features/workspace3d/fake_workspace_store.dart';
import 'workspace3d_bench.dart';

const _scene = String.fromEnvironment('SCENE', defaultValue: 'affollato');

/// Quanto dura l'orbita misurata.
const _orbit = Duration(seconds: 10);

/// Prima di misurare: la stanza si apre, il negozio risponde, i font
/// arrivano.
const _settle = Duration(seconds: 3);

/// Dopo: il motore manda i tempi a pacchetti (circa uno al secondo).
const _flush = Duration(milliseconds: 1500);

/// Pixel per vsync del trascinamento, e ogni quanti vsync si torna
/// indietro (0,006 rad/px: 45 passi da 6 px sono 1,6 rad, quasi tutto il
/// giro concesso).
const _step = 6.0;
const _turnEvery = 45;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final scene = benchScenes()[_scene];
  if (scene == null || scene.models.isNotEmpty) {
    stderr.writeln(
      'workspace3d_frames_bench: scena «$_scene» non disponibile qui '
      '(vuota, affollato, dodici)',
    );
    exit(2);
  }
  // Preferenze in memoria: la stanza non scrive in quelle della persona.
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  var state = WorkspaceState.empty;
  for (final e in scene.entities) {
    if (e.id == 'core') continue;
    state = state.withUserOp(AddEntity(e));
  }
  final container = ProviderContainer(
    overrides: [
      ...dashboardShellOverrides(),
      ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
      workspaceStoreProvider.overrideWithValue(
        FakeWorkspaceStore(WorkspaceLoad(state)),
      ),
    ],
  );
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.dark,
        home: const Workspace3dScreen(),
      ),
    ),
  );

  await Future<void>.delayed(_settle);
  final timings = <FrameTiming>[];
  var recording = true;
  SchedulerBinding.instance.addTimingsCallback((t) {
    if (recording) timings.addAll(t);
  });

  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  final size = view.physicalSize / view.devicePixelRatio;
  var at = Offset(size.width / 2, size.height * 0.3);
  const pointer = 7;
  GestureBinding.instance.handlePointerEvent(
    PointerDownEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryButton,
      position: at,
    ),
  );
  final started = DateTime.now();
  var frame = 0;
  var maxEntered = 0, maxEmitted = 0;
  void move(Duration _) {
    final stats = RoomCounters.last;
    if (stats != null) {
      if (stats.entered > maxEntered) maxEntered = stats.entered;
      if (stats.emitted > maxEmitted) maxEmitted = stats.emitted;
    }
    if (DateTime.now().difference(started) >= _orbit) return;
    final dir = (frame ~/ _turnEvery).isEven ? 1.0 : -1.0;
    final dy = (frame ~/ (_turnEvery * 2)).isEven ? 1.0 : -1.0;
    final delta = Offset(_step * dir, dy);
    at += delta;
    frame++;
    GestureBinding.instance.handlePointerEvent(
      PointerMoveEvent(
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryButton,
        position: at,
        delta: delta,
      ),
    );
    SchedulerBinding.instance
      ..scheduleFrameCallback(move)
      ..scheduleFrame();
  }

  SchedulerBinding.instance
    ..scheduleFrameCallback(move)
    ..scheduleFrame();
  await Future<void>.delayed(_orbit);
  GestureBinding.instance.handlePointerEvent(
    PointerUpEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      position: at,
    ),
  );
  await Future<void>.delayed(_flush);
  recording = false;

  double ms(Duration d) => d.inMicroseconds / 1000;
  double pct(List<double> s, double p) =>
      s.isEmpty ? 0 : s[((s.length - 1) * p).round()];
  double round(double v) => (v * 100).round() / 100;
  final ui = [for (final t in timings) ms(t.buildDuration)]..sort();
  final raster = [for (final t in timings) ms(t.rasterDuration)]..sort();
  stdout.writeln(
    jsonEncode({
      'bench': 'workspace3d_frames',
      'scene': _scene,
      'window': '${size.width.round()}x${size.height.round()}',
      'moves': frame,
      'frames': timings.length,
      'ui_p50': round(pct(ui, 0.5)),
      'ui_p90': round(pct(ui, 0.9)),
      'raster_p50': round(pct(raster, 0.5)),
      'raster_p90': round(pct(raster, 0.9)),
      'over_16ms': timings.where((t) => ms(t.totalSpan) > 1000 / 60).length,
      'tris_entered_max': maxEntered,
      'tris_emitted_max': maxEmitted,
    }),
  );
  exit(0);
}
