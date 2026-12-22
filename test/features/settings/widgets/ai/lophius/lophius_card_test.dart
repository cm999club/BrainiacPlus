import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/heretic/heretic_job.dart';
import 'package:brainiac_plus/core/heretic/heretic_local_models.dart';
import 'package:brainiac_plus/core/lophius/lophius.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_banner.dart';
import 'package:brainiac_plus/features/connections/local_services/local_web_screen.dart';
import 'package:brainiac_plus/features/settings/providers/heretic_models_provider.dart';
import 'package:brainiac_plus/features/settings/providers/lophius_controller.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/lophius/lophius_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/lophius_fakes.dart';

const _rocm = MachineProfile(
  os: MachineOs.linux,
  accels: {Accel.rocm, Accel.cpu},
  accelLabel: 'ROCm 7.2',
);

Finder _key(String k) => find.byKey(ValueKey('lophius.$k'));

void main() {
  late FakeLophiusMachine pc;
  late LophiusController controller;
  late List<Uri> shown;

  Future<void> pump(
    WidgetTester tester, {
    HostOs os = HostOs.linux,
    MachineProfile profile = _rocm,
    bool installed = true,
    bool ownOpener = true,
    List<HereticLocalModel> models = const [],
  }) async {
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final paths = LophiusPaths('/home/tu', os: os);
    pc = FakeLophiusMachine()..pythons['/usr/bin/python3'] = '3.14';
    if (installed) {
      pc.files[paths.python] = '';
      pc.installed = '1.0.0';
    }
    shown = [];
    controller = LophiusController(
      machine: pc,
      paths: paths,
      card: (body, {required cancelled}) => body(),
      poll: const Duration(milliseconds: 1),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          lophiusControllerProvider.overrideWith((ref) => controller),
          hostOsProvider.overrideWithValue(os),
          machineProfileProvider.overrideWith((ref) async => profile),
          hereticLocalModelsProvider.overrideWith((ref) async => models),
          localPageBrowserProvider.overrideWithValue((uri) async {
            shown.add(uri);
            return true;
          }),
          if (ownOpener)
            lophiusPageOpenerProvider.overrideWithValue(
              (_, page) async => shown.add(page),
            ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            backgroundColor: const Color(0xFF0B0E1A),
            body: RepaintBoundary(
              key: const ValueKey('png'),
              child: ColoredBox(
                color: const Color(0xFF0B0E1A),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: const LophiusCard(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unfold(WidgetTester tester) async {
    await tester.tap(_key('fold'));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    controller.close();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
  }

  testWidgets('starts folded, and unfolds on the installation', (t) async {
    await pump(t, installed: false);
    expect(find.text('Da installare'), findsOneWidget);
    expect(_key('install'), findsNothing);
    await unfold(t);
    expect(find.text('PyTorch per ROCm'), findsOneWidget);
    expect(_key('open'), findsNothing);
    await t.tap(_key('install'));
    await t.pumpAndSettle();
    expect(pc.starts, hasLength(4));
  });

  testWidgets('without Python it offers to install it', (t) async {
    await pump(t, installed: false);
    pc.pythons.clear();
    await unfold(t);
    await t.tap(_key('install'));
    await t.pumpAndSettle();
    expect(find.byType(SystemInstallBanner), findsOneWidget);
  });

  testWidgets('a Mac with an Intel processor says why not', (t) async {
    await pump(
      t,
      os: HostOs.macos,
      installed: false,
      profile: const MachineProfile(os: MachineOs.macos),
    );
    await unfold(t);
    expect(_key('noTorch'), findsOneWidget);
    expect(_key('install'), findsNothing);
  });

  testWidgets('opens the notebook, shows it again, closes it', (t) async {
    await pump(t);
    await unfold(t);
    await t.tap(_key('open'));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();
    expect(shown, hasLength(1));
    expect(find.text('Aperto su $kLophiusFirstModel'), findsOneWidget);
    // The address, with its token, is never on the screen.
    expect(find.textContaining('token'), findsNothing);
    await t.tap(_key('show'));
    expect(shown, hasLength(2));
    await t.tap(_key('close'));
    await t.pump(const Duration(milliseconds: 50));
    await t.pumpAndSettle();
    expect(_key('open'), findsOneWidget);
  });

  testWidgets('a name that is not a model cannot be opened', (t) async {
    await pump(t);
    await unfold(t);
    await t.enterText(_key('model'), 'qwen');
    await t.pump();
    expect(t.widget<SettingsAction>(_key('open')).onPressed, isNull);
    expect(find.textContaining('autore/nome'), findsOneWidget);
  });

  testWidgets('a model of this computer is one tap away', (t) async {
    await pump(
      t,
      models: [
        HereticLocalModel(
          name: 'Qwen/Qwen3-8B',
          path: '/x',
          source: HereticModelSource.hfCache,
          verdict: HereticModelVerdict.usable,
          ref: HereticModelRef.parse('Qwen/Qwen3-8B'),
        ),
      ],
    );
    await unfold(t);
    await t.tap(_key('choice.Qwen/Qwen3-8B'));
    await t.pump();
    expect(
      t.widget<TextField>(_key('model')).controller!.text,
      'Qwen/Qwen3-8B',
    );
  });

  for (final os in [HostOs.macos, HostOs.windows]) {
    testWidgets('on ${os.name} the notebook opens in the browser', (t) async {
      await pump(
        t,
        os: os,
        ownOpener: false,
        profile: const MachineProfile(
          os: MachineOs.linux,
          accels: {Accel.metal, Accel.cuda},
        ),
      );
      await unfold(t);
      await t.tap(_key('open'));
      await t.pump(const Duration(milliseconds: 50));
      await t.pump();
      expect(shown.single.host, '127.0.0.1');
      expect(shown.single.queryParameters['token'], isNotEmpty);
      await close(t);
    });
  }

  testWidgets('PNG for review', (t) async {
    final dir = Platform.environment['LOPHIUS_PNG']!;
    await t.runAsync(() async {
      final manifest =
          jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final entry in manifest.cast<Map<String, Object?>>()) {
        final family = entry['family']! as String;
        // The app's own font instead of the test's boxes.
        for (final name in [
          family,
          if (family == 'Inter') ...['Roboto', 'FlutterTest'],
        ]) {
          final loader = FontLoader(name);
          for (final f in (entry['fonts']! as List).cast<Map>()) {
            loader.addFont(rootBundle.load(f['asset'] as String));
          }
          await loader.load();
        }
      }
    });
    Future<void> shot(String name) async {
      final box = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('png')),
      );
      await t.runAsync(() async {
        for (final e in find.byType(Image).evaluate()) {
          await precacheImage((e.widget as Image).image, e);
        }
      });
      await t.pump();
      await t.runAsync(() async {
        final image = await box.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    await pump(t, installed: false);
    await unfold(t);
    await shot('1-installa');
    // A new scope: the old one would keep the first machine.
    await t.pumpWidget(const SizedBox());
    await pump(t);
    await unfold(t);
    await shot('2-scegli');
    await t.tap(_key('open'));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();
    await shot('3-aperto');
    await close(t);
  }, skip: Platform.environment['LOPHIUS_PNG'] == null);
}
