// PNG di revisione delle schede del telefono (Macchina, Attività,
// Progetti), sul fondo Neon cosmico vero. Solo a richiesta:
//   PHONE_PNG=<cartella> flutter test test/features/phone/png/
// Senza la variabile i test si saltano. I pixel sono quelli di
// `flutter test` (Skia software), non quelli del telefono.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/phone/automations/phone_automations_tab.dart';
import 'package:brainiac_plus/features/phone/home/phone_home_dashboard.dart';
import 'package:brainiac_plus/features/phone/machine/phone_machine_tab.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_projects_tab.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'phone_png_data.dart';
import '../projects/phone_session_fakes.dart';

final _dir = Platform.environment['PHONE_PNG'];

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

Future<void> _fonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final family = entry['family']! as String;
    final fonts = (entry['fonts']! as List).cast<Map>();
    for (final name in [
      family,
      if (family == 'Inter') ...['Roboto', 'FlutterTest'],
    ]) {
      final loader = FontLoader(name);
      for (final font in fonts) {
        loader.addFont(rootBundle.load(font['asset'] as String));
      }
      await loader.load();
    }
  }
}

Future<void> _draw(
  WidgetTester tester, {
  required String name,
  required FakeSessionClient client,
  required Widget child,
  int tab = 0,
  double height = 844,
  Future<void> Function(WidgetTester)? prepare,
}) async {
  const frame = ValueKey('phone.png');
  tester.view.physicalSize = Size(390 * 2, height * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        phoneMachinePollProvider.overrideWithValue(null),
        phoneVisibleTabProvider.overrideWith((_) => tab),
      ],
      child: RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          builder: (context, c) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: c!,
          ),
          home: Scaffold(
            backgroundColor: const Color(0xFF070414),
            body: CosmicBackdrop(child: child),
          ),
        ),
      ),
    ),
  );
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  await settle();
  if (prepare != null) {
    await prepare(tester);
    await settle();
  }
  expect(tester.takeException(), isNull);
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(frame),
    );
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File(
      p.join(_dir!, 'phone-$name.png'),
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Qualche lettura dello stato, come dopo un paio di minuti a schermo.
Future<void> _readSeveralTimes(WidgetTester tester) async {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(PhoneMachineTab)),
  );
  for (var i = 0; i < 12; i++) {
    container.invalidate(phoneStatusProvider);
    container.invalidate(phoneGpuLevelProvider);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(() async {
    CosmicMotion.enabled = false;
    final dir = _dir;
    if (dir != null) {
      Directory(dir).createSync(recursive: true);
      await _fonts();
    }
  });

  final skip = _dir == null ? 'PHONE_PNG non impostata' : null;

  testWidgets('macchina', skip: skip != null, (tester) async {
    final client = pngClient();
    await _draw(
      tester,
      name: 'macchina',
      client: client,
      tab: 2,
      child: const PhoneMachineTab(),
      prepare: _readSeveralTimes,
    );
  });

  testWidgets('macchina-calda', skip: skip != null, (tester) async {
    final client = pngClient(hot: true);
    await _draw(
      tester,
      name: 'macchina-calda',
      client: client,
      tab: 2,
      child: const PhoneMachineTab(),
      prepare: _readSeveralTimes,
    );
  });

  testWidgets('macchina-lettura', skip: skip != null, (tester) async {
    final client = pngClient();
    await _draw(
      tester,
      name: 'macchina-lettura',
      client: client,
      height: 1500,
      child: const PhoneMachineReadingScreen(part: 'cpu', title: 'Processore'),
    );
  });

  testWidgets('attivita', skip: skip != null, (tester) async {
    final client = pngClient();
    await _draw(
      tester,
      name: 'attivita',
      client: client,
      tab: 3,
      height: 1200,
      child: const PhoneAutomationsTab(),
    );
  });

  testWidgets('attivita-vuota', skip: skip != null, (tester) async {
    final client = pngClient(noAutomations: true);
    await _draw(
      tester,
      name: 'attivita-vuota',
      client: client,
      tab: 3,
      child: const PhoneAutomationsTab(),
    );
  });

  testWidgets('progetti', skip: skip != null, (tester) async {
    final client = pngClient();
    await _draw(
      tester,
      name: 'progetti',
      client: client,
      tab: 1,
      height: 1100,
      child: PhoneProjectsTab(onOpenVoice: () {}),
    );
  });

  testWidgets('progetti-chat', skip: skip != null, (tester) async {
    final client = pngClient();
    await _draw(
      tester,
      name: 'progetti-chat',
      client: client,
      tab: 1,
      child: PhoneProjectsTab(onOpenVoice: () {}),
      prepare: (tester) async {
        await tester.tap(find.text('rete7').first);
      },
    );
  });
}
