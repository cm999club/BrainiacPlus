// La testata e il riquadro di scrittura della chat disegnati in PNG, per
// guardare ciò che i test affermano: larga, media, stretta, menu aperti.
//
//   mkdir -p /abs/cartella && CHAT_BARS_PNG=/abs/cartella \
//     flutter test test/features/ai_assistant/chat_bars_png_test.dart
//
// Senza CHAT_BARS_PNG il gruppo si salta. I dati sono inventati.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/voice_capture_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/voice/voice_key.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

Future<void> _loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(entry['family']! as String);
    for (final font in (entry['fonts']! as List).cast<Map>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
  const system = {
    'monospace': '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    'Roboto': '/usr/share/fonts/truetype/ubuntu/Ubuntu-R.ttf',
  };
  for (final MapEntry(:key, :value) in system.entries) {
    final file = File(value);
    if (!file.existsSync()) continue;
    await (FontLoader(key)
          ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync()))))
        .load();
  }
}

/// Qwen acceso con Qwen4 dentro, qualunque sia la macchina che disegna.
class _Qwen4Probe extends EngineProbe {
  @override
  Future<QwenProps?> readQwenProps() async =>
      QwenProps(modelPath: '/models/${QwenModel.qwen4.ggufFile}');
}

/// La rete che la figura vuole mostrare.
class _Internet extends InternetStatusNotifier {
  _Internet(this.first);
  final InternetStatus first;

  @override
  InternetStatus build() => first;

  void now(InternetStatus status) => state = status;
}

/// Un microfono finto che ascolta e basta.
class _OpenMic extends VoiceInputService {
  _OpenMic() : super(home: '/fake');

  @override
  VoiceTooling detect() => const VoiceTooling(recorder: '/r', handy: '/h');

  @override
  Future<MicDiagnosis> diagnose() async => const MicDiagnosis(
    health: MicHealth.ok,
    sources: [AudioSource(id: 'mic', label: 'Microfono', isMonitor: false)],
  );

  @override
  Future<bool> startRecording({String? deviceId}) async => true;

  @override
  Future<String?> stopAndTranscribe({String language = 'it'}) async =>
      'Aggiungi una pagina con gli orari di apertura';
}

void main() {
  final dir = Platform.environment['CHAT_BARS_PNG'];

  group('chat bars PNG', skip: dir == null, () {
    setUpAll(_loadFonts);
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> shoot(
      WidgetTester tester,
      String name, {
      required double width,
      double height = 560,
      String? text,
      String? tap,
      Duration? listening,
      bool closesAlone = false,
      InternetStatus internet = InternetStatus.online,
      InternetStatus? thenInternet,
    }) async {
      tester.view.physicalSize = Size(width * 2, height * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final mic = _OpenMic();
      final h = ChatHarness.create(
        extra: [
          extendedSettingsProvider.overrideWith(
            (ref) => SeedSettings(
              const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
            ),
          ),
          voiceInputServiceProvider.overrideWithValue(mic),
          internetStatusProvider.overrideWith(() => _Internet(internet)),
          engineProbeProvider.overrideWithValue(_Qwen4Probe()),
          backendStatusProvider.overrideWith(
            (ref) async => (primary: true, fallback: false),
          ),
          jarvisPresenceProvider.overrideWithValue(
            const JarvisPresence(
              mood: JarvisMood.idle,
              line: 'Pronto · Qwen (llama.cpp) online',
              queued: 0,
              running: 0,
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: UncontrolledProviderScope(
            container: h.container,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              home: Builder(
                builder: (_) {
                  const page = Scaffold(
                    backgroundColor: Neon.deep,
                    body: AiChatPanel(lockScope: true),
                  );
                  return closesAlone ? const VoiceKeyHost(child: page) : page;
                },
              ),
            ),
          ),
        ),
      );
      // The menu brings images of its own: decoded again after the tap.
      Future<void> decodeImages() async {
        await tester.runAsync(() async {
          for (final e in find.byType(Image).evaluate()) {
            await precacheImage((e.widget as Image).image, e);
          }
        });
        await tester.pump(const Duration(milliseconds: 100));
      }

      await decodeImages();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      if (text != null) {
        await tester.enterText(find.byType(TextField), text);
        await tester.pump(const Duration(milliseconds: 200));
      }
      if (tap != null) {
        await tester.tap(find.byKey(ValueKey(tap)));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      if (listening != null) {
        // Come lo avvia Ctrl+M: non dal pulsante del microfono.
        await h.container
            .read(voiceCaptureProvider.notifier)
            .toggle(toComposer: false);
        await tester.pump();
        for (var i = 0; i < listening.inSeconds; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }
      if (closesAlone) {
        mic.onCaptureEnded!(VoiceCaptureEnd.limit);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      if (thenInternet != null) {
        (h.container.read(internetStatusProvider.notifier) as _Internet).now(
          thenInternet,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.takeException(), isNull);
      await decodeImages();
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tearDownPanel(tester, h);
    }

    for (final (name, width) in [('media', 610.0), ('stretta', 380.0)]) {
      testWidgets(
        'la rete cade, $name',
        (t) => shoot(
          t,
          'rete-cade-$name',
          width: width,
          thenInternet: InternetStatus.offline,
        ),
      );
    }
    testWidgets(
      'senza rete',
      (t) => shoot(
        t,
        'rete-assente',
        width: 610,
        internet: InternetStatus.offline,
      ),
    );
    testWidgets('media', (t) => shoot(t, 'media-610', width: 610));
    testWidgets('larga', (t) => shoot(t, 'larga-1180', width: 1180));
    testWidgets('stretta', (t) => shoot(t, 'stretta-380', width: 380));
    testWidgets(
      'in ascolto da Ctrl+M',
      (t) => shoot(
        t,
        'in-ascolto',
        width: 760,
        listening: const Duration(seconds: 12),
      ),
    );
    testWidgets(
      'il microfono si chiude da solo',
      (t) => shoot(
        t,
        'microfono-chiuso',
        width: 760,
        listening: const Duration(seconds: 2),
        closesAlone: true,
      ),
    );
    testWidgets('bassa', (t) => shoot(t, 'bassa-900', width: 900, height: 420));
    testWidgets(
      'menu del motore',
      (t) => shoot(t, 'menu-motore', width: 610, tap: 'chat.engine'),
    );
    testWidgets(
      'menu di Invia',
      (t) => shoot(
        t,
        'menu-invia',
        width: 610,
        text: 'Sistema i test che falliscono',
        tap: 'chat.send.menu',
      ),
    );
  });
}
