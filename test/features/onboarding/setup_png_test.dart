// The first run's services drawn to PNG, so a reviewer can look at them:
//
//   mkdir -p /abs/folder && SETUP_PNG=/abs/folder \
//     flutter test test/features/onboarding/setup_png_test.dart
//
// Skipped without SETUP_PNG.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/services/brand_voice_lines.dart';
import 'package:brainiac_plus/core/services/brand_voice_player.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/core/setup/io/setup_machine.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/onboarding/controllers/brand_voice_provider.dart';
import 'package:brainiac_plus/features/onboarding/screens/setup_wizard_screen.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/png_fonts.dart';
import '../../support/precache_images.dart';
import '../settings/images_fakes.dart';
import 'wizard_test_utils.dart';

class _Quiet extends BrandVoicePlayer {
  _Quiet() : super(load: (_) async => Uint8List(0));

  @override
  Future<bool> play(BrandVoiceLine line, {required String language}) async =>
      true;

  @override
  void stop() {}
}

void main() {
  final dir = Platform.environment['SETUP_PNG'];
  const frame = ValueKey('setup.png');

  group('PNG', () {
    setUpAll(loadPngFonts);
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> open(
      WidgetTester t,
      FakeSetupMachine machine, {
      Size size = const Size(1280, 860),
      Locale locale = const Locale('it'),
    }) async {
      t.view.physicalSize = size * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...imagesFakes(diskFree: 500 << 30),
            ...setupOverrides(machine),
            hostOsProvider.overrideWithValue(machine.known.os),
            extendedSettingsProvider.overrideWith(
              (ref) => FixedSettings(
                const ExtendedAppSettings(aiBackendPreset: 'ollama'),
              ),
            ),
            brandVoicePlayerProvider.overrideWithValue(_Quiet()),
            ghAuthProvider.overrideWith(
              (ref) async => const GhAuth(installed: true),
            ),
            backendStatusProvider.overrideWith(
              (ref) async => (primary: false, fallback: null),
            ),
            voiceStatusProvider.overrideWith(
              (ref) async => const VoiceStatus(
                input: VoiceTooling(),
                output: TtsTooling(),
                mic: MicDiagnosis(health: MicHealth.ok, sources: []),
              ),
            ),
            linuxAutostartControllerProvider.overrideWith(
              (ref) => FixedAutostartController(null),
            ),
            ds4ControlServiceProvider.overrideWithValue(
              Ds4ControlService(
                isLinux: true,
                home: '/fake',
                pathExists: (_) => false,
              ),
            ),
          ],
          child: RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              locale: locale,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: const SetupWizardScreen(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    /// Scrolls the list of the step, not the pages of the tour around it.
    Future<void> show(WidgetTester t, Finder what) async {
      final list = Scrollable.maybeOf(t.element(what), axis: Axis.vertical);
      await list?.position.ensureVisible(t.renderObject(what), alignment: 0.5);
      await t.pumpAndSettle();
    }

    Future<void> tap(WidgetTester t, Finder what) async {
      await show(t, what);
      await t.tap(what);
      await t.pumpAndSettle();
    }

    Future<void> shoot(WidgetTester t, String name) async {
      await precacheShownImages(t);
      expect(t.takeException(), isNull);
      await t.runAsync(() async {
        final boundary = t.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    Finder key(String k) => find.byKey(ValueKey(k));

    testWidgets('a new Linux PC, from the choice to the end', (t) async {
      final machine = FakeSetupMachine();
      await open(t, machine);
      await tap(t, find.text('Inizia'));
      await shoot(t, '1-scelta');

      await tap(t, key('setup.pick.n8n'));
      await shoot(t, '2-altri-servizi');
      await tap(t, key('setup.installChosen'));
      await shoot(t, '3-conferma');

      machine.onInstall = (plan, report, cancel) async {
        switch (plan.service) {
          case SetupService.ollama:
            return null;
          case SetupService.voice:
            report(SetupStep.download, 0.64);
            await cancel.whenAsked;
            throw const SetupFailure(
              'Non raggiungo huggingface.co: controlla Internet e riprova. '
              'Riparto da dove ero arrivato.',
            );
          case _:
            return SetupNote.dockerLogin;
        }
      };
      await tap(t, key('setup.confirm'));
      await show(t, find.text('Ollama'));
      await shoot(t, '4-installazione');

      await tap(t, key('setup.cancel.voice'));
      await shoot(t, '5-errore-e-riprova');
      await show(t, key('setup.start.n8n'));
      await shoot(t, '6-ultimo-passo');
    });

    testWidgets('the brain and the voice steps', (t) async {
      await open(t, FakeSetupMachine());
      await tap(t, find.text('Inizia'));
      await tap(t, find.text('Avanti'));
      await shoot(t, '7-cervello');
      await tap(t, find.text('Avanti'));
      await shoot(t, '8-voce');
    });

    testWidgets('a Mac with 128 GB', (t) async {
      final machine = FakeSetupMachine(
        known: const SetupFacts(
          os: HostOs.macos,
          arm: true,
          gpu: SetupGpu.apple,
          ramBytes: 128 << 30,
          hasXcodeTools: true,
        ),
      )..onInstall = (_, _, _) async => SetupNote.comfyDesktop;
      await open(t, machine);
      await tap(t, find.text('Inizia'));
      await tap(t, key('setup.pick.ollama'));
      await tap(t, key('setup.pick.voice'));
      await tap(t, key('setup.pick.comfyui'));
      await tap(t, key('setup.installChosen'));
      await tap(t, key('setup.confirm'));
      await show(t, find.text('n8n'));
      await shoot(t, '9-mac');
    });

    testWidgets('Windows without winget, small window, English', (t) async {
      await open(
        t,
        FakeSetupMachine(known: const SetupFacts(os: HostOs.windows)),
        size: const Size(800, 600),
        locale: const Locale('en'),
      );
      await tap(t, find.text('Begin'));
      await shoot(t, '10-windows-inglese');
    });
  }, skip: dir == null ? 'SETUP_PNG=<folder>' : false);
}
