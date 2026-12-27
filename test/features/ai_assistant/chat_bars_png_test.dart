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

import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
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
    }) async {
      tester.view.physicalSize = Size(width * 2, height * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final h = ChatHarness.create(
        extra: [
          extendedSettingsProvider.overrideWith(
            (ref) => SeedSettings(
              const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
            ),
          ),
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
              home: const Scaffold(
                backgroundColor: Neon.deep,
                body: AiChatPanel(lockScope: true),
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

    testWidgets('media', (t) => shoot(t, 'media-610', width: 610));
    testWidgets('larga', (t) => shoot(t, 'larga-1180', width: 1180));
    testWidgets('stretta', (t) => shoot(t, 'stretta-380', width: 380));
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
