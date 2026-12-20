import 'dart:async';

import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/capability_chip.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ollama_model_shop.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ollama_models_section.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../support/engine_control_fakes.dart';
import '../../../../support/find_model_logo.dart';
import '../../../../support/find_tooltip.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

const _gb = 1024 * 1024 * 1024;

const _qwen3 = OllamaInstalledModel(
  name: 'qwen3:32b',
  sizeBytes: 20201253829,
  family: 'qwen3',
  parameterSize: '32.8B',
  quantization: 'Q4_K_M',
  capabilities: ['completion', 'tools', 'thinking'],
  contextLength: 40960,
);
const _coder = OllamaInstalledModel(
  name: 'qwen2.5-coder:32b-instruct-q4_K_M',
  sizeBytes: 19851349898,
  family: 'qwen2',
  parameterSize: '32.8B',
  quantization: 'Q4_K_M',
  capabilities: ['completion', 'tools', 'insert'],
  contextLength: 32768,
);
const _alias = OllamaInstalledModel(
  name: 'claude-3-5-sonnet-latest:latest',
  sizeBytes: 19851349898,
  family: 'qwen2',
  parameterSize: '32.8B',
  quantization: 'Q4_K_M',
  parentModel: 'qwen2.5-coder:32b-instruct-q4_K_M',
  capabilities: ['completion', 'tools', 'insert'],
  contextLength: 32768,
);

/// Records what the section asked Ollama to do.
class _FakeAdmin extends OllamaAdmin {
  final calls = <String>[];
  _FakeAdmin()
    : super(
        getJson: (_) async => null,
        postJson: (_, _) async => null,
        deleteJson: (_, _) async => false,
      );
  @override
  Future<bool> load(String model) async {
    calls.add('load $model');
    return true;
  }

  @override
  Future<bool> unload(String model) async {
    calls.add('unload $model');
    return true;
  }

  @override
  Future<bool> delete(String model) async {
    calls.add('delete $model');
    return true;
  }
}

Future<(ProviderContainer, _FakeAdmin)> _pump(
  WidgetTester tester, {
  ExtendedAppSettings settings = const ExtendedAppSettings(
    aiBackendPreset: 'llamacpp',
    aiFallbackModel: 'qwen3:32b',
  ),
  List<OllamaInstalledModel>? models = const [_qwen3, _coder, _alias],
  EngineLive live = const EngineLive(
    up: {LocalAiBackend.ollama: true, LocalAiBackend.llamacpp: false},
  ),
  String? qwenModelPath,
  EngineVision? chatVision,
  // `ollama.service`: absent by default, the machine where Ollama is still
  // to install; null: it has not answered.
  OllamaUnit? unit = OllamaUnit.missing,
  // The engines' probe never answers.
  bool liveNever = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(900, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final admin = _FakeAdmin();
  final container = ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
      ollamaInventoryProvider.overrideWith((ref) async => models),
      ollamaAdminProvider.overrideWithValue(admin),
      enginesLiveProvider.overrideWith(
        (ref) =>
            liveNever ? Completer<EngineLive>().future : Future.value(live),
      ),
      // No systemctl: the unit of Ollama as the test says.
      ...engineMachineFakes(unit: unit),
      // The shop under the rows offers nothing: no machine is rated.
      recommendedModelsProvider.overrideWith((ref) async => const []),
      allRatedModelsProvider.overrideWith((ref) async => const []),
      if (chatVision != null)
        chatEngineVisionProvider.overrideWith((ref) async => chatVision),
      // Qwen's `/props` names [qwenModelPath]; no real server is asked.
      engineProbeProvider.overrideWithValue(
        EngineProbe(
          getJson: (url) async => url.path == '/props' && qwenModelPath != null
              ? {'model_path': qwenModelPath}
              : null,
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: OllamaModelsSection()),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return (container, admin);
}

Finder _row(String name) => find.byKey(ValueKey('ollama-model-$name'));

Finder _in(String name, Finder f) =>
    find.descendant(of: _row(name), matching: f);

void main() {
  group('ollamaModelRoles', () {
    test('chat only when Ollama answers the chat; reserve, images, agents', () {
      const s = ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        ollamaModelName: 'qwen3:32b',
        aiFallbackModel: 'qwen3:32b',
        ollamaVisionModel: 'qwen3:32b',
        agentModelOverrides: {
          'code_review': AgentModelOverride(
            backendId: 'ollama',
            model: 'qwen3:32b',
          ),
        },
      );
      final roles = ollamaModelRoles('qwen3:32b', s, {
        'code_review': 'Revisore',
      });
      expect(roles, ['Riserva', 'Immagini', 'Agente Revisore']);
      expect(
        ollamaModelRoles(
          'qwen3:32b',
          s.copyWith(aiBackendPreset: 'ollama'),
          const {},
        ),
        contains('Chat'),
      );
    });

    test('«Immagini» only while the images go to the reader', () {
      const s = ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        ollamaVisionModel: 'qwen3:32b',
      );
      expect(ollamaModelRoles('qwen3:32b', s, const {}), ['Immagini']);
      expect(
        ollamaModelRoles('qwen3:32b', s, const {}, imagesToReader: false),
        isEmpty,
      );
    });

    test('a reserve that is off is no role', () {
      const s = ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        aiFallbackModel: 'qwen3:32b',
        aiFailoverEnabled: false,
      );
      expect(ollamaModelRoles('qwen3:32b', s, const {}), isEmpty);
    });
  });

  testWidgets('the chosen reader the chat model stands in for: no '
      '«Immagini», kept from deletion in its own words', (tester) async {
    await _pump(
      tester,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        ollamaVisionModel: 'qwen3:32b',
      ),
      chatVision: const EngineVision(true, VisionEvidence.llamaProps),
    );
    await tester.pump();
    expect(_in('qwen3:32b', find.textContaining('Immagini')), findsNothing);
    expect(
      findTooltip(
        'Scelto per leggere le immagini: cambialo prima di eliminarlo',
      ),
      findsOneWidget,
    );
  });

  testWidgets('each model says what it is, what it can do and what it is '
      'for, with the total on disk', (tester) async {
    await _pump(tester);
    expect(find.textContaining('3 modelli · 55,8 GB su disco'), findsOneWidget);
    expect(
      _in(
        'qwen3:32b',
        find.text('qwen3 · 32,8B · Q4_K_M · contesto 40k · denso · 18,8 GB'),
      ),
      findsOneWidget,
    );
    expect(_in('qwen3:32b', find.text('Riserva')), findsOneWidget);
    expect(_in('qwen3:32b', find.text('ragionamento')), findsOneWidget);
    expect(_in('qwen3:32b', find.text('strumenti')), findsOneWidget);
  });

  // The chips of what a model can do are CapabilityChip, the chip «Leggere
  // le immagini» uses for the chat engine: «immagini» here and «Legge
  // immagini» there are the same mark.
  testWidgets('what a model can do: «immagini», «strumenti», «ragionamento» '
      'chips', (tester) async {
    await _pump(
      tester,
      models: const [
        _qwen3,
        OllamaInstalledModel(
          name: 'gemma4:12b',
          sizeBytes: 8021618941,
          family: 'gemma4',
          parameterSize: '12B',
          quantization: 'Q4_K_M',
          capabilities: ['completion', 'vision', 'tools'],
          contextLength: 131072,
        ),
      ],
    );
    Finder chip(String model, String text) => _in(
      model,
      find.byWidgetPredicate((w) => w is CapabilityChip && w.text == text),
    );
    expect(chip('gemma4:12b', 'immagini'), findsOneWidget);
    expect(chip('gemma4:12b', 'strumenti'), findsOneWidget);
    expect(chip('qwen3:32b', 'ragionamento'), findsOneWidget);
    expect(chip('qwen3:32b', 'strumenti'), findsOneWidget);
    expect(chip('qwen3:32b', 'immagini'), findsNothing);
    final images = tester.widget<CapabilityChip>(
      chip('gemma4:12b', 'immagini'),
    );
    expect(images.color, Colors.white70);
  });

  testWidgets('an alias named like a cloud model says it is not that model', (
    tester,
  ) async {
    await _pump(tester);
    expect(
      _in(
        'claude-3-5-sonnet-latest:latest',
        find.textContaining(
          'Copia rinominata di qwen2.5-coder:32b-instruct-q4_K_M',
        ),
      ),
      findsOneWidget,
    );
    expect(
      _in(
        'claude-3-5-sonnet-latest:latest',
        find.textContaining('non è il modello del cloud'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('«Usa come riserva» sets the reserve engine and model', (
    tester,
  ) async {
    final (container, _) = await _pump(tester);
    await tester.tap(
      _in('qwen2.5-coder:32b-instruct-q4_K_M', find.text('Usa per…')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Riserva').last);
    await tester.pumpAndSettle();
    final s = container.read(extendedSettingsProvider);
    expect(s.aiFallbackModel, 'qwen2.5-coder:32b-instruct-q4_K_M');
    expect(s.aiFallbackBackend, 'ollama');
    expect(s.aiFailoverEnabled, isTrue);
  });

  testWidgets('a model that cannot read images is not offered for images', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(_in('qwen3:32b', find.text('Usa per…')));
    await tester.pumpAndSettle();
    final item = tester.widget<PopupMenuItem<OllamaModelUse>>(
      find.byWidgetPredicate(
        (w) =>
            w is PopupMenuItem<OllamaModelUse> &&
            w.value == OllamaModelUse.images,
      ),
    );
    expect(item.enabled, isFalse);
  });

  testWidgets('load and unload go to Ollama', (tester) async {
    final (_, admin) = await _pump(
      tester,
      models: [
        _qwen3,
        const OllamaInstalledModel(
          name: 'qwen2.5-coder:32b-instruct-q4_K_M',
          sizeBytes: 19851349898,
          loadedVramBytes: 20 * _gb,
        ),
      ],
    );
    expect(
      _in(
        'qwen2.5-coder:32b-instruct-q4_K_M',
        find.textContaining('In memoria'),
      ),
      findsOneWidget,
    );
    await tester.tap(_in('qwen3:32b', find.text('Carica')));
    await tester.pump();
    await tester.tap(
      _in(
        'qwen2.5-coder:32b-instruct-q4_K_M',
        find.text('Togli dalla memoria'),
      ),
    );
    await tester.pump();
    expect(admin.calls, [
      'load qwen3:32b',
      'unload qwen2.5-coder:32b-instruct-q4_K_M',
    ]);
  });

  testWidgets('with Qwen on the GPU, loading says it would spill to the CPU '
      'and is not offered', (tester) async {
    await _pump(
      tester,
      live: const EngineLive(
        up: {LocalAiBackend.ollama: true, LocalAiBackend.llamacpp: true},
      ),
    );
    expect(_in('qwen3:32b', find.text('Carica')), findsNothing);
    expect(find.textContaining('girerebbe in parte sulla CPU'), findsOneWidget);
  });

  testWidgets('beside Qwen, the warning says what the GGUF Qwen holds takes', (
    tester,
  ) async {
    await _pump(
      tester,
      live: const EngineLive(
        up: {LocalAiBackend.ollama: true, LocalAiBackend.llamacpp: true},
      ),
      qwenModelPath:
          '/h/ai/models/llamacpp/qwen3.8-27b-abliterated/'
          'Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf',
    );
    await tester.pump();
    expect(
      find.textContaining('Qwen tiene ~26,8 GB della GPU'),
      findsOneWidget,
    );
  });

  testWidgets('a model in use cannot be deleted; another asks first', (
    tester,
  ) async {
    final (_, admin) = await _pump(tester);
    final inUse = tester.widget<IconButton>(
      _in('qwen3:32b', find.byType(IconButton)),
    );
    expect(inUse.onPressed, isNull);

    await tester.tap(
      _in('qwen2.5-coder:32b-instruct-q4_K_M', find.byType(IconButton)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Libera 18,5 GB'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Elimina'));
    await tester.pumpAndSettle();
    expect(admin.calls, ['delete qwen2.5-coder:32b-instruct-q4_K_M']);
  });

  group('Ollama stopped or missing', () {
    const down = EngineLive(
      up: {LocalAiBackend.ollama: false, LocalAiBackend.llamacpp: false},
    );

    testWidgets('«Modelli di Ollama», service stopped: said, and never '
        '«ollama serve»', (t) async {
      await _pump(t, models: null, live: down, unit: OllamaUnit.present);
      expect(
        find.text(
          'Ollama è fermo: i suoi modelli si vedono quando è acceso. Si avvia '
          'con «Avvia Ollama» nella card di Ollama.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('ollama serve'), findsNothing);
    });

    testWidgets('«Modelli di Ollama», no service and no answer: points to the '
        'installation', (t) async {
      await _pump(t, models: null, live: down, unit: OllamaUnit.missing);
      expect(
        find.text(
          'Ollama non risponde: non posso vedere i suoi modelli. Installalo da '
          '«Installazione di Ollama».',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('ollama serve'), findsNothing);
    });

    testWidgets('«Modelli di Ollama», the service masked: how to unmask it', (
      t,
    ) async {
      await _pump(t, models: null, live: down, unit: OllamaUnit.masked);
      expect(find.text(OllamaServiceControl.maskedNote), findsOneWidget);
    });

    testWidgets('«Modelli di Ollama», Ollama up and its list not read yet: it '
        'says it reads them', (t) async {
      await _pump(t, models: null);
      expect(find.text('Leggo i modelli di Ollama…'), findsOneWidget);
    });

    testWidgets('a list read before Ollama stopped does not contradict the '
        'cards', (t) async {
      await _pump(t, live: down, unit: OllamaUnit.present);
      expect(_row('qwen3:32b'), findsNothing);
      expect(find.textContaining('Ollama è fermo'), findsOneWidget);
    });

    testWidgets('Ollama down and its unit not answered yet: it says it '
        'reads', (t) async {
      await _pump(t, models: null, live: down, unit: null);
      expect(find.text('Leggo i modelli di Ollama…'), findsOneWidget);
    });

    testWidgets('the engines\' probe not answered yet: it says it reads', (
      t,
    ) async {
      await _pump(t, models: null, liveNever: true);
      expect(find.text('Leggo i modelli di Ollama…'), findsOneWidget);
    });
  });

  group('the shop sits under the list, whatever Ollama\'s state', () {
    testWidgets('under the rows', (t) async {
      await _pump(t);
      expect(find.byType(OllamaModelShop), findsOneWidget);
      expect(
        t.getTopLeft(find.byType(OllamaModelShop)).dy,
        greaterThan(
          t.getBottomLeft(_row('claude-3-5-sonnet-latest:latest')).dy,
        ),
      );
    });

    testWidgets('under the note of an Ollama with no model', (t) async {
      await _pump(t, models: const []);
      expect(find.text('Ollama non ha modelli installati.'), findsOneWidget);
      expect(find.byType(OllamaModelShop), findsOneWidget);
    });

    testWidgets('under the note of an Ollama that is down', (t) async {
      await _pump(
        t,
        models: null,
        live: const EngineLive(
          up: {LocalAiBackend.ollama: false, LocalAiBackend.llamacpp: false},
        ),
        unit: OllamaUnit.present,
      );
      expect(find.textContaining('Ollama è fermo'), findsOneWidget);
      expect(find.byType(OllamaModelShop), findsOneWidget);
    });
  });

  group('i loghi dei modelli', () {
    testWidgets("each card shows its model's logo; a cloud name has none", (
      tester,
    ) async {
      await _pump(tester);
      Finder card(String n) => find.byKey(ValueKey('ollama-model-$n'));
      for (final n in ['qwen3:32b', 'qwen2.5-coder:32b-instruct-q4_K_M']) {
        expect(
          find.descendant(
            of: card(n),
            matching: findModelLogo(ModelMaker.qwen, size: 20),
          ),
          findsOneWidget,
          reason: n,
        );
      }
      // A local model renamed after a cloud one: the warning stays, and no
      // cloud logo says otherwise.
      expect(
        find.descendant(
          of: card('claude-3-5-sonnet-latest:latest'),
          matching: find.byType(ModelLogo),
        ),
        findsNothing,
      );
      expect(
        find.textContaining('Nonostante il nome, non è il modello del cloud'),
        findsOneWidget,
      );
    });
  });
}
