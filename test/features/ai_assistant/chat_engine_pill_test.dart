import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_engine_pill.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/loaded_model_provider.dart';
import 'package:brainiac_plus/features/settings/providers/model_namer_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_model_logo.dart';
import 'chat_send_harness.dart' show SeedSettings;

/// Qwen's server holding [path], on any machine.
class _Probe extends EngineProbe {
  _Probe(this.path);
  String? path;

  @override
  Future<QwenProps?> readQwenProps() async => QwenProps(modelPath: path);
}

const _qwen = ExtendedAppSettings(aiBackendPreset: 'llamacpp');
String _path(QwenModel m) => '/home/x/ai/models/${m.ggufFile}';

/// The header's pill: who answers, by the model's true name. It took the
/// place of the title's model name and of the row of engine dots.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    required ExtendedAppSettings settings,
    ({bool primary, bool? fallback})? status,
    String? served,
    EngineProbe? probe,
    double? width,
  }) async {
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => SeedSettings(settings)),
        activeBackendUrlProvider.overrideWith((ref) => served),
        engineProbeProvider.overrideWithValue(probe ?? _Probe(null)),
        backendStatusProvider.overrideWith(
          (ref) async => status ?? await Future.any(<Future<Never>>[]),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                if (width == null)
                  const Flexible(child: ChatEnginePill())
                else
                  SizedBox(width: width, child: const ChatEnginePill()),
              ],
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    return container;
  }

  Color dot(WidgetTester tester) {
    final box = tester.widget<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('chat.engine.dot')),
        matching: find.byType(Container),
      ),
    );
    return (box.decoration! as BoxDecoration).color!;
  }

  testWidgets('names the file Qwen holds, not the alias it answers with', (
    tester,
  ) async {
    await pump(
      tester,
      settings: _qwen,
      status: (primary: true, fallback: false),
      probe: _Probe(_path(QwenModel.qwen4)),
    );
    expect(find.text('Qwen4-35B-A3B'), findsOneWidget);
    expect(find.textContaining(LocalAiPresets.llamacppModel), findsNothing);
    expect(findModelLogo(ModelMaker.qwen, size: 14), findsOneWidget);
    expect(dot(tester), HudTheme.ok);
  });

  testWidgets('another file loaded: the name follows at the next round', (
    tester,
  ) async {
    final probe = _Probe(_path(QwenModel.qwen4));
    final container = await pump(
      tester,
      settings: _qwen,
      status: (primary: true, fallback: false),
      probe: probe,
    );
    probe.path = _path(QwenModel.normale);
    container.invalidate(backendStatusProvider);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('Qwen3.8-27B'), findsOneWidget);
  });

  testWidgets('a file the app does not know: the engine, never the alias', (
    tester,
  ) async {
    await pump(
      tester,
      settings: _qwen,
      status: (primary: true, fallback: false),
      probe: _Probe('/tmp/altro.gguf'),
    );
    expect(find.text('Qwen (llama.cpp)'), findsOneWidget);
    expect(find.textContaining('3.8'), findsNothing);
  });

  testWidgets('Qwen off: the model its next start loads, and a red dot', (
    tester,
  ) async {
    await pump(
      tester,
      settings: _qwen.copyWith(qwenModel: 'qwen4'),
      status: (primary: false, fallback: false),
    );
    expect(find.text('Qwen4-35B-A3B'), findsOneWidget);
    expect(dot(tester), HudTheme.danger);
  });

  testWidgets('the reserve answers: its model, in amber, and it says so', (
    tester,
  ) async {
    await pump(
      tester,
      settings: _qwen.copyWith(aiFallbackModel: 'gemma3:12b'),
      status: (primary: false, fallback: true),
    );
    expect(find.text('gemma3:12b · riserva'), findsOneWidget);
    expect(findModelLogo(ModelMaker.google, size: 14), findsOneWidget);
    expect(dot(tester), HudTheme.amber);
  });

  testWidgets('the menu says engine, address, reserve and the way to the '
      'settings; a reserve switched off is not «spento»', (tester) async {
    await pump(
      tester,
      settings: _qwen.copyWith(aiFailoverEnabled: false),
      status: (primary: true, fallback: null),
      probe: _Probe(_path(QwenModel.qwen4)),
    );
    await tester.tap(find.byKey(const ValueKey('chat.engine')));
    await tester.pumpAndSettle();
    expect(
      find.text('Qwen (llama.cpp) · ${LocalAiPresets.llamacppBaseUrl}'),
      findsOneWidget,
    );
    expect(find.text('acceso'), findsOneWidget);
    expect(find.text('motore di riserva disattivato'), findsOneWidget);
    expect(find.text('spento'), findsNothing);
    expect(find.text('Impostazioni del motore'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long name shortens in a narrow header', (tester) async {
    await pump(
      tester,
      settings: _qwen,
      status: (primary: true, fallback: false),
      probe: _Probe(_path(QwenModel.turbo)),
      width: 140,
    );
    expect(tester.takeException(), isNull);
  });

  test('the namer changes only Qwen\'s alias', () async {
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => SeedSettings(_qwen)),
        engineProbeProvider.overrideWithValue(_Probe(_path(QwenModel.qwen4))),
        backendStatusProvider.overrideWith(
          (ref) async => (primary: true, fallback: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(loadedQwenModelProvider, (_, _) {});
    await container.read(loadedQwenModelProvider.future);
    final name = container.read(modelNamerProvider);
    expect(
      name(LocalAiPresets.llamacppBaseUrl, LocalAiPresets.llamacppModel),
      'Qwen4-35B-A3B',
    );
    expect(name(LocalAiPresets.ollamaBaseUrl, 'gemma3:12b'), 'gemma3:12b');
  });
}
