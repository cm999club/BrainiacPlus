// Come si disegna una schermata del telefono per le PNG di revisione.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/phone/home/phone_home_dashboard.dart';
import 'package:brainiac_plus/features/phone/machine/phone_machine_tab.dart';
import 'package:brainiac_plus/features/phone/models/phone_models_screen.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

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
  // Il codice: sul telefono «monospace» è del sistema, qui si prende dalla
  // macchina che disegna, se c'è.
  final mono = File('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf');
  if (mono.existsSync()) {
    final bytes = ByteData.sublistView(mono.readAsBytesSync());
    await (FontLoader('monospace')..addFont(Future.value(bytes))).load();
  }
}

/// Le immagini si decodificano fuori dall'orologio finto dei test: senza,
/// resterebbero vuote.
Future<void> _images(WidgetTester tester) => tester.runAsync(() async {
  for (final e in find.byType(Image).evaluate().toList()) {
    await precacheImage((e.widget as Image).image, e);
  }
});

Future<void> drawPhone(
  WidgetTester tester, {
  required String name,
  required FakeSessionClient client,
  required Widget child,
  int tab = 0,
  double height = 844,

  /// Una pagina aperta sopra le schede: ha la freccia per tornare.
  bool pushed = false,
  List<Override> overrides = const [],
  Future<void> Function(WidgetTester)? prepare,
}) async {
  final page = Scaffold(
    backgroundColor: const Color(0xFF070414),
    body: CosmicBackdrop(child: child),
  );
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
        phoneModelsPollProvider.overrideWithValue((_) => null),
        phoneVisibleTabProvider.overrideWith((_) => tab),
        ...overrides,
      ],
      child: RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          locale: const Locale('it'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, c) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: c!,
          ),
          initialRoute: pushed ? '/pagina' : '/',
          routes: {
            '/': (_) => pushed ? const SizedBox() : page,
            '/pagina': (_) => page,
          },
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
  await _images(tester);
  await settle();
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

/// Prepara cartella e caratteri; vero se le PNG non sono state chieste e i
/// test si saltano.
bool phonePngSetup() {
  setUpAll(() async {
    CosmicMotion.enabled = false;
    final dir = _dir;
    if (dir != null) {
      Directory(dir).createSync(recursive: true);
      await _fonts();
    }
  });
  return _dir == null;
}
