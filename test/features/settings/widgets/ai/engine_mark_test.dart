import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/widgets/logo_tile.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_mark.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../support/find_model_logo.dart';
import '../../../../support/find_service_mark.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }

  void put(ExtendedAppSettings s) => state = s;
}

Future<void> _pump(
  WidgetTester t,
  EngineMark mark, {
  String qwenModel = 'normale',
  List<Override> extra = const [],
}) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(ExtendedAppSettings(qwenModel: qwenModel)),
        ),
        // Qwen is down: no GGUF held, so the saved choice decides.
        qwenHeldModelProvider.overrideWith((ref) async => null),
        ...extra,
      ],
      child: MaterialApp(
        home: Scaffold(body: Center(child: mark)),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // L'utente ha scelto (2026-11-20, pomeriggio) che dove c'è solo il motore
  // si veda il logo ufficiale del suo servizio, non quello del modello che
  // fa girare; Qwen tiene il suo.
  testWidgets('Ollama shows its llama, whatever model it runs', (t) async {
    await _pump(t, const EngineMark(engine: LocalAiBackend.ollama));
    final seed =
        ProviderScope.containerOf(
              t.element(find.byType(EngineMark)),
            ).read(extendedSettingsProvider.notifier)
            as _Seed;
    seed.put(const ExtendedAppSettings(ollamaModelName: 'gemma3:12b'));
    await t.pumpAndSettle();
    expect(findServiceMark([ServiceLogo.ollama], size: 16), findsOneWidget);
    expect(find.byType(ModelLogo), findsNothing);
  });

  testWidgets("DS4 shows DwarfStar's symbol, not DeepSeek's whale", (t) async {
    await _pump(t, const EngineMark(engine: LocalAiBackend.ds4, size: 24));
    expect(findServiceMark([ServiceLogo.dwarfStar], size: 24), findsOneWidget);
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(findModelLogo(ModelMaker.deepseek), findsNothing);
  });

  testWidgets('Personalizzato shows Claude, ChatGPT and Google as one mark', (
    t,
  ) async {
    await _pump(
      t,
      const EngineMark(engine: LocalAiBackend.custom, size: 24, gap: 8),
    );
    expect(
      findServiceMark([
        ServiceLogo.claude,
        ServiceLogo.chatGpt,
        ServiceLogo.google,
      ], size: 24),
      findsOneWidget,
    );
    expect(find.byType(LogoTile), findsNWidgets(3));
    // Three tiles of 24, each 14,88 after the one before, and the gap.
    final size = t.getSize(find.byType(EngineMark));
    expect(size.width, moreOrLessEquals(61.76));
    expect(size.height, moreOrLessEquals(24));
  });

  testWidgets("Qwen's badge follows the GGUF chosen in the menu", (t) async {
    await _pump(
      t,
      const EngineMark(engine: LocalAiBackend.llamacpp, size: 24),
      qwenModel: 'abliterated',
    );
    expect(
      findModelLogo(ModelMaker.qwen, badge: ModelMaker.huihui, size: 24),
      findsOneWidget,
    );

    final seed =
        ProviderScope.containerOf(
              t.element(find.byType(EngineMark)),
            ).read(extendedSettingsProvider.notifier)
            as _Seed;
    seed.put(const ExtendedAppSettings(qwenModel: 'turbo'));
    await t.pumpAndSettle();
    expect(
      findModelLogo(ModelMaker.qwen, badge: ModelMaker.davidau, size: 24),
      findsOneWidget,
    );

    seed.put(const ExtendedAppSettings(qwenModel: 'normale'));
    await t.pumpAndSettle();
    expect(findModelLogo(ModelMaker.qwen, size: 24), findsOneWidget);
    expect(t.widget<ModelLogo>(find.byType(ModelLogo)).badge, isNull);
  });

  testWidgets("a small Qwen mark never reads Qwen's state (no probe)", (
    t,
  ) async {
    await _pump(
      t,
      const EngineMark(engine: LocalAiBackend.llamacpp, size: 16),
      extra: [
        qwenSpecsModelProvider.overrideWith(
          (ref) => throw StateError('a 16 px mark read the GGUF'),
        ),
      ],
    );
    expect(t.takeException(), isNull);
    expect(findModelLogo(ModelMaker.qwen, size: 16), findsOneWidget);
  });

  testWidgets("no engine but Qwen reads Qwen's state, even at 24 px", (
    t,
  ) async {
    for (final engine in [
      LocalAiBackend.ollama,
      LocalAiBackend.ds4,
      LocalAiBackend.custom,
    ]) {
      await _pump(
        t,
        EngineMark(engine: engine, size: 24),
        extra: [
          qwenSpecsModelProvider.overrideWith(
            (ref) => throw StateError('${engine.name} read the GGUF'),
          ),
        ],
      );
      expect(t.takeException(), isNull, reason: engine.name);
      // A fresh scope for the next engine.
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('widthOf is the width drawn', (t) async {
    for (final engine in LocalAiBackend.values) {
      for (final size in [16.0, 20.0, 24.0, 40.0]) {
        await _pump(t, EngineMark(engine: engine, size: size));
        expect(
          t.getSize(find.byType(EngineMark)).width,
          moreOrLessEquals(EngineMark.widthOf(engine, size: size)),
          reason: '${engine.name} at $size px',
        );
        await t.pumpWidget(const SizedBox());
      }
    }
  });
}
