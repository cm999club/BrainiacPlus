// Pictures of the Motore page's engines (spec 2026-12-28-engines-two-steps):
//
//   mkdir -p /abs/folder && ENGINES_PNG=/abs/folder flutter test \
//     test/features/settings/widgets/ai/engine_deck/engines_png_test.dart
//
// Without ENGINES_PNG they are skipped. Made-up machine, real widgets.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_background.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../dashboard/dashboard_png.dart';
import '../engine_test_harness.dart';
import '../../../../../support/find_tooltip.dart';

const _qwenFile = '/home/tester/ai/models/Qwen3.8-27B-UD-Q4_K_XL.gguf';

OllamaInstalledModel _model(
  String name,
  double gb,
  String size, {
  String quantization = 'Q4_K_M',
}) => OllamaInstalledModel(
  name: name,
  sizeBytes: (gb * 1e9).round(),
  parameterSize: size,
  quantization: quantization,
  capabilities: const ['completion'],
);

final _models = [
  _model('qwen3:8b', 5.2, '8.2B'),
  _model('gemma3:12b', 8.1, '12.2B'),
  _model('mistral-small3.2:24b', 15.2, '24.0B'),
  _model('llama3.2:3b', 2.0, '3.2B'),
  _model('deepseek-r1:14b', 9.0, '14.8B'),
  _model('phi4:14b', 9.1, '14.7B'),
  _model('gpt-oss:20b', 13.8, '20.9B', quantization: 'MXFP4'),
];

EngineLive _live({bool ollama = false, bool ds4 = false, bool qwen = false}) =>
    EngineLive(
      up: {
        LocalAiBackend.ollama: ollama,
        LocalAiBackend.ds4: ds4,
        LocalAiBackend.llamacpp: qwen,
      },
    );

void main() {
  final dir = Platform.environment['ENGINES_PNG'];
  setUpAll(() async {
    if (dir != null) await loadDashboardPngFonts();
  });

  void png(
    String name, {
    required ExtendedAppSettings settings,
    required EngineLive live,
    String? qwenLoaded,
    double width = 1280,
    double height = 1500,
    bool dark = true,
    bool scripts = true,
    TargetPlatform platform = TargetPlatform.linux,
    Future<void> Function(WidgetTester t)? prepare,
  }) {
    testWidgets(name, skip: dir == null, (t) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        const frame = ValueKey('engines.png');
        final page = Padding(
          padding: const EdgeInsets.all(20),
          child: EngineDeck(onShowOllamaModels: () {}),
        );
        await pumpEnginePart(
          t,
          RepaintBoundary(
            key: frame,
            // As the settings paint it: the night, or the light gradient.
            child: dark
                ? HudBackground(child: page)
                : DecoratedBox(
                    decoration: AppTheme.backgroundGradient(false),
                    child: page,
                  ),
          ),
          settings: settings,
          live: live,
          qwenLoaded: qwenLoaded,
          ollamaModels: _models,
          scripts: scripts,
          size: Size(width, height),
          dark: dark,
        );
        Future<void> settle() async {
          for (var i = 0; i < 8; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await t.pump(const Duration(milliseconds: 100));
          }
        }

        await settle();
        if (prepare != null) {
          await prepare(t);
          await settle();
        }
        expect(t.takeException(), isNull);
        await t.runAsync(() async {
          final image = await t
              .renderObject<RenderRepaintBoundary>(find.byKey(frame))
              .toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  const qwen = ExtendedAppSettings(
    aiBackendPreset: 'llamacpp',
    ollamaModelName: 'qwen3:8b',
  );
  const ollama = ExtendedAppSettings(
    aiBackendPreset: 'ollama',
    ollamaModelName: 'gemma3:12b',
  );
  Future<void> Function(WidgetTester) tap(String key) =>
      (t) => t.tap(find.byKey(ValueKey(key)));

  final up = _live(ollama: true, qwen: true);
  png('1_qwen_acceso', settings: qwen, live: up, qwenLoaded: _qwenFile);
  png(
    '2_qwen_dettagli',
    settings: qwen,
    live: up,
    qwenLoaded: _qwenFile,
    height: 1700,
    prepare: (t) => t.tap(findTooltip('Dettagli di Qwen3.8-27B Turbo')),
  );
  png('3_modello_ollama', settings: ollama, live: _live(ollama: true));
  png('4_tutto_spento', settings: qwen, live: _live());
  png(
    '5_ds4',
    settings: qwen,
    live: up,
    qwenLoaded: _qwenFile,
    prepare: tap('engine-tile-ds4'),
  );
  png(
    '6_personalizzato',
    settings: qwen,
    live: up,
    qwenLoaded: _qwenFile,
    prepare: tap('engine-tile-custom'),
  );
  png(
    '7_stretto',
    settings: qwen,
    live: up,
    qwenLoaded: _qwenFile,
    width: 560,
    height: 2400,
  );
  png(
    '8_tema_chiaro',
    settings: qwen,
    live: up,
    qwenLoaded: _qwenFile,
    dark: false,
  );
  for (final (name, platform) in [
    ('mac', TargetPlatform.macOS),
    ('windows', TargetPlatform.windows),
  ]) {
    png(
      '9_${name}_ollama',
      settings: ollama,
      live: _live(ollama: true),
      scripts: false,
      platform: platform,
    );
    png(
      '9_${name}_personalizzato',
      settings: ollama,
      live: _live(ollama: true),
      scripts: false,
      platform: platform,
      prepare: tap('engine-tile-custom'),
    );
  }
}
