import 'dart:convert';

import 'package:brainiac_plus/core/model_params/backend_caps.dart'
    show kReservedExtraKeys;
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/param_probe.dart';
import 'package:brainiac_plus/core/model_params/rejection.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart'
    show ParamGroup, mapRequestForEngine;
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTaskRunningProvider;
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/param_probe_provider.dart';
import 'package:brainiac_plus/features/settings/providers/params_rejected_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/engine_advanced.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/model_params_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/model_params_text.dart'
    show profileDescription;
import 'package:brainiac_plus/features/settings/widgets/settings_switch_row.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/param_controls.dart'
    show CopyBlock;
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/param_probe_panel.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/profile_editor.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/request_preview.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/profile_summary.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';
import '../../support/find_model_logo.dart';

const _n = ' ';

class _Storage extends ExtendedSettingsStorage {
  /// What was written to the settings file, in order.
  static final List<ExtendedAppSettings> saved = [];

  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async => saved.add(settings);
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_Storage()) {
    state = seed;
  }
}

/// Qwen answering, at 50 tok/s on average.
const EngineLive _qwenAt50 = EngineLive(
  up: {LocalAiBackend.llamacpp: true},
  qwen: InferenceTelemetry(
    predictedTokensTotal: 1000,
    predictedSecondsTotal: 20,
  ),
);

/// Nothing measured: the reference speeds speak.
const EngineLive _noLive = EngineLive(up: {});

ExtendedAppSettings _on(String preset, {ModelProfiles? profiles}) =>
    ExtendedAppSettings(
      aiBackendPreset: preset,
      modelProfiles: profiles ?? ModelProfiles.defaults,
    );

Widget _app(ExtendedAppSettings settings, EngineLive live, {Key? key}) =>
    ProviderScope(
      key: key,
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
        enginesLiveProvider.overrideWith((ref) async => live),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                ProfileSummary(),
                SizedBox(height: 16),
                ProfileEditor(),
              ],
            ),
          ),
        ),
      ),
    );

Future<void> _pump(
  WidgetTester tester, {
  ExtendedAppSettings? settings,
  EngineLive live = _qwenAt50,
  double width = 900,
}) async {
  tester.view.physicalSize = Size(width, 7000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  _Storage.saved.clear();
  await tester.pumpWidget(_app(settings ?? _on('llamacpp'), live));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ProfileEditor)));

ModelProfiles _profiles(WidgetTester tester) =>
    _container(tester).read(extendedSettingsProvider).modelProfiles;

ModelProfile _profile(WidgetTester tester, ModelProfileId id) =>
    _profiles(tester).profileFor(id);

Finder _key(String k) => find.byKey(Key(k));

String _text(WidgetTester tester, String key) =>
    (tester.widget(_key(key)) as Text).data!;

Future<void> _open(WidgetTester tester, ModelProfileId id) async {
  await tester.tap(_key('params-row-${id.name}'));
  await tester.pump();
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(_key(key), text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pump();
}

Finder _choice(String id, String label) =>
    find.descendant(of: _key(id), matching: find.text(label));

void main() {
  group('the summary: how each use answers', () {
    testWidgets('five rows, each with engine, reasoning, total and duration', (
      tester,
    ) async {
      await _pump(tester);
      for (final id in ModelProfileId.values) {
        expect(_key('params-row-${id.name}'), findsOneWidget);
      }
      for (final label in [
        'Chat',
        'Agente',
        'Sfondo e team',
        'Ricerca',
        'Strumenti rapidi',
      ]) {
        expect(
          find.descendant(
            of: _key('params-summary'),
            matching: find.text(label),
          ),
          findsOneWidget,
          reason: label,
        );
      }

      expect(
        _text(tester, 'params-row-chat-engine'),
        'Qwen (llama.cpp) · qwen3.8-27b',
      );
      final chat = _text(tester, 'params-row-chat-detail');
      expect(chat, contains('ragiona (fino a 8${_n}192)'));
      expect(chat, contains('fino a 16${_n}384 token ≈${_n}5${_n}min'));
      expect(chat, contains('nessun tempo massimo'));

      final research = _text(tester, 'params-row-research-detail');
      expect(research, contains('ragionamento spento'));
      expect(research, contains('600 / 400 / 3${_n}000 token'));
      expect(research, contains('ricerca entro 15${_n}min'));

      expect(
        _text(tester, 'params-row-quick-detail'),
        contains('tempo massimo 90${_n}s'),
      );
      // «Sfondo e team» answers per agent, not on one engine.
      expect(
        _text(tester, 'params-row-background-engine'),
        contains('per agente'),
      );
      // At 50 tok/s nothing is a long wait.
      for (final id in ModelProfileId.values) {
        expect(_key('params-row-${id.name}-warning'), findsNothing);
      }
    });

    testWidgets('on DS4 the agent is a long wait and says so', (tester) async {
      await _pump(tester, settings: _on('ds4'), live: _noLive);
      expect(
        _text(tester, 'params-row-agent-engine'),
        contains('DwarfStar (DS4)'),
      );
      expect(
        _text(tester, 'params-row-agent-detail'),
        contains('≈${_n}1${_n}h${_n}54${_n}min'),
      );
      // DS4 can not close the reasoning at a number: no ceiling promised.
      expect(_text(tester, 'params-row-agent-detail'), startsWith('ragiona ·'));
      expect(_key('params-row-agent-warning'), findsOneWidget);
      expect(_key('params-row-chat-warning'), findsOneWidget);
    });

    testWidgets('the speed Qwen reports beats the reference', (tester) async {
      await _pump(
        tester,
        live: const EngineLive(
          up: {LocalAiBackend.llamacpp: true},
          qwen: InferenceTelemetry(
            predictedTokensTotal: 2000,
            predictedSecondsTotal: 20,
          ),
        ),
      );
      // 100 tok/s: 16 384 tokens are under three minutes.
      expect(
        _text(tester, 'params-row-chat-detail'),
        contains('fino a 16${_n}384 token ≈${_n}3${_n}min'),
      );
    });

    testWidgets('Ollama has no measured speed: tokens only', (tester) async {
      await _pump(tester, settings: _on('ollama'), live: _noLive);
      final chat = _text(tester, 'params-row-chat-detail');
      expect(chat, contains('fino a 16${_n}384 token'));
      expect(chat, isNot(contains('≈')));
      expect(_text(tester, 'params-row-chat-engine'), startsWith('Ollama'));
    });

    testWidgets('no limit says the context, and ⚠ over half an hour', (
      tester,
    ) async {
      await _pump(
        tester,
        settings: _on(
          'ds4',
          profiles: ModelProfiles.defaults.withProfile(
            ModelProfileId.chat,
            ModelProfiles.defaults
                .profileFor(ModelProfileId.chat)
                .withoutLimits(),
          ),
        ),
        live: _noLive,
      );
      expect(
        _text(tester, 'params-row-chat-detail'),
        contains(
          'fino al contesto (~100${_n}000) ≈${_n}11${_n}h${_n}34${_n}min',
        ),
      );
      expect(_key('params-row-chat-warning'), findsOneWidget);
    });

    // Nothing measured yet: Qwen's reference is the measured speed of its
    // GGUF, the middle of its range (59,5 tok/s normal, 53 abliterated, 39
    // Turbo). The whole context of 65 536 tokens takes about 18, 21 and 28
    // minutes.
    for (final (gguf, minutes) in [
      ('normale', 18),
      ('abliterated', 21),
      ('turbo', 28),
    ]) {
      testWidgets("with nothing measured, Qwen's estimate is its GGUF's: "
          '$gguf', (tester) async {
        await _pump(
          tester,
          settings: ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            qwenModel: gguf,
            modelProfiles: ModelProfiles.defaults.withProfile(
              ModelProfileId.chat,
              ModelProfiles.defaults
                  .profileFor(ModelProfileId.chat)
                  .withoutLimits(),
            ),
          ),
          live: _noLive,
        );
        expect(
          _text(tester, 'params-row-chat-detail'),
          contains('fino al contesto (~65${_n}000) ≈$_n$minutes${_n}min'),
        );
      });
    }

    testWidgets('a row opens the editor on that profile', (tester) async {
      await _pump(tester);
      expect(
        find.descendant(
          of: _key('params-editor'),
          matching: find.textContaining('Le risposte che leggi nella chat'),
        ),
        findsOneWidget,
      );
      await _open(tester, ModelProfileId.research);
      expect(
        find.descendant(
          of: _key('params-editor'),
          matching: find.textContaining('Approfondisci: le domande'),
        ),
        findsOneWidget,
      );
      expect(
        _container(tester).read(selectedModelProfileProvider),
        ModelProfileId.research,
      );
    });

    // The editor had a segmented choice of its own: a second picker for the
    // choice the summary rows above it make, clipped mid-word («Strumenti
    // rapic») at a large text size in the page's readable column.
    testWidgets('the editor has no picker of its own: the summary rows '
        'choose', (tester) async {
      await _pump(tester);
      expect(_key('profile-choice'), findsNothing);
      expect(find.byType(SegmentedButton<ModelProfileId>), findsNothing);
      // The editor still names the profile it is open on, by what it is for.
      await _open(tester, ModelProfileId.quick);
      expect(
        find.descendant(
          of: _key('params-editor'),
          matching: find.text(profileDescription(ModelProfileId.quick)),
        ),
        findsOneWidget,
      );
    });

    testWidgets('every profile opens without an error', (tester) async {
      await _pump(tester);
      for (final id in ModelProfileId.values) {
        await _open(tester, id);
        expect(tester.takeException(), isNull, reason: id.name);
        expect(_key('params-editor'), findsOneWidget);
      }
    });
  });

  group('the layout follows the width', () {
    testWidgets('narrow: one column, the calls under the reasoning', (
      tester,
    ) async {
      await _pump(tester);
      final reasoning = tester.getTopLeft(_key('thinking'));
      final calls = tester.getTopLeft(_key('answer-chatReply-field'));
      expect(calls.dy, greaterThan(reasoning.dy));
      expect(calls.dx, lessThan(reasoning.dx + 200));
    });

    testWidgets('wide: the calls stand beside the rest, not under it', (
      tester,
    ) async {
      await _pump(tester, width: 1400);
      final reasoning = tester.getTopLeft(_key('thinking'));
      final calls = tester.getTopLeft(_key('answer-chatReply-field'));
      expect(calls.dx, greaterThan(reasoning.dx + 500));
      // Both columns start at the same height: next to each other.
      expect(
        (tester.getTopLeft(find.text('Chiamate')).dy -
                tester.getTopLeft(find.text('Ragionamento').first).dy)
            .abs(),
        lessThan(2),
      );
    });
  });

  group('Ricerca: reasoning off, on purpose', () {
    testWidgets('off shows the measurement and no space to reason; on '
        'reveals it', (tester) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.research);
      expect(
        find.textContaining(
          'Spento di proposito: il 20/10 su Qwen il ragionamento si mangiava '
          'tutti i 600 token delle domande e ogni nota',
        ),
        findsOneWidget,
      );
      expect(find.text('Spazio per ragionare'), findsNothing);
      expect(_key('thinking-space-field'), findsNothing);

      await tester.tap(_choice('thinking', 'Acceso'));
      await tester.pump();
      expect(
        _profile(tester, ModelProfileId.research).thinking,
        ThinkingMode.on,
      );
      expect(find.text('Spazio per ragionare'), findsOneWidget);
      expect(_key('thinking-space-field'), findsOneWidget);
      // The measurement stays where it is: it is the reason for the default.
      expect(find.textContaining('Spento di proposito'), findsOneWidget);
    });

    testWidgets('a row that reasons by itself also asks for the space', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.research);
      expect(find.text('Spazio per ragionare'), findsNothing);
      await tester.tap(_key('call-thinking-researchCompose'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Acceso').last);
      await tester.pumpAndSettle();
      expect(
        _profile(
          tester,
          ModelProfileId.research,
        ).calls[ModelUse.researchCompose]!.thinking,
        ThinkingMode.on,
      );
      expect(find.text('Spazio per ragionare'), findsOneWidget);
    });

    testWidgets('on DS4 a small total says the reasoning can take it all (W1) '
        'and the ceiling can not hold (W7)', (tester) async {
      await _pump(tester, settings: _on('ds4'), live: _noLive);
      await _open(tester, ModelProfileId.research);
      await tester.tap(_choice('thinking', 'Acceso'));
      await tester.pump();

      // With the space it has, 4 096, the totals are above the line of W1.
      expect(_key('warning-W1'), findsNothing);
      expect(_key('warning-W7'), findsOneWidget);

      await _type(tester, 'thinking-space-field', '256');
      expect(
        _profile(tester, ModelProfileId.research).thinkingTokens,
        const TokenLimit.limited(256),
      );
      expect(_key('warning-W1'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('warning-W1'),
          matching: find.textContaining(
            'Su DS4 il ragionamento può prendersi tutto',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('on Qwen the reasoning has its ceiling: no W1', (tester) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.research);
      await tester.tap(_choice('thinking', 'Acceso'));
      await tester.pump();
      await _type(tester, 'thinking-space-field', '256');
      expect(_key('warning-W1'), findsNothing);
    });

    testWidgets('the ceiling of the whole research is a field of this profile '
        'only', (tester) async {
      await _pump(tester);
      expect(_key('research-ceiling-900'), findsNothing);
      await _open(tester, ModelProfileId.research);
      expect(find.text('Tempo massimo per tutta la ricerca'), findsOneWidget);
      await _tap(tester, 'research-ceiling-1800');
      expect(
        _profile(tester, ModelProfileId.research).researchCeiling,
        const Duration(minutes: 30),
      );
      expect(
        _text(tester, 'params-row-research-detail'),
        contains('ricerca entro 30${_n}min'),
      );
    });
  });

  group('no limit', () {
    testWidgets('«Nessun limite» on a reply writes TokenLimit.unlimited', (
      tester,
    ) async {
      await _pump(tester);
      await _tap(tester, 'answer-chatReply-unlimited');
      expect(
        _profile(
          tester,
          ModelProfileId.chat,
        ).calls[ModelUse.chatReply]!.answerTokens,
        TokenLimit.unlimited,
      );
      // And the line under the call says what that means on the engines.
      expect(
        _text(tester, 'total-chatReply'),
        startsWith('Nessun limite: si ferma al contesto del motore'),
      );
      // A total with no limit: the summary says the context.
      expect(
        _text(tester, 'params-row-chat-detail'),
        contains('fino al contesto'),
      );
    });

    testWidgets('W2: Ollama as the reserve does not stop by itself', (
      tester,
    ) async {
      await _pump(tester);
      expect(_key('warning-W2'), findsNothing);
      await _tap(tester, 'answer-chatReply-unlimited');
      await _tap(tester, 'thinking-space-unlimited');
      expect(_key('warning-W2'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('warning-W2'),
          matching: find.textContaining('Ollama non si ferma da solo'),
        ),
        findsOneWidget,
      );
      // A time limit takes it away.
      await _tap(tester, 'time-limit-1800');
      expect(_key('warning-W2'), findsNothing);
    });

    testWidgets('W3: no limit, no time and no guard holds the GPU', (
      tester,
    ) async {
      await _pump(tester);
      await _tap(tester, 'answer-chatReply-unlimited');
      await _tap(tester, 'thinking-space-unlimited');
      expect(_key('warning-W3'), findsNothing);
      await tester.ensureVisible(_key('stop-on-repetition'));
      await tester.tap(_key('stop-on-repetition'));
      await tester.pump();
      expect(_profile(tester, ModelProfileId.chat).stopOnRepetition, isFalse);
      expect(_key('warning-W3'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('warning-W3'),
          matching: find.textContaining('un modello in loop tiene la GPU'),
        ),
        findsOneWidget,
      );
      await _tap(tester, 'time-limit-300');
      expect(_key('warning-W3'), findsNothing);
    });

    testWidgets('W4: a length above the context of the engine that answers', (
      tester,
    ) async {
      await _pump(tester);
      expect(_key('warning-W4-chatReply'), findsNothing);
      await _type(tester, 'answer-chatReply-field', '70000');
      expect(_key('warning-W4-chatReply'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('warning-W4-chatReply'),
          matching: find.textContaining('vale il contesto'),
        ),
        findsOneWidget,
      );
    });
  });

  group('«Senza limiti» and «Ripristina»', () {
    testWidgets('«Senza limiti» takes every length off and proposes the time '
        'of the profile', (tester) async {
      await _pump(tester);
      expect(_key('time-suggest'), findsNothing);
      await _tap(tester, 'profile-unlimited');
      final chat = _profile(tester, ModelProfileId.chat);
      expect(
        chat.calls[ModelUse.chatReply]!.answerTokens,
        TokenLimit.unlimited,
      );
      expect(chat.thinkingTokens, TokenLimit.unlimited);
      expect(chat.timeLimit, isNull, reason: 'it does not choose for you');
      expect(
        find.descendant(
          of: _key('time-suggest'),
          matching: find.textContaining(
            'Senza un tempo massimo, su Ollama una risposta in loop che '
            'cambia parole non si ferma mai. Metto 30${_n}min?',
          ),
        ),
        findsOneWidget,
      );

      await _tap(tester, 'time-suggest-yes');
      expect(
        _profile(tester, ModelProfileId.chat).timeLimit,
        const Duration(minutes: 30),
      );
      expect(_key('time-suggest'), findsNothing);
    });

    testWidgets('«Nessun tempo» keeps no time limit and closes the question', (
      tester,
    ) async {
      await _pump(tester);
      await _tap(tester, 'profile-unlimited');
      await _tap(tester, 'time-suggest-no');
      expect(_profile(tester, ModelProfileId.chat).timeLimit, isNull);
      expect(_key('time-suggest'), findsNothing);
    });

    testWidgets('the time proposed is that of each profile', (tester) async {
      await _pump(tester);
      for (final (id, text) in [
        (ModelProfileId.agent, 'Metto 30${_n}min?'),
        (ModelProfileId.background, 'Metto 1${_n}h?'),
        (ModelProfileId.research, 'Metto 10${_n}min?'),
      ]) {
        await _open(tester, id);
        await _tap(tester, 'profile-unlimited');
        expect(
          find.descendant(
            of: _key('time-suggest'),
            matching: find.textContaining(text),
          ),
          findsOneWidget,
          reason: id.name,
        );
        await _tap(tester, 'time-suggest-no');
      }
    });

    testWidgets(
      'the question does not come back once a time is picked by hand',
      (tester) async {
        await _pump(tester);
        await _tap(tester, 'profile-unlimited');
        expect(_key('time-suggest'), findsOneWidget);
        await _tap(tester, 'time-limit-300');
        expect(_key('time-suggest'), findsNothing);
        await _tap(tester, 'time-limit-none');
        expect(_key('time-suggest'), findsNothing);
      },
    );

    testWidgets('nor when the person goes to another profile and back', (
      tester,
    ) async {
      await _pump(tester);
      await _tap(tester, 'profile-unlimited');
      expect(_key('time-suggest'), findsOneWidget);
      await _open(tester, ModelProfileId.agent);
      expect(_key('time-suggest'), findsNothing);
      await _open(tester, ModelProfileId.chat);
      expect(_key('time-suggest'), findsNothing);
    });

    testWidgets('a profile that already has a time is not asked', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.quick);
      await _tap(tester, 'profile-unlimited');
      expect(_key('time-suggest'), findsNothing);
    });

    testWidgets('«Ripristina» puts the defaults back at once, and «Annulla» '
        'takes it back', (tester) async {
      await _pump(tester);
      await _tap(tester, 'profile-unlimited');
      await _tap(tester, 'time-suggest-yes');
      final changed = _profile(tester, ModelProfileId.chat);
      expect(changed.timeLimit, isNotNull);

      await _tap(tester, 'profile-reset');
      final back = _profile(tester, ModelProfileId.chat);
      expect(
        jsonEncode(back.toJson()),
        jsonEncode(
          ModelProfiles.defaults.profileFor(ModelProfileId.chat).toJson(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Profilo Chat ripristinato'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text('Annulla'),
        ),
      );
      await tester.pump();
      expect(
        jsonEncode(_profile(tester, ModelProfileId.chat).toJson()),
        jsonEncode(changed.toJson()),
      );
    });

    testWidgets('the way back still works when the editor is gone (the '
        'message outlives it)', (tester) async {
      tester.view.physicalSize = const Size(900, 7000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final show = ValueNotifier(true);
      addTearDown(show.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            extendedSettingsProvider.overrideWith(
              (ref) => _Seed(_on('llamacpp')),
            ),
            enginesLiveProvider.overrideWith((ref) async => _qwenAt50),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: show,
                builder: (_, v, _) => SingleChildScrollView(
                  child: Column(children: [if (v) const ProfileEditor()]),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await _tap(tester, 'time-limit-300');
      final changed = _profile(tester, ModelProfileId.chat);
      await _tap(tester, 'profile-reset');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold)),
      );
      show.value = false;
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ProfileEditor), findsNothing);
      expect(find.text('Profilo Chat ripristinato'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text('Annulla'),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        jsonEncode(
          container
              .read(extendedSettingsProvider)
              .modelProfiles
              .profileFor(ModelProfileId.chat)
              .toJson(),
        ),
        jsonEncode(changed.toJson()),
      );
    });

    testWidgets('«Ripristina» touches that profile only', (tester) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.quick);
      await _tap(tester, 'profile-unlimited');
      await _open(tester, ModelProfileId.chat);
      final quick = _profile(tester, ModelProfileId.quick);
      await _tap(tester, 'profile-reset');
      expect(_profile(tester, ModelProfileId.quick), same(quick));
    });
  });

  group('«Preciso» and «Creativo»', () {
    testWidgets('fill the fields once, and the fields are yours after', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.research);
      await _tap(tester, 'preset-precise');
      var research = _profile(tester, ModelProfileId.research);
      for (final row in research.calls.values) {
        expect(row.temperature, 0.2);
      }
      expect(research.topP, 0.9);
      expect(research.presencePenalty, 0);
      expect(research.frequencyPenalty, 0);

      // The fields are the person's now: one changed does not change back.
      await _type(tester, 'temp-researchNote-field', '0,5');
      research = _profile(tester, ModelProfileId.research);
      expect(research.calls[ModelUse.researchNote]!.temperature, 0.5);
      expect(research.calls[ModelUse.researchQuestions]!.temperature, 0.2);

      await _tap(tester, 'preset-creative');
      research = _profile(tester, ModelProfileId.research);
      for (final row in research.calls.values) {
        expect(row.temperature, 0.9);
      }
      expect(research.topP, 0.95);
      expect(research.presencePenalty, 0.3);
    });

    testWidgets(
      'a quick start has its «Annulla», and leaves the lengths alone',
      (tester) async {
        await _pump(tester);
        final before = _profile(tester, ModelProfileId.chat);
        await _tap(tester, 'preset-creative');
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('Creativo applicato'), findsOneWidget);
        final after = _profile(tester, ModelProfileId.chat);
        expect(
          after.calls[ModelUse.chatReply]!.answerTokens,
          before.calls[ModelUse.chatReply]!.answerTokens,
        );

        await tester.tap(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text('Annulla'),
          ),
        );
        await tester.pump();
        expect(
          jsonEncode(_profile(tester, ModelProfileId.chat).toJson()),
          jsonEncode(before.toJson()),
        );
      },
    );
  });

  group('what the engines do with each field', () {
    testWidgets('every field of the table has its dots', (tester) async {
      await _pump(tester);
      for (final field in [
        'thinking',
        'effort',
        'thinkingTokens',
        'answerTokens',
        'temperature',
        'timeLimit',
      ]) {
        expect(_key('dots-$field'), findsOneWidget, reason: field);
      }
    });

    testWidgets('a field the active engine ignores is dimmed and still '
        'editable', (tester) async {
      await _pump(tester, settings: _on('ollama'), live: _noLive);
      expect(_key('dimmed-thinkingTokens'), findsOneWidget);
      expect(
        tester.widget<Opacity>(_key('dimmed-thinkingTokens')).opacity,
        0.55,
      );
      expect(
        find.textContaining('Il motore attivo (Ollama) lo ignora'),
        findsWidgets,
      );
      await _type(tester, 'thinking-space-field', '4000');
      expect(
        _profile(tester, ModelProfileId.chat).thinkingTokens,
        const TokenLimit.limited(4000),
      );
    });

    testWidgets('on Qwen nothing in the editor is dimmed', (tester) async {
      await _pump(tester);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Opacity &&
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('dimmed-'),
        ),
        findsNothing,
      );
      expect(find.textContaining('lo ignora'), findsNothing);
    });

    testWidgets('DS4 ignores the intensity of the reasoning', (tester) async {
      await _pump(tester, settings: _on('ds4'), live: _noLive);
      expect(_key('dimmed-effort'), findsOneWidget);
      expect(
        find.textContaining('Il motore attivo (DS4) lo ignora'),
        findsWidgets,
      );
    });
  });

  group('ranges', () {
    testWidgets('the stepper of a reply stops at 64', (tester) async {
      await _pump(tester);
      await _type(tester, 'answer-chatReply-field', '10');
      expect(
        _profile(
          tester,
          ModelProfileId.chat,
        ).calls[ModelUse.chatReply]!.answerTokens,
        const TokenLimit.limited(64),
      );
      // Halving at the floor does nothing more.
      expect(
        tester.widget<IconButton>(_key('answer-chatReply-halve')).onPressed,
        isNull,
      );
    });

    testWidgets('the space to reason stops at 256', (tester) async {
      await _pump(tester);
      await _type(tester, 'thinking-space-field', '100');
      expect(
        _profile(tester, ModelProfileId.chat).thinkingTokens,
        const TokenLimit.limited(256),
      );
    });

    testWidgets('at most four stop words', (tester) async {
      await _pump(tester);
      await tester.tap(find.text('Campionamento'));
      await tester.pumpAndSettle();
      for (final w in ['a', 'b', 'c', 'd']) {
        await _type(tester, 'stop-input', w);
        await _tap(tester, 'stop-add');
      }
      expect(_profile(tester, ModelProfileId.chat).stop, ['a', 'b', 'c', 'd']);
      await _type(tester, 'stop-input', 'e');
      await _tap(tester, 'stop-add');
      expect(_profile(tester, ModelProfileId.chat).stop, ['a', 'b', 'c', 'd']);
      expect(find.text('Al massimo 4 parole di stop.'), findsOneWidget);
    });

    testWidgets('a stop word has at most 32 characters', (tester) async {
      await _pump(tester);
      await tester.tap(find.text('Campionamento'));
      await tester.pumpAndSettle();
      await _type(tester, 'stop-input', 'x' * 33);
      await _tap(tester, 'stop-add');
      expect(_profile(tester, ModelProfileId.chat).stop, isEmpty);
      expect(find.text('Al massimo 32 caratteri.'), findsOneWidget);
    });

    testWidgets('a stop word can be taken off', (tester) async {
      await _pump(
        tester,
        settings: _on(
          'llamacpp',
          profiles: ModelProfiles.defaults.withProfile(
            ModelProfileId.chat,
            ModelProfiles.defaults
                .profileFor(ModelProfileId.chat)
                .copyWith(stop: const ['###', 'FINE']),
          ),
        ),
      );
      await tester.tap(find.text('Campionamento'));
      await tester.pumpAndSettle();
      await tester.tap(findTooltip('Togli «###»'));
      await tester.pump();
      expect(_profile(tester, ModelProfileId.chat).stop, ['FINE']);
    });

    testWidgets('the chat remembers between 2 and 50 messages', (tester) async {
      await _pump(tester);
      expect(find.text('Messaggi ricordati'), findsOneWidget);
      await _type(tester, 'history-field', '99');
      expect(_profile(tester, ModelProfileId.chat).historyMessages, 50);
      await _type(tester, 'history-field', '1');
      expect(_profile(tester, ModelProfileId.chat).historyMessages, 2);
      await _open(tester, ModelProfileId.agent);
      expect(find.text('Messaggi ricordati'), findsNothing);
    });

    testWidgets('the seed is a number, or «Casuale»', (tester) async {
      await _pump(tester);
      await tester.tap(find.text('Campionamento'));
      await tester.pumpAndSettle();
      await _type(tester, 'seed-field', '42');
      expect(_profile(tester, ModelProfileId.chat).seed, 42);
      await _tap(tester, 'seed-random');
      expect(_profile(tester, ModelProfileId.chat).seed, isNull);
    });
  });

  group('sampling: the fields of a call and of a profile', () {
    testWidgets('a temperature is a number, or the server\'s', (tester) async {
      await _pump(tester);
      await _type(tester, 'temp-chatReply-field', '1,2');
      expect(
        _profile(
          tester,
          ModelProfileId.chat,
        ).calls[ModelUse.chatReply]!.temperature,
        1.2,
      );
      await _tap(tester, 'temp-chatReply-default');
      expect(
        _profile(
          tester,
          ModelProfileId.chat,
        ).calls[ModelUse.chatReply]!.temperature,
        isNull,
      );
    });

    testWidgets('top-p and the penalties live in «Campionamento»', (
      tester,
    ) async {
      await _pump(tester);
      expect(_key('top-p-field'), findsNothing);
      await tester.tap(find.text('Campionamento'));
      await tester.pumpAndSettle();
      await _type(tester, 'top-p-field', '0,9');
      await _type(tester, 'presence-field', '0,5');
      await _type(tester, 'frequency-field', '-0,5');
      final chat = _profile(tester, ModelProfileId.chat);
      expect(chat.topP, 0.9);
      expect(chat.presencePenalty, 0.5);
      expect(chat.frequencyPenalty, -0.5);
    });

    testWidgets('each reply of a profile with several has its own reasoning', (
      tester,
    ) async {
      await _pump(tester);
      expect(_key('call-thinking-chatReply'), findsNothing);
      await _open(tester, ModelProfileId.background);
      for (final use in [
        ModelUse.backgroundStep,
        ModelUse.teamPlanner,
        ModelUse.teamSynthesis,
      ]) {
        expect(_key('call-thinking-${use.name}'), findsOneWidget);
        expect(_key('answer-${use.name}-field'), findsOneWidget);
        expect(_key('total-${use.name}'), findsOneWidget);
      }
    });

    testWidgets('the intensity is not offered when the reasoning is off', (
      tester,
    ) async {
      await _pump(tester);
      expect(_key('effort'), findsOneWidget);
      await tester.tap(_choice('thinking', 'Spento'));
      await tester.pump();
      expect(_key('effort'), findsNothing);
      expect(_key('thinking-space-field'), findsNothing);
    });

    testWidgets('the intensity is Predefinita, Bassa, Media or Alta, never '
        'more', (tester) async {
      await _pump(tester);
      for (final label in ['Predefinita', 'Bassa', 'Media', 'Alta']) {
        expect(_choice('effort', label), findsOneWidget, reason: label);
      }
      await tester.tap(_choice('effort', 'Media'));
      await tester.pump();
      expect(
        _profile(tester, ModelProfileId.chat).effort,
        ReasoningEffort.medium,
      );
      await tester.tap(_choice('effort', 'Predefinita'));
      await tester.pump();
      expect(_profile(tester, ModelProfileId.chat).effort, isNull);
    });
  });

  group('time and protections', () {
    testWidgets('a time limit writes seconds on the profile', (tester) async {
      await _pump(tester);
      await _tap(tester, 'time-limit-300');
      expect(
        _profile(tester, ModelProfileId.chat).timeLimit,
        const Duration(minutes: 5),
      );
      await _tap(tester, 'time-limit-none');
      expect(_profile(tester, ModelProfileId.chat).timeLimit, isNull);
    });

    testWidgets('the time limit says what the live check found on Qwen: the '
        'server waits for a newline, the app always stops the reply', (
      tester,
    ) async {
      await _pump(tester);
      expect(
        find.textContaining('solo dopo un a-capo'),
        findsOneWidget,
        reason: 'llama-server counts t_max_predict_ms only past a newline',
      );
      expect(
        find.textContaining('server, che libera subito la GPU'),
        findsNothing,
      );
      expect(
        find.textContaining('è l\'app a fermare la risposta'),
        findsOneWidget,
      );
    });

    testWidgets('«Fermati se si ripete» is a switch on the profile', (
      tester,
    ) async {
      await _pump(tester);
      expect(
        find.textContaining('l\'app interrompe la risposta e te lo dice'),
        findsOneWidget,
      );
      await tester.ensureVisible(_key('stop-on-repetition'));
      await tester.tap(_key('stop-on-repetition'));
      await tester.pump();
      expect(_profile(tester, ModelProfileId.chat).stopOnRepetition, isFalse);
    });

    testWidgets('the foot says when a change counts', (tester) async {
      await _pump(tester);
      expect(
        find.text(
          'Valgono dalla prossima chiamata al modello; gli strumenti dal '
          'prossimo compito.',
        ),
        findsOneWidget,
      );
    });
  });

  group('the tools of an agent', () {
    AgentTools tools(WidgetTester tester, ModelProfileId id) =>
        _profile(tester, id).tools!;

    Finder switchRow(String key) =>
        find.descendant(of: _key(key), matching: find.byType(Switch));

    bool isOn(WidgetTester tester, String key) =>
        tester.widget<Switch>(switchRow(key)).value;

    Future<void> flip(WidgetTester tester, String key) async {
      await tester.ensureVisible(_key(key));
      await tester.tap(_key(key));
      await tester.pump();
    }

    /// Everything the block says, as one string.
    String said(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(
        find.descendant(of: _key('agent-tools'), matching: find.byType(Text)),
      ))
        if (t.data != null) t.data!,
    ].join('\n');

    testWidgets('only Agente and Sfondo e team have them', (tester) async {
      await _pump(tester);
      expect(_key('agent-tools'), findsNothing);
      for (final id in [ModelProfileId.agent, ModelProfileId.background]) {
        await _open(tester, id);
        expect(_key('agent-tools'), findsOneWidget, reason: id.name);
      }
      for (final id in [ModelProfileId.research, ModelProfileId.quick]) {
        await _open(tester, id);
        expect(_key('agent-tools'), findsNothing, reason: id.name);
      }
    });

    testWidgets('the planner reads the map is a switch of Sfondo e team only', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.agent);
      expect(_key('tools-planner'), findsNothing);
      await _open(tester, ModelProfileId.background);
      expect(_key('tools-planner'), findsOneWidget);
      expect(isOn(tester, 'tools-planner'), isTrue);
      await flip(tester, 'tools-planner');
      expect(tools(tester, ModelProfileId.background).plannerMap, isFalse);
      // The same switch of the other profile is untouched.
      expect(tools(tester, ModelProfileId.agent).plannerMap, isTrue);
    });

    testWidgets('the switches start where the defaults are: the map and the '
        'tool on (C6), the API notes off', (tester) async {
      await _pump(tester);
      for (final id in [ModelProfileId.agent, ModelProfileId.background]) {
        await _open(tester, id);
        expect(isOn(tester, 'tools-native'), isTrue, reason: id.name);
        expect(isOn(tester, 'tools-brief'), isTrue, reason: id.name);
        expect(isOn(tester, 'tools-tool'), isTrue, reason: id.name);
        expect(isOn(tester, 'tools-api'), isFalse, reason: id.name);
      }
    });

    testWidgets('native tool calls and the API notes are switches', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.agent);
      await flip(tester, 'tools-native');
      expect(tools(tester, ModelProfileId.agent).nativeToolCalls, isFalse);
      await flip(tester, 'tools-api');
      expect(tools(tester, ModelProfileId.agent).codeMapApi, isTrue);
      // The other profile is not touched.
      expect(tools(tester, ModelProfileId.background).nativeToolCalls, isTrue);
    });

    testWidgets('the code_map switch is disabled without the map', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.agent);
      // On with the map, by default; the map off takes its switch.
      expect(
        tester.widget<SettingsSwitchRow>(_key('tools-tool')).onChanged,
        isNotNull,
      );
      expect(find.textContaining('Serve la mappa nel contesto'), findsNothing);
      await flip(tester, 'tools-brief');
      expect(
        tester.widget<SettingsSwitchRow>(_key('tools-tool')).onChanged,
        isNull,
      );
      expect(
        find.textContaining('Serve la mappa nel contesto'),
        findsOneWidget,
      );
      // A tap on it does nothing.
      await tester.ensureVisible(_key('tools-tool'));
      await tester.tap(_key('tools-tool'), warnIfMissed: false);
      await tester.pump();
      expect(tools(tester, ModelProfileId.agent).codeMapTool, isFalse);

      await flip(tester, 'tools-brief');
      expect(tools(tester, ModelProfileId.agent).codeMapBrief, isTrue);
      expect(
        tester.widget<SettingsSwitchRow>(_key('tools-tool')).onChanged,
        isNotNull,
      );
      // The tool went off with the map and does not come back by itself.
      expect(tools(tester, ModelProfileId.agent).codeMapTool, isFalse);
      await flip(tester, 'tools-tool');
      expect(tools(tester, ModelProfileId.agent).codeMapTool, isTrue);
    });

    testWidgets('switching the map off switches the tool off with it', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.agent);
      expect(tools(tester, ModelProfileId.agent).codeMapTool, isTrue);
      await flip(tester, 'tools-brief');
      final t = tools(tester, ModelProfileId.agent);
      expect(t.codeMapBrief, isFalse);
      expect(t.codeMapTool, isFalse);
      expect(isOn(tester, 'tools-tool'), isFalse);
    });

    testWidgets('tools copy quotes §15.9 only', (tester) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.agent);
      final text = said(tester);
      // The five-sample measure of 13/10 (F7 §15.9), each pair as measured.
      for (final quoted in [
        '6 contro 8',
        '8 contro 5',
        '57 s contro 40 s',
        '1,0 contro 0,6',
        '156 s contro 118 s',
        '1,0 contro 0,5',
        '187 s contro 57 s',
      ]) {
        expect(text, contains(quoted), reason: quoted);
      }
      expect(text, contains('5 prove'));
      // §15.7 had three samples and is superseded: none of its figures.
      for (final old in [
        '127',
        '178',
        '166',
        '153',
        '126',
        '41 s',
        '0,33',
        '0,67',
        'n = 3',
        '3 prove',
      ]) {
        expect(text, isNot(contains(old)), reason: old);
      }
    });

    testWidgets('the copy says how it was measured and for whom', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.agent);
      expect(said(tester), contains('Misurato il 13/10 su Qwen 27B'));
    });

    testWidgets('the llama.cpp server tools are not offered, and why', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.agent);
      expect(
        said(tester),
        contains(
          'Gli strumenti del server llama.cpp (--tools, --agent) non si '
          'accendono da qui: eseguirebbero comandi fuori dal controllo dei '
          'comandi dell\'app.',
        ),
      );
    });

    testWidgets('a map that is on says why, and how to take it off', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.agent);
      // On from the start (C6), and it says so.
      expect(
        said(tester),
        contains(
          'Acceso perché hai chiesto gli strumenti avanzati: spegnilo se '
          'preferisci la velocità.',
        ),
      );
      await flip(tester, 'tools-brief');
      expect(said(tester), isNot(contains('Acceso perché')));
      expect(said(tester), contains('Spenta: accendila'));
      await flip(tester, 'tools-brief');
      expect(said(tester), contains('Acceso perché'));
    });

    testWidgets('«Ripristina» puts the tools back too, a newer build\'s keys '
        'included', (tester) async {
      final json =
          jsonDecode(jsonEncode(ModelProfiles.defaults.toJson()))
              as Map<String, dynamic>;
      (((json['profiles'] as Map)['agent'] as Map)['tools']
              as Map)['futureTool'] =
          true;
      await _pump(
        tester,
        settings: _on('llamacpp', profiles: ModelProfiles.fromJson(json)),
      );
      await _open(tester, ModelProfileId.agent);
      await flip(tester, 'tools-brief');
      await flip(tester, 'tools-api');
      expect(tools(tester, ModelProfileId.agent).codeMapBrief, isFalse);
      await _tap(tester, 'profile-reset');
      final t = tools(tester, ModelProfileId.agent);
      // The defaults are back: the map and the tool on (C6), the API notes
      // off, and what a newer build wrote kept.
      expect(t.codeMapBrief, isTrue);
      expect(t.codeMapTool, isTrue);
      expect(t.codeMapApi, isFalse);
      expect(t.unknown, {'futureTool': true});
    });

    testWidgets('a change here is a setting, saved with the rest', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, ModelProfileId.background);
      await flip(tester, 'tools-api');
      final saved = _Storage.saved.last.modelProfiles
          .profileFor(ModelProfileId.background)
          .tools!;
      expect(saved.codeMapApi, isTrue);
    });
  });

  group('the changes are settings', () {
    testWidgets('a change of one profile touches that profile only', (
      tester,
    ) async {
      await _pump(tester);
      final before = _profiles(tester);
      await _tap(tester, 'time-limit-300');
      final after = _profiles(tester);
      expect(
        after.profileFor(ModelProfileId.agent),
        same(before.profileFor(ModelProfileId.agent)),
      );
      expect(
        after.profileFor(ModelProfileId.research),
        same(before.profileFor(ModelProfileId.research)),
      );
      expect(after.engines, same(before.engines));
    });

    testWidgets('they are saved, and survive a reload of the settings', (
      tester,
    ) async {
      await _pump(tester);
      await _tap(tester, 'answer-chatReply-unlimited');
      await _tap(tester, 'time-limit-1800');
      await _open(tester, ModelProfileId.research);
      await tester.tap(_choice('thinking', 'Acceso'));
      await tester.pump();
      expect(_Storage.saved, isNotEmpty);

      // The file as it was written, read again by a new run of the app.
      final json = jsonDecode(jsonEncode(_Storage.saved.last.toJson()));
      final reread = ExtendedAppSettings.fromJson(json as Map<String, dynamic>);
      await tester.pumpWidget(
        _app(
          reread.copyWith(aiBackendPreset: 'llamacpp'),
          _qwenAt50,
          key: UniqueKey(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final p = _profiles(tester);
      expect(
        p
            .profileFor(ModelProfileId.chat)
            .calls[ModelUse.chatReply]!
            .answerTokens,
        TokenLimit.unlimited,
      );
      expect(
        p.profileFor(ModelProfileId.chat).timeLimit,
        const Duration(minutes: 30),
      );
      expect(p.profileFor(ModelProfileId.research).thinking, ThinkingMode.on);
      expect(
        _text(tester, 'params-row-chat-detail'),
        contains('tempo massimo 30${_n}min'),
      );
    });

    testWidgets('a key a newer build wrote survives a change here', (
      tester,
    ) async {
      final json =
          jsonDecode(jsonEncode(ModelProfiles.defaults.toJson()))
              as Map<String, dynamic>;
      ((json['profiles'] as Map)['chat'] as Map)['futureKey'] = [1, 2];
      json['futureTop'] = 'x';
      await _pump(
        tester,
        settings: _on('llamacpp', profiles: ModelProfiles.fromJson(json)),
      );
      await _tap(tester, 'time-limit-300');
      final out =
          jsonDecode(jsonEncode(_Storage.saved.last.modelProfiles.toJson()))
              as Map<String, dynamic>;
      expect(out['futureTop'], 'x');
      expect(((out['profiles'] as Map)['chat'] as Map)['futureKey'], [1, 2]);
    });
  });

  _advancedGroup();
  _previewGroup();
  _probeGroup();
}

// ---------------------------------------------------------------------------
// «Avanzato per motore»: what only one engine understands.
// ---------------------------------------------------------------------------

/// What the engine tab asks: Ollama has Qwen loaded, nobody is listening on
/// Qwen's port, and Ollama runs its model with a 4 096-token context.
const EngineLive _ollamaHoldingQwen3 = EngineLive(
  up: {LocalAiBackend.ollama: true},
  ollamaLoaded: [
    OllamaLoadedModel(
      'qwen3:32b',
      20 * 1024 * 1024 * 1024,
      contextLength: 4096,
    ),
  ],
);

class _RecordingClient extends OllamaService {
  _RecordingClient() : super();

  final List<(String, String)> forgotten = [];

  @override
  void forgetRefusals(String url, String model) => forgotten.add((url, model));
}

Widget _advancedApp(
  ExtendedAppSettings settings, {
  EngineLive live = _noLive,
  QwenProps? props,
  List<Override> extra = const [],
  Key? key,
}) => ProviderScope(
  key: key,
  overrides: [
    extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
    enginesLiveProvider.overrideWith((ref) async => live),
    qwenPropsProvider.overrideWith((ref) async => props),
    ...extra,
  ],
  child: MaterialApp(
    theme: ThemeData.dark(),
    home: const Scaffold(
      body: SingleChildScrollView(child: Column(children: [EngineAdvanced()])),
    ),
  ),
);

Future<void> _pumpAdvanced(
  WidgetTester tester, {
  ExtendedAppSettings? settings,
  EngineLive live = _noLive,
  QwenProps? props,
  List<Override> extra = const [],
  double width = 900,
}) async {
  tester.view.physicalSize = Size(width, 9000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  _Storage.saved.clear();
  await tester.pumpWidget(
    _advancedApp(
      settings ?? _on('llamacpp'),
      live: live,
      props: props,
      extra: extra,
      key: UniqueKey(),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// A «Personalizzato» server on a port no preset owns: with no address at all
/// the custom preset is Ollama's own.
ExtendedAppSettings _customOn9000() =>
    _on('custom').copyWith(ollamaEndpoint: 'http://127.0.0.1:9000');

ProviderContainer _advancedContainer(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(EngineAdvanced)));

EngineTuning _tuning(WidgetTester tester, LocalAiBackend engine) =>
    _advancedContainer(
      tester,
    ).read(extendedSettingsProvider).modelProfiles.engineFor(engine);

Future<void> _engineTab(WidgetTester tester, String label) async {
  await tester.tap(_choice('advanced-engine', label));
  await tester.pump();
}

/// Taps a segment of a choice, scrolling it into view first: in a test the
/// font is wide and a row of five does not fit in 900 pixels.
Future<void> _pick(WidgetTester tester, String id, String label) async {
  final segment = _choice(id, label);
  await tester.ensureVisible(segment);
  await tester.tap(segment);
  await tester.pump();
}

/// Opens a closed block of the section.
Future<void> _openBlock(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

ParamRejection _refusal(
  String url,
  String key, {
  bool remembered = true,
  String model = 'm1',
}) => ParamRejection(
  at: DateTime(2026, 10, 22, 14, 3),
  url: url,
  model: model,
  groups: const {ParamGroup.extensions},
  keys: {key},
  remembered: remembered,
);

void _advancedGroup() {
  group('«Avanzato per motore»', () {
    testWidgets('it opens on the engine in use; the others are a tap away', (
      tester,
    ) async {
      await _pumpAdvanced(tester, settings: _on('llamacpp'));
      expect(_key('params-advanced'), findsOneWidget);
      expect(_key('adv-topK-block'), findsOneWidget);
      expect(_key('adv-keepAlive'), findsNothing);

      await _engineTab(tester, 'Ollama');
      expect(_key('adv-keepAlive'), findsOneWidget);
      expect(_key('adv-topK-block'), findsNothing);

      await _engineTab(tester, 'DS4');
      expect(_key('adv-topK-block'), findsOneWidget);
      expect(_key('adv-repeatPenalty-block'), findsNothing);
      expect(_key('adv-keepAlive'), findsNothing);
    });

    testWidgets('with Ollama answering it opens on Ollama', (tester) async {
      await _pumpAdvanced(tester, settings: _on('ollama'));
      expect(_key('adv-keepAlive'), findsOneWidget);
      expect(_key('adv-topK-block'), findsNothing);
    });

    testWidgets('an engine that does not answer now says who does', (
      tester,
    ) async {
      await _pumpAdvanced(tester, settings: _on('ollama'));
      // The tab of the engine in use says nothing of the sort.
      expect(_key('adv-not-active'), findsNothing);
      await _engineTab(tester, 'Qwen (llama.cpp)');
      expect(
        _text(tester, 'adv-not-active'),
        allOf(contains('Adesso risponde Ollama'), contains('Qwen')),
      );
      // And its fields are not dimmed for it: they are the ones being set.
      expect(_key('dimmed-topK'), findsNothing);
    });

    testWidgets('Qwen: a sampler is written to Qwen\'s tuning only', (
      tester,
    ) async {
      await _pump2(tester);
      await _type(tester, 'adv-topK-field', '40');
      expect(_tuning(tester, LocalAiBackend.llamacpp).topK, 40);
      expect(_tuning(tester, LocalAiBackend.ollama).topK, isNull);
      expect(_tuning(tester, LocalAiBackend.ds4).topK, isNull);
      expect(_Storage.saved, isNotEmpty);
      expect(
        _Storage.saved.last.modelProfiles
            .engineFor(LocalAiBackend.llamacpp)
            .topK,
        40,
      );

      await _type(tester, 'adv-minP-field', '0,05');
      expect(_tuning(tester, LocalAiBackend.llamacpp).minP, 0.05);

      // «Predefinito del server» is a null, not a zero.
      await _tap(tester, 'adv-topK-default');
      expect(_tuning(tester, LocalAiBackend.llamacpp).topK, isNull);
    });

    testWidgets('Qwen: a value out of its range is brought back into it', (
      tester,
    ) async {
      await _pump2(tester);
      await _type(tester, 'adv-topK-field', '999');
      expect(_tuning(tester, LocalAiBackend.llamacpp).topK, 200);
      await _type(tester, 'adv-minP-field', '7');
      expect(_tuning(tester, LocalAiBackend.llamacpp).minP, 1.0);
    });

    testWidgets('Qwen: the closed blocks hold repetition, XTC and Mirostat', (
      tester,
    ) async {
      await _pump2(tester);
      await _openBlock(tester, 'adv-block-repeat');
      await _type(tester, 'adv-repeatPenalty-field', '1,1');
      await _type(tester, 'adv-repeatLastN-field', '128');
      await _type(tester, 'adv-dryMultiplier-field', '0,8');
      await _type(tester, 'adv-dryBase-field', '1,75');
      await _type(tester, 'adv-dryAllowedLength-field', '2');
      await _type(tester, 'adv-dryPenaltyLastN-field', '256');
      await _openBlock(tester, 'adv-block-xtc');
      await _type(tester, 'adv-xtcProbability-field', '0,5');
      await _type(tester, 'adv-xtcThreshold-field', '0,1');
      await _type(tester, 'adv-topNSigma-field', '1');
      await _type(tester, 'adv-dynatempRange-field', '0,5');
      await _type(tester, 'adv-dynatempExponent-field', '1');
      await _openBlock(tester, 'adv-block-mirostat');
      await _type(tester, 'adv-mirostat-field', '2');
      await _type(tester, 'adv-mirostatTau-field', '5');
      await _type(tester, 'adv-mirostatEta-field', '0,1');

      final t = _tuning(tester, LocalAiBackend.llamacpp);
      expect(t.repeatPenalty, 1.1);
      expect(t.repeatLastN, 128);
      expect(t.dryMultiplier, 0.8);
      expect(t.dryBase, 1.75);
      expect(t.dryAllowedLength, 2);
      expect(t.dryPenaltyLastN, 256);
      expect(t.xtcProbability, 0.5);
      expect(t.xtcThreshold, 0.1);
      expect(t.topNSigma, 1.0);
      expect(t.dynatempRange, 0.5);
      expect(t.dynatempExponent, 1.0);
      expect(t.mirostat, 2);
      expect(t.mirostatTau, 5.0);
      expect(t.mirostatEta, 0.1);
    });

    testWidgets('Qwen: the sampler order and the phrase that closes the '
        'reasoning are text, and clear to the server\'s own', (tester) async {
      await _pump2(tester);
      await _type(tester, 'adv-samplers-field', 'penalties;top_k;temperature');
      expect(
        _tuning(tester, LocalAiBackend.llamacpp).samplers,
        'penalties;top_k;temperature',
      );
      await _type(tester, 'adv-reasoningBudgetMessage-field', 'Basta così.');
      expect(
        _tuning(tester, LocalAiBackend.llamacpp).reasoningBudgetMessage,
        'Basta così.',
      );
      await _type(tester, 'adv-samplers-field', '');
      await _type(tester, 'adv-reasoningBudgetMessage-field', '');
      expect(_tuning(tester, LocalAiBackend.llamacpp).samplers, isNull);
      expect(
        _tuning(tester, LocalAiBackend.llamacpp).reasoningBudgetMessage,
        isNull,
      );
    });

    testWidgets('Qwen: more sampler names than the server takes are refused', (
      tester,
    ) async {
      await _pump2(tester);
      await _type(
        tester,
        'adv-samplers-field',
        List.generate(13, (i) => 'a$i').join(';'),
      );
      expect(_tuning(tester, LocalAiBackend.llamacpp).samplers, isNull);
      expect(
        _text(tester, 'adv-samplers-error'),
        contains('al massimo ${ParamLimits.samplersMaxEntries}'),
      );
    });

    testWidgets('Qwen: with nothing set, the note says what the model '
        'carries; /props gives the real ones', (tester) async {
      await _pump2(tester);
      final note = _text(tester, 'adv-defaults-note');
      expect(note, contains('Predefinito del server'));
      expect(note, contains('GGUF: temperatura 1,0, top-k 20, top-p 0,95'));
      expect(_key('adv-qwen-props'), findsNothing);

      await _pump2(
        tester,
        props: const QwenProps(
          temperature: 0.6,
          topK: 40,
          topP: 0.9,
          minP: 0.05,
          contextTokens: 65536,
        ),
      );
      final live = _text(tester, 'adv-defaults-note');
      expect(live, contains('/props'));
      expect(live, contains('temperatura 0,6'));
      expect(live, contains('top-k 40'));
      expect(live, contains('top-p 0,9'));
      expect(live, contains('min-p 0,05'));
      expect(live, isNot(contains('GGUF')));
    });

    testWidgets('DS4: top-k and min-p are only for when it does not reason', (
      tester,
    ) async {
      await _pump2(tester);
      await _engineTab(tester, 'DS4');
      for (final field in ['topK', 'minP']) {
        expect(
          find.descendant(
            of: _key('adv-$field-block'),
            matching: find.text('solo a ragionamento spento'),
          ),
          findsOneWidget,
          reason: field,
        );
      }
      final note = _text(tester, 'adv-engine-note');
      expect(note, contains('temperatura 1,0, top-p 1,0, top-k 0, min-p 0,05'));
      expect(note, contains('binario del 13 luglio'));
      expect(note, contains('Non conosce penalità'));
      await _type(tester, 'adv-topK-field', '30');
      expect(_tuning(tester, LocalAiBackend.ds4).topK, 30);
      expect(_tuning(tester, LocalAiBackend.llamacpp).topK, isNull);
    });

    testWidgets('Ollama: the keep-alive is chosen among five and says what '
        'it is', (tester) async {
      await _pump2(tester, settings: _on('ollama'));
      for (final label in [
        'Predefinito (5 min)',
        'Scarica subito',
        '30 min',
        '1 h',
        'Sempre',
      ]) {
        expect(_choice('adv-keepAlive', label), findsOneWidget, reason: label);
      }
      await _pick(tester, 'adv-keepAlive', '30 min');
      expect(_tuning(tester, LocalAiBackend.ollama).keepAlive, '30m');
      await _pick(tester, 'adv-keepAlive', 'Scarica subito');
      expect(_tuning(tester, LocalAiBackend.ollama).keepAlive, '0');
      await _pick(tester, 'adv-keepAlive', 'Predefinito (5 min)');
      expect(_tuning(tester, LocalAiBackend.ollama).keepAlive, isNull);
    });

    testWidgets(
      'Ollama: «Sempre» warns that Qwen and DS4 will not start (W5)',
      (tester) async {
        await _pump2(tester, settings: _on('ollama'));
        expect(_key('warning-W5'), findsNothing);
        await _pick(tester, 'adv-keepAlive', 'Sempre');
        expect(_tuning(tester, LocalAiBackend.ollama).keepAlive, '-1');
        expect(
          find.descendant(
            of: _key('warning-W5'),
            matching: find.textContaining('Qwen e DS4 non partono'),
          ),
          findsOneWidget,
        );
        await _pick(tester, 'adv-keepAlive', '1 h');
        expect(_key('warning-W5'), findsNothing);
      },
    );

    testWidgets('Ollama: the context is read, never set, and the two ways to '
        'change it can be copied', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _pump2(
        tester,
        settings: _on('ollama').copyWith(ollamaModelName: 'qwen3:32b'),
        live: _ollamaHoldingQwen3,
      );
      final context = _text(tester, 'adv-ollama-context');
      expect(context, contains('non si imposta da qui'));
      expect(context, contains('In uso: 4${_n}096 token'));
      // Nothing here edits it: no stepper, no field for the context.
      expect(_key('adv-ollamaContext-field'), findsNothing);

      await _tap(tester, 'adv-copy-modelfile');
      expect(copied, startsWith('PARAMETER num_ctx '));
      await _tap(tester, 'adv-copy-env');
      expect(copied, contains('OLLAMA_CONTEXT_LENGTH='));
      expect(copied, contains('[Service]'));
      expect(find.textContaining('systemctl edit ollama'), findsWidgets);
    });

    testWidgets('Ollama: a model saved without its tag is found under the '
        'tagged name /api/ps lists', (tester) async {
      await _pump2(
        tester,
        settings: _on('ollama').copyWith(ollamaModelName: 'qwen3'),
        live: const EngineLive(
          up: {LocalAiBackend.ollama: true},
          ollamaLoaded: [
            OllamaLoadedModel(
              'qwen3:latest',
              20 * 1024 * 1024 * 1024,
              contextLength: 4096,
            ),
          ],
        ),
      );
      final context = _text(tester, 'adv-ollama-context');
      expect(context, contains('In uso: 4${_n}096 token'));
      expect(context, isNot(contains('non è caricato')));
    });

    testWidgets('Ollama: a loaded model that does not say its context is '
        'loaded, whatever tag it was saved with', (tester) async {
      await _pump2(
        tester,
        settings: _on('ollama').copyWith(ollamaModelName: 'qwen3'),
        live: const EngineLive(
          up: {LocalAiBackend.ollama: true},
          ollamaLoaded: [OllamaLoadedModel('qwen3:latest', 1)],
        ),
      );
      final context = _text(tester, 'adv-ollama-context');
      expect(context, contains('non dice il contesto in uso'));
      expect(context, isNot(contains('non è caricato')));
    });

    testWidgets('Ollama: a model that is not loaded has no context to read', (
      tester,
    ) async {
      await _pump2(
        tester,
        settings: _on('ollama').copyWith(ollamaModelName: 'qwen3:32b'),
        live: _noLive,
      );
      final context = _text(tester, 'adv-ollama-context');
      expect(context, contains('non si imposta da qui'));
      expect(context, isNot(contains('In uso:')));
      expect(context, contains('non è caricato'));
    });

    testWidgets('Personalizzato: a strict server gets the standard keys only '
        'and says so', (tester) async {
      await _pump2(tester, settings: _customOn9000());
      expect(_choice('adv-dialect', 'OpenAI rigido'), findsOneWidget);
      expect(_choice('adv-dialect', 'llama.cpp'), findsOneWidget);
      expect(_choice('adv-dialect', 'Ollama'), findsOneWidget);
      expect(
        _text(tester, 'adv-engine-note'),
        allOf(
          contains('rifiuta le chiavi che non conosce'),
          contains('«JSON extra»'),
        ),
      );
      // Only what every server takes: the context and the extra JSON.
      expect(_key('adv-topK-block'), findsNothing);
      expect(_key('adv-keepAlive'), findsNothing);
      expect(_key('adv-contextChars-field'), findsOneWidget);
      expect(_key('adv-extraJson-field'), findsOneWidget);
      expect(
        find.textContaining('Alcuni server, se manca la lunghezza'),
        findsOneWidget,
      );
    });

    testWidgets('Personalizzato: the dialect shows that engine\'s fields and '
        'is saved', (tester) async {
      await _pump2(tester, settings: _customOn9000());
      await _pick(tester, 'adv-dialect', 'llama.cpp');
      expect(
        _advancedContainer(
          tester,
        ).read(extendedSettingsProvider).modelProfiles.customDialect,
        CustomDialect.llamacpp,
      );
      expect(_key('adv-topK-block'), findsOneWidget);
      expect(_key('adv-minP-block'), findsOneWidget);
      expect(_key('adv-keepAlive'), findsNothing);
      // They are the custom server's own tuning, not Qwen's.
      await _type(tester, 'adv-topK-field', '25');
      expect(_tuning(tester, LocalAiBackend.custom).topK, 25);
      expect(_tuning(tester, LocalAiBackend.llamacpp).topK, isNull);

      await _pick(tester, 'adv-dialect', 'Ollama');
      expect(_key('adv-keepAlive'), findsOneWidget);
      expect(_key('adv-topK-block'), findsNothing);
      expect(
        _Storage.saved.last.modelProfiles.customDialect,
        CustomDialect.ollama,
      );

      await _pick(tester, 'adv-dialect', 'OpenAI rigido');
      expect(_key('adv-keepAlive'), findsNothing);
      expect(_key('adv-topK-block'), findsNothing);
    });

    testWidgets('a custom server that speaks Ollama has its keep-alive, but '
        'not Ollama\'s own context to read', (tester) async {
      await _pump2(
        tester,
        settings: _customOn9000().copyWith(customModelName: 'qwen3:32b'),
        live: _ollamaHoldingQwen3,
      );
      await _pick(tester, 'adv-dialect', 'Ollama');
      expect(_key('adv-keepAlive'), findsOneWidget);
      // /api/ps of the Ollama of this machine says nothing of that server.
      expect(_key('adv-ollama-context'), findsNothing);
      expect(_key('adv-copy-modelfile'), findsNothing);
    });

    testWidgets('it says when a change counts', (tester) async {
      await _pump2(tester);
      final when = _text(tester, 'adv-when');
      expect(when, contains('dalla prossima chiamata al modello'));
      expect(when, contains('dal prossimo compito'));
      // And the field that waits for a task says so next to itself.
      expect(
        find.descendant(
          of: _key('adv-contextChars-block'),
          matching: find.textContaining('Vale dal prossimo compito'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the context per call is written per engine, with its own '
        'default', (tester) async {
      await _pump2(tester);
      // Qwen reads 120 000 characters, every other engine 24 000.
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: _key('adv-contextChars-field'),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        '120000',
      );
      await _type(tester, 'adv-contextChars-field', '60000');
      expect(_tuning(tester, LocalAiBackend.llamacpp).contextChars, 60000);
      await _tap(tester, 'adv-contextChars-default');
      expect(
        _tuning(tester, LocalAiBackend.llamacpp).contextChars,
        EngineTuning.kQwenContextChars,
      );
      await _engineTab(tester, 'DS4');
      await _tap(tester, 'adv-contextChars-double');
      expect(_tuning(tester, LocalAiBackend.ds4).contextChars, 48000);
      expect(
        _tuning(tester, LocalAiBackend.llamacpp).contextChars,
        EngineTuning.kQwenContextChars,
      );
      await _tap(tester, 'adv-contextChars-halve');
      expect(
        _tuning(tester, LocalAiBackend.ds4).contextChars,
        EngineTuning.kDefaultContextChars,
      );
    });

    testWidgets('the context per call keeps to its range', (tester) async {
      await _pump2(tester);
      await _type(tester, 'adv-contextChars-field', '100');
      expect(
        _tuning(tester, LocalAiBackend.llamacpp).contextChars,
        ParamLimits.contextChars.min,
      );
      await _type(tester, 'adv-contextChars-field', '9999999');
      expect(
        _tuning(tester, LocalAiBackend.llamacpp).contextChars,
        ParamLimits.contextChars.max,
      );
    });

    testWidgets('a context past three characters a token warns (W6)', (
      tester,
    ) async {
      await _pump2(tester);
      expect(_key('warning-W6'), findsNothing);
      // 65 536 tokens × 3 = 196 608 characters.
      await _type(tester, 'adv-contextChars-field', '250000');
      expect(
        find.descendant(
          of: _key('warning-W6'),
          matching: find.textContaining('Il primo passo supererà il contesto'),
        ),
        findsOneWidget,
      );
      await _type(tester, 'adv-contextChars-field', '120000');
      expect(_key('warning-W6'), findsNothing);
    });

    testWidgets('on Ollama W6 says the window slides instead of refusing', (
      tester,
    ) async {
      await _pump2(
        tester,
        settings: _on('ollama').copyWith(ollamaModelName: 'qwen3:32b'),
        live: _ollamaHoldingQwen3,
      );
      // 24 000 characters against a 4 096-token context.
      expect(
        find.descendant(
          of: _key('warning-W6'),
          matching: find.textContaining('Ollama non lo rifiuta'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('ritaglia a'), findsNothing);
    });

    testWidgets('the context W6 compares with is the one /props says', (
      tester,
    ) async {
      await _pump2(tester, props: const QwenProps(contextTokens: 32768));
      // 32 768 × 3 = 98 304: the default 120 000 is already too much.
      expect(_key('warning-W6'), findsOneWidget);
    });

    testWidgets('JSON extra refuses model, and what is not an object', (
      tester,
    ) async {
      await _pump2(tester);
      await _type(tester, 'adv-extraJson-field', '{"model": "x"}');
      expect(
        _text(tester, 'adv-extraJson-error'),
        '"model" è riservata: la decide l\'app',
      );
      expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, isEmpty);

      for (final bad in ['[1, 2]', '40', '"top_k"', 'not json', '{"a":']) {
        await _type(tester, 'adv-extraJson-field', bad);
        expect(
          _text(tester, 'adv-extraJson-error'),
          'Deve essere un oggetto JSON, per esempio {"top_k": 40}',
          reason: bad,
        );
        expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, isEmpty);
      }
    });

    testWidgets('JSON extra refuses every key the app decides', (tester) async {
      await _pump2(tester);
      for (final key in kReservedExtraKeys) {
        await _type(tester, 'adv-extraJson-field', '{"$key": 1}');
        expect(
          _text(tester, 'adv-extraJson-error'),
          '"$key" è riservata: la decide l\'app',
          reason: key,
        );
      }
      expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, isEmpty);
    });

    testWidgets('JSON extra is held to four kilobytes', (tester) async {
      await _pump2(tester);
      final big = '{"x": "${'a' * ParamLimits.extraJsonMaxBytes}"}';
      await _type(tester, 'adv-extraJson-field', big);
      expect(_text(tester, 'adv-extraJson-error'), 'Fino a 4 KB');
      expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, isEmpty);
    });

    testWidgets('JSON extra: a number JSON cannot write is told under the '
        'field, nothing is thrown or saved', (tester) async {
      await _pump2(tester);
      await _type(tester, 'adv-extraJson-field', '{"x": 1e999}');
      expect(tester.takeException(), isNull);
      expect(_text(tester, 'adv-extraJson-error'), contains('numero'));
      expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, isEmpty);
    });

    testWidgets('JSON extra: a stored object that fits compactly is not '
        'refused when the field is left, edited or not', (tester) async {
      final stored = {for (var i = 0; i < 350; i++) 'k$i': i};
      expect(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(stored)).length,
        greaterThan(ParamLimits.extraJsonMaxBytes),
      );
      await _pump2(
        tester,
        settings: _on(
          'llamacpp',
          profiles: ModelProfiles.defaults.withEngine(
            LocalAiBackend.llamacpp,
            EngineTuning(extraJson: stored),
          ),
        ),
      );
      expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, stored);

      await tester.ensureVisible(_key('adv-extraJson-field'));
      await tester.tap(_key('adv-extraJson-field'));
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      expect(_key('adv-extraJson-error'), findsNothing);
      expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, stored);
    });

    testWidgets(
      'JSON extra: an object is saved, and an empty field clears it',
      (tester) async {
        await _pump2(tester);
        await _type(tester, 'adv-extraJson-field', '{"top_a": 0.2, "x": [1]}');
        expect(_key('adv-extraJson-error'), findsNothing);
        expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, {
          'top_a': 0.2,
          'x': [1],
        });
        await _type(tester, 'adv-extraJson-field', '');
        expect(_key('adv-extraJson-error'), findsNothing);
        expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, isEmpty);
      },
    );

    testWidgets('JSON extra: a mistake then a fix clears the message', (
      tester,
    ) async {
      await _pump2(tester);
      await _type(tester, 'adv-extraJson-field', '{"model": 1}');
      expect(_key('adv-extraJson-error'), findsOneWidget);
      await _type(tester, 'adv-extraJson-field', '{"top_k": 40}');
      expect(_key('adv-extraJson-error'), findsNothing);
      expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, {'top_k': 40});
    });

    testWidgets('the changes of one engine do not reach another', (
      tester,
    ) async {
      await _pump2(tester);
      await _type(tester, 'adv-extraJson-field', '{"top_a": 1}');
      await _engineTab(tester, 'Ollama');
      expect(
        tester.widget<TextField>(_key('adv-extraJson-field')).controller!.text,
        isEmpty,
      );
      await _engineTab(tester, 'Qwen (llama.cpp)');
      expect(
        tester.widget<TextField>(_key('adv-extraJson-field')).controller!.text,
        contains('top_a'),
      );
    });

    testWidgets('the recent refusals of the engine are listed, and «Riprova» '
        'forgets them in the transport and in the list', (tester) async {
      final client = _RecordingClient();
      await _pump2(
        tester,
        extra: [llmClientProvider.overrideWithValue(client)],
      );
      expect(_key('adv-refusals'), findsNothing);
      final n = _advancedContainer(
        tester,
      ).read(paramsRejectedProvider.notifier);
      n.record(_refusal(LocalAiPresets.llamacppBaseUrl, 'repeat_last_n'));
      n.record(_refusal(LocalAiPresets.ollamaBaseUrl, 'min_p'));
      await tester.pump();

      // Qwen's own, not Ollama's.
      expect(
        find.descendant(
          of: _key('adv-refusals'),
          matching: find.textContaining('ha rifiutato repeat_last_n'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('ha rifiutato min_p'), findsNothing);

      await _tap(tester, 'adv-refusals-retry');

      expect(client.forgotten, [(LocalAiPresets.llamacppBaseUrl, 'm1')]);
      expect(_key('adv-refusals'), findsNothing);
      // Ollama's stays, for its own tab.
      expect(
        _advancedContainer(
          tester,
        ).read(paramsRejectedForProvider(LocalAiBackend.ollama)),
        hasLength(1),
      );
      await _engineTab(tester, 'Ollama');
      expect(
        find.descendant(
          of: _key('adv-refusals'),
          matching: find.textContaining('ha rifiutato min_p'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('«Riprova» still forgets a named refusal after a storm of '
        '400s that said nothing', (tester) async {
      final client = _RecordingClient();
      await _pump2(
        tester,
        extra: [llmClientProvider.overrideWithValue(client)],
      );
      final n = _advancedContainer(
        tester,
      ).read(paramsRejectedProvider.notifier);
      n.record(_refusal(LocalAiPresets.llamacppBaseUrl, 'repeat_last_n'));
      for (var i = 0; i < 25; i++) {
        n.record(
          _refusal(
            LocalAiPresets.llamacppBaseUrl,
            'k$i',
            remembered: false,
            model: 'other',
          ),
        );
      }
      await tester.pump();

      // The transport still leaves it out, so the list still says so.
      expect(
        find.descendant(
          of: _key('adv-refusals'),
          matching: find.textContaining('ha rifiutato repeat_last_n'),
        ),
        findsOneWidget,
      );

      await _tap(tester, 'adv-refusals-retry');

      expect(client.forgotten, [(LocalAiPresets.llamacppBaseUrl, 'm1')]);
      expect(_key('adv-refusals'), findsNothing);
    });

    testWidgets('a 400 that said nothing is listed too, without a memory to '
        'forget', (tester) async {
      final client = _RecordingClient();
      await _pump2(
        tester,
        extra: [llmClientProvider.overrideWithValue(client)],
      );
      _advancedContainer(tester)
          .read(paramsRejectedProvider.notifier)
          .record(
            _refusal(
              LocalAiPresets.llamacppBaseUrl,
              'top_k',
              remembered: false,
            ),
          );
      await tester.pump();
      expect(
        find.descendant(
          of: _key('adv-refusals'),
          matching: find.textContaining('400 senza dire perché'),
        ),
        findsOneWidget,
      );
      await _tap(tester, 'adv-refusals-retry');
      expect(client.forgotten, isEmpty);
      expect(_key('adv-refusals'), findsNothing);
    });

    testWidgets('the changes are saved and read again by a new run', (
      tester,
    ) async {
      await _pump2(tester);
      await _type(tester, 'adv-topK-field', '33');
      await _type(tester, 'adv-extraJson-field', '{"top_a": 0.5}');
      await _engineTab(tester, 'Personalizzato');
      await _pick(tester, 'adv-dialect', 'Ollama');

      final json = jsonDecode(jsonEncode(_Storage.saved.last.toJson()));
      final reread = ExtendedAppSettings.fromJson(json as Map<String, dynamic>);
      await tester.pumpWidget(
        _advancedApp(
          reread.copyWith(aiBackendPreset: 'llamacpp'),
          key: UniqueKey(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(_tuning(tester, LocalAiBackend.llamacpp).topK, 33);
      expect(_tuning(tester, LocalAiBackend.llamacpp).extraJson, {
        'top_a': 0.5,
      });
      expect(
        _advancedContainer(
          tester,
        ).read(extendedSettingsProvider).modelProfiles.customDialect,
        CustomDialect.ollama,
      );
    });
  });
}

/// The advanced section on Qwen unless told otherwise.
Future<void> _pump2(
  WidgetTester tester, {
  ExtendedAppSettings? settings,
  EngineLive live = _noLive,
  QwenProps? props,
  List<Override> extra = const [],
}) => _pumpAdvanced(
  tester,
  settings: settings,
  live: live,
  props: props,
  extra: extra,
);

// ---------------------------------------------------------------------------
// «Anteprima della richiesta»: the body, and what it does not carry.
// ---------------------------------------------------------------------------

Widget _previewApp(
  ExtendedAppSettings settings, {
  EngineLive live = _noLive,
  List<Override> extra = const [],
  int mcpTools = 0,
}) => ProviderScope(
  key: UniqueKey(),
  overrides: [
    extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
    enginesLiveProvider.overrideWith((ref) async => live),
    mcpToolCountProvider.overrideWithValue(mcpTools),
    ...extra,
  ],
  child: MaterialApp(
    theme: ThemeData.dark(),
    home: const Scaffold(
      body: SingleChildScrollView(
        child: Column(
          children: [ProfileSummary(), ProfileEditor(), RequestPreview()],
        ),
      ),
    ),
  ),
);

Future<void> _pumpPreview(
  WidgetTester tester, {
  ExtendedAppSettings? settings,
  EngineLive live = _noLive,
  List<Override> extra = const [],
  int mcpTools = 0,
}) async {
  tester.view.physicalSize = const Size(1100, 12000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  _Storage.saved.clear();
  await tester.pumpWidget(
    _previewApp(
      settings ?? _on('llamacpp'),
      live: live,
      extra: extra,
      mcpTools: mcpTools,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// The JSON the preview shows, read back.
Map<String, Object?> _shownBody(WidgetTester tester) =>
    jsonDecode(tester.widget<CopyBlock>(_key('preview-json')).text)
        as Map<String, Object?>;

Future<void> _card(WidgetTester tester, String label) async {
  final segment = _choice('preview-engine', label);
  await tester.ensureVisible(segment);
  await tester.tap(segment);
  await tester.pump();
}

Finder _inList(String key, String text) =>
    find.descendant(of: _key(key), matching: find.textContaining(text));

void _previewGroup() {
  group('«Anteprima della richiesta»', () {
    testWidgets('it opens on the engine that answers, with the exact body', (
      tester,
    ) async {
      await _pumpPreview(tester);
      final params = resolveModelParams(
        ModelProfiles.defaults,
        ModelUse.chatReply,
      );
      final mapped = mapRequestForEngine(
        params,
        LocalAiBackend.llamacpp,
        streaming: true,
      ).body;
      final body = _shownBody(tester);
      expect(body['model'], 'qwen3.8-27b');
      expect(body['messages'], ['…']);
      expect(body['stream'], true);
      for (final e in mapped.entries) {
        expect(body[e.key], e.value, reason: e.key);
      }
      // The order is the transport's: its own keys, then the table's.
      expect(body.keys.take(4), [
        'model',
        'messages',
        'stream',
        'stream_options',
      ]);
      expect(body.keys.skip(4).toList(), mapped.keys.toList());
    });

    testWidgets('the cards say which engine answers and which is the reserve', (
      tester,
    ) async {
      await _pumpPreview(tester);
      for (final label in [
        'Qwen · attivo',
        'Ollama · riserva',
        'DS4',
        'Personalizzato',
      ]) {
        expect(_choice('preview-engine', label), findsOneWidget, reason: label);
      }
    });

    testWidgets('with the reserve off no card is the reserve', (tester) async {
      await _pumpPreview(
        tester,
        settings: _on('llamacpp').copyWith(aiFailoverEnabled: false),
      );
      expect(_choice('preview-engine', 'Qwen · attivo'), findsOneWidget);
      expect(find.textContaining('riserva'), findsNothing);
      expect(_choice('preview-engine', 'Ollama'), findsOneWidget);
    });

    testWidgets('the card of the engine in use is the first one shown', (
      tester,
    ) async {
      await _pumpPreview(tester, settings: _on('ds4'));
      expect(_shownBody(tester)['model'], 'deepseek-v4-flash');
    });

    testWidgets('another card is that engine\'s own body', (tester) async {
      await _pumpPreview(
        tester,
        settings: _on('llamacpp').copyWith(ollamaModelName: 'qwen3:32b'),
      );
      expect(_shownBody(tester).containsKey('timings_per_token'), isTrue);
      await _card(tester, 'Ollama · riserva');
      final body = _shownBody(tester);
      expect(body['model'], 'qwen3:32b');
      expect(body.containsKey('timings_per_token'), isFalse);
      expect(body.containsKey('reasoning_budget_tokens'), isFalse);
    });

    testWidgets('a card whose engine is not in the route says it would be '
        'asked this way if chosen', (tester) async {
      await _pumpPreview(tester);
      expect(_key('preview-role-note'), findsNothing);
      await _card(tester, 'DS4');
      expect(
        _text(tester, 'preview-role-note'),
        contains('né il motore né la riserva'),
      );
    });

    testWidgets('«Personalizzato» without an address says it has none', (
      tester,
    ) async {
      await _pumpPreview(tester);
      await _card(tester, 'Personalizzato');
      expect(_text(tester, 'preview-role-note'), contains('nessun indirizzo'));
      expect(_shownBody(tester)['model'], '…');
    });

    testWidgets('preview lists Non inviato and Senza effetto', (tester) async {
      final profiles = ModelProfiles.defaults
          .withEngine(
            LocalAiBackend.ollama,
            const EngineTuning(topK: 40, minP: 0.1),
          )
          .withProfile(
            ModelProfileId.chat,
            ModelProfiles.defaults
                .profileFor(ModelProfileId.chat)
                .copyWith(thinking: ThinkingMode.on),
          );
      await _pumpPreview(tester, settings: _on('ollama', profiles: profiles));
      // Ollama's /v1 does not take top-k and min-p.
      expect(_inList('preview-not-sent', 'top_k — '), findsOneWidget);
      expect(_inList('preview-not-sent', 'min_p — '), findsOneWidget);
      expect(_inList('preview-not-sent', 'Modelfile'), findsWidgets);
      expect(_shownBody(tester).containsKey('top_k'), isFalse);
      // Nothing there is overridden.
      expect(_key('preview-no-effect'), findsNothing);

      // DS4 — Ollama's reserve — takes the temperature and overrides it
      // while it reasons.
      await _card(tester, 'DS4 · riserva');
      expect(
        _inList('preview-no-effect', 'Temperatura 0,7 — '),
        findsOneWidget,
      );
      expect(_inList('preview-no-effect', 'DS4'), findsWidgets);
      expect(_shownBody(tester)['temperature'], 0.7);
    });

    testWidgets('nothing set, nothing in the lists', (tester) async {
      await _pumpPreview(tester);
      expect(_key('preview-not-sent'), findsNothing);
      expect(_key('preview-no-effect'), findsNothing);
    });

    testWidgets('no max_tokens with no limit, and the note says where it '
        'stops', (tester) async {
      await _pumpPreview(tester);
      expect(_shownBody(tester).containsKey('max_tokens'), isTrue);
      expect(_key('preview-max-note'), findsNothing);

      await _tap(tester, 'profile-unlimited');
      expect(_shownBody(tester).containsKey('max_tokens'), isFalse);
      expect(
        _text(tester, 'preview-max-note'),
        'niente max_tokens: si ferma al contesto del server',
      );

      // Ollama never stops by itself, and the note says what does.
      await _card(tester, 'Ollama · riserva');
      expect(
        _text(tester, 'preview-max-note'),
        contains('Ollama non si ferma da solo'),
      );
    });

    testWidgets('the part the app does is told apart from the keys', (
      tester,
    ) async {
      await _pumpPreview(tester);
      expect(_inList('preview-app', 'Tempo massimo: nessuno'), findsOneWidget);
      expect(
        _inList('preview-app', 'Fermati se si ripete: sì'),
        findsOneWidget,
      );
      await _tap(tester, 'time-limit-1800');
      expect(
        _inList('preview-app', 'Tempo massimo: 30${_n}min, timer dell\'app'),
        findsOneWidget,
      );
      // On Qwen the server counts it too, and the key is in the body.
      expect(_inList('preview-app', 't_max_predict_ms'), findsOneWidget);
      expect(_shownBody(tester)['t_max_predict_ms'], 1800000);
    });

    testWidgets('the tools of an agent are folded to their count', (
      tester,
    ) async {
      await _pumpPreview(tester, mcpTools: 3);
      expect(_shownBody(tester).containsKey('tools'), isFalse);
      await _open(tester, ModelProfileId.agent);
      final expected =
          AgentToolSchemas.forRun(
            ModelProfiles.defaults
                .profileFor(ModelProfileId.agent)
                .tools!
                .toFeatures(),
            sandbox: false,
          ).length +
          3;
      final body = _shownBody(tester);
      expect(body['tools'], ['… $expected strumenti']);
      expect(body['tool_choice'], 'auto');
    });

    testWidgets('without native tool calls the agent offers none', (
      tester,
    ) async {
      await _pumpPreview(tester);
      await _open(tester, ModelProfileId.agent);
      expect(_shownBody(tester).containsKey('tools'), isTrue);
      await _tap(tester, 'tools-native');
      expect(_shownBody(tester).containsKey('tools'), isFalse);
    });

    testWidgets('the team planner answers in text: no tools there', (
      tester,
    ) async {
      await _pumpPreview(tester);
      await _open(tester, ModelProfileId.background);
      // The first call of the profile is a step; the planner is the second.
      expect(_shownBody(tester).containsKey('tools'), isTrue);
      await _pickCall(tester, 'Pianificatore');
      expect(_shownBody(tester).containsKey('tools'), isFalse);
    });

    testWidgets('a profile of one call has no call to choose', (tester) async {
      await _pumpPreview(tester);
      expect(_key('preview-call'), findsNothing);
    });

    testWidgets('the call is chosen among the profile\'s', (tester) async {
      await _pumpPreview(tester);
      await _open(tester, ModelProfileId.research);
      // The first call: the questions, at 0,2.
      expect(_shownBody(tester)['temperature'], 0.2);
      await _pickCall(tester, 'Note');
      final body = _shownBody(tester);
      expect(body['temperature'], 0.1);
      // Reasoning off in the research: the answer's length alone.
      expect(body['max_tokens'], 400);
      await _pickCall(tester, 'Testo proposto');
      expect(_shownBody(tester)['temperature'], 0.3);
      expect(_shownBody(tester)['max_tokens'], 3000);
    });

    testWidgets('a call of another profile is not kept when the profile '
        'changes', (tester) async {
      await _pumpPreview(tester);
      await _open(tester, ModelProfileId.research);
      await _pickCall(tester, 'Note');
      await _open(tester, ModelProfileId.chat);
      expect(_text(tester, 'preview-heading'), contains('Chat'));
      expect(_shownBody(tester)['temperature'], 0.7);
    });

    testWidgets('it follows what the editor changes', (tester) async {
      await _pumpPreview(tester);
      await _type(tester, 'temp-chatReply-field', '0,4');
      expect(_shownBody(tester)['temperature'], 0.4);
      await _tap(tester, 'preset-precise');
      expect(_shownBody(tester)['temperature'], 0.2);
      expect(_shownBody(tester)['top_p'], 0.9);
    });

    testWidgets('it follows what «Avanzato» changes, for its own engine', (
      tester,
    ) async {
      final profiles = ModelProfiles.defaults.withEngine(
        LocalAiBackend.llamacpp,
        const EngineTuning(topK: 33),
      );
      await _pumpPreview(tester, settings: _on('llamacpp', profiles: profiles));
      expect(_shownBody(tester)['top_k'], 33);
      await _card(tester, 'Ollama · riserva');
      expect(_shownBody(tester).containsKey('top_k'), isFalse);
    });

    testWidgets('the heading says which profile and call it is about', (
      tester,
    ) async {
      await _pumpPreview(tester);
      expect(_text(tester, 'preview-heading'), 'Profilo Chat · Risposta');
      await _open(tester, ModelProfileId.research);
      expect(_text(tester, 'preview-heading'), 'Profilo Ricerca · Domande');
    });

    testWidgets('«Copia» puts the JSON on the clipboard', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _pumpPreview(tester);
      await _tap(tester, 'preview-copy');
      expect(copied, isNotNull);
      expect(jsonDecode(copied!), _shownBody(tester));
    });
  });
}

/// Chooses a call of the profile in the preview's menu.
Future<void> _pickCall(WidgetTester tester, String label) async {
  await tester.ensureVisible(_key('preview-call'));
  await tester.tap(_key('preview-call'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

// ---------------------------------------------------------------------------
// «Prova sul motore»: one real call, read back.
// ---------------------------------------------------------------------------

/// An engine that answers what the test says; it records what it was asked.
class _ProbeHttp implements ProbeHttp {
  _ProbeHttp({this.onPost, Map<String, Object?> gets = const {}})
    : _gets = gets;

  ProbeHttpResponse Function(String url, Map<String, Object?> body)? onPost;
  final Map<String, Object?> _gets;
  final List<(String, Map<String, Object?>)> posted = [];

  @override
  Future<ProbeHttpResponse> postJson(
    String url,
    Map<String, Object?> body, {
    required Duration timeout,
    ProbeCancel? cancel,
  }) async {
    posted.add((url, body));
    final answer = onPost;
    if (answer == null) throw const ProbeHttpException('Nessun motore.');
    return answer(url, body);
  }

  @override
  Future<Object?> getJson(
    String url, {
    Duration timeout = const Duration(seconds: 5),
  }) async => _gets[url];

  /// The chat completions the probe sent.
  Map<String, Object?> get sent => posted.first.$2;
}

ProbeHttpResponse _probeReply({
  int? tokens = 16,
  String? finish = 'length',
  String? content = '1, 2, 3',
  String? reasoning,
}) => ProbeHttpResponse(200, {
  'choices': [
    {
      'finish_reason': ?finish,
      'message': {
        'role': 'assistant',
        'content': content,
        'reasoning_content': ?reasoning,
      },
    },
  ],
  if (tokens != null) 'usage': {'completion_tokens': tokens},
});

Widget _probeApp(
  ExtendedAppSettings settings, {
  required _ProbeHttp http,
  bool slotsVerified = false,
  InferenceGate? gate,
  bool taskRunning = false,
  EngineLive live = _noLive,
}) => ProviderScope(
  key: UniqueKey(),
  overrides: [
    extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
    enginesLiveProvider.overrideWith((ref) async => live),
    mcpToolCountProvider.overrideWithValue(0),
    paramProbeProvider.overrideWithValue(
      ParamProbe(http: http, slotsVerified: slotsVerified),
    ),
    inferenceGateProvider.overrideWithValue(gate ?? InferenceGate()),
    chatTaskRunningProvider.overrideWithValue(taskRunning),
  ],
  child: MaterialApp(
    theme: ThemeData.dark(),
    home: const Scaffold(
      body: SingleChildScrollView(
        child: Column(
          children: [ProfileSummary(), RequestPreview(), ParamProbePanel()],
        ),
      ),
    ),
  ),
);

Future<void> _pumpProbe(
  WidgetTester tester, {
  required _ProbeHttp http,
  ExtendedAppSettings? settings,
  bool slotsVerified = false,
  InferenceGate? gate,
  bool taskRunning = false,
  EngineLive live = _noLive,
}) async {
  tester.view.physicalSize = const Size(1100, 12000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  _Storage.saved.clear();
  await tester.pumpWidget(
    _probeApp(
      settings ?? _on('llamacpp'),
      http: http,
      slotsVerified: slotsVerified,
      gate: gate,
      taskRunning: taskRunning,
      live: live,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _probeCard(WidgetTester tester, String label) async {
  final segment = _choice('probe-engine', label);
  await tester.ensureVisible(segment);
  await tester.tap(segment);
  await tester.pump();
}

/// Presses «Prova» and lets the probe finish.
Future<void> _runProbe(WidgetTester tester) async {
  await _tap(tester, 'probe-run');
  await tester.pumpAndSettle();
}

bool _runEnabled(WidgetTester tester) {
  final button = find.descendant(
    of: _key('probe-run'),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  return tester.widget<ButtonStyleButton>(button).onPressed != null;
}

void _probeGroup() {
  group('«Prova sul motore»', () {
    testWidgets('it never runs by itself', (tester) async {
      final http = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(tester, http: http);
      await tester.pump(const Duration(seconds: 5));
      expect(http.posted, isEmpty);
      expect(_key('probe-result'), findsNothing);
      expect(_runEnabled(tester), isTrue);
    });

    testWidgets(
      'it asks the engine of the card, with the call of the profile',
      (tester) async {
        final http = _ProbeHttp(onPost: (_, _) => _probeReply());
        await _pumpProbe(tester, http: http);
        await _runProbe(tester);
        expect(http.posted, hasLength(1));
        expect(
          http.posted.single.$1,
          'http://127.0.0.1:8081/v1/chat/completions',
        );
        expect(http.sent['model'], 'qwen3.8-27b');
        expect(http.sent['max_tokens'], 16);
        expect(http.sent['stream'], false);
        expect(http.sent.containsKey('tools'), isFalse);
        expect(http.sent['temperature'], 0.7);
      },
    );

    testWidgets('the verdicts of an engine that answers', (tester) async {
      final http = _ProbeHttp(
        onPost: (_, _) => _probeReply(tokens: 16, finish: 'length'),
      );
      await _pumpProbe(
        tester,
        http: http,
        settings: _on(
          'llamacpp',
          profiles: ModelProfiles.defaults.withProfile(
            ModelProfileId.chat,
            ModelProfiles.defaults
                .profileFor(ModelProfileId.chat)
                .copyWith(thinking: ThinkingMode.off),
          ),
        ),
      );
      await _runProbe(tester);
      expect(
        _text(tester, 'probe-length'),
        'Lunghezza: rispettata — 16 token, fermata per limite',
      );
      expect(
        _text(tester, 'probe-reasoning'),
        'Ragionamento: spento come chiesto',
      );
      final summary = _text(tester, 'probe-summary');
      expect(summary, contains('Qwen (llama.cpp) · qwen3.8-27b'));
      expect(summary, contains('Profilo Chat · Risposta'));
      expect(summary, contains('HTTP 200'));
      expect(summary, contains('16 token'));
      expect(summary, contains('fine: length'));
    });

    testWidgets('an engine that ignores the cap or the switch is told so', (
      tester,
    ) async {
      final http = _ProbeHttp(
        onPost: (_, _) => _probeReply(
          tokens: 37,
          finish: 'stop',
          reasoning: 'Allora, devo contare',
        ),
      );
      await _pumpProbe(
        tester,
        http: http,
        settings: _on(
          'llamacpp',
          profiles: ModelProfiles.defaults.withProfile(
            ModelProfileId.chat,
            ModelProfiles.defaults
                .profileFor(ModelProfileId.chat)
                .copyWith(thinking: ThinkingMode.off),
          ),
        ),
      );
      await _runProbe(tester);
      expect(_text(tester, 'probe-length'), 'Lunghezza: ignorata — 37 token');
      expect(
        _text(tester, 'probe-reasoning'),
        contains('chiesto spento, ma ha ragionato'),
      );
    });

    testWidgets('slots rows are hidden when the probe is built with the shape '
        'unverified (the flag that a newer llama-server turns off)', (
      tester,
    ) async {
      final http = _ProbeHttp(
        onPost: (_, _) => _probeReply(),
        gets: {
          'http://127.0.0.1:8081/slots': [
            {
              'id': 0,
              'id_task': 1,
              'params': {'temperature': 0.7, 'top_k': 40},
            },
          ],
        },
      );
      await _pumpProbe(
        tester,
        http: http,
        settings: _on(
          'llamacpp',
          profiles: ModelProfiles.defaults.withEngine(
            LocalAiBackend.llamacpp,
            const EngineTuning(topK: 20),
          ),
        ),
      );
      await _runProbe(tester);
      expect(
        _text(tester, 'probe-params'),
        'Parametri: non verificabile (lettura di /slots non ancora provata)',
      );
      expect(_text(tester, 'probe-params'), isNot(contains('top_k')));
      expect(find.textContaining('✗'), findsNothing);
    });

    testWidgets('with the flag true on a fixture: top_k sent 20, server 40 '
        'is ✗', (tester) async {
      final http = _ProbeHttp(
        onPost: (_, _) => _probeReply(),
        gets: {
          'http://127.0.0.1:8081/slots': [
            {
              'id': 0,
              'id_task': 1,
              'params': {'temperature': 0.7, 'top_k': 40, 'n_predict': 16},
            },
          ],
        },
      );
      await _pumpProbe(
        tester,
        http: http,
        slotsVerified: true,
        settings: _on(
          'llamacpp',
          profiles: ModelProfiles.defaults.withEngine(
            LocalAiBackend.llamacpp,
            const EngineTuning(topK: 20),
          ),
        ),
      );
      await _runProbe(tester);
      final params = _text(tester, 'probe-params');
      expect(params, contains('temperature 0,7 ✓'));
      expect(params, contains('top_k: inviato 20, il server usa 40 ✗'));
      expect(params, contains('n_predict 16 ✓'));
    });

    testWidgets('DS4 and strict OpenAI say non verificabile', (tester) async {
      final http = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(tester, http: http, settings: _on('ds4'));
      await _runProbe(tester);
      expect(
        _text(tester, 'probe-params'),
        allOf(
          contains('non verificabile'),
          contains('DS4 non riporta i parametri'),
        ),
      );
      expect(
        http.posted.single.$1,
        'http://127.0.0.1:8000/v1/chat/completions',
      );

      final strict = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(
        tester,
        http: strict,
        settings: _customOn9000().copyWith(customModelName: 'local-model'),
      );
      await _runProbe(tester);
      expect(
        _text(tester, 'probe-params'),
        allOf(
          contains('non verificabile'),
          contains('il server non riporta i parametri'),
        ),
      );
      expect(
        strict.posted.single.$1,
        'http://127.0.0.1:9000/v1/chat/completions',
      );
    });

    testWidgets('Ollama: the context it runs with, against the agent\'s '
        'budget', (tester) async {
      final http = _ProbeHttp(
        onPost: (url, _) => url.endsWith('/api/show')
            ? const ProbeHttpResponse(404, null)
            : _probeReply(),
        gets: {
          'http://127.0.0.1:11434/api/ps': {
            'models': [
              {'name': 'qwen3:32b', 'context_length': 4096},
            ],
          },
        },
      );
      await _pumpProbe(
        tester,
        http: http,
        settings: _on('ollama').copyWith(ollamaModelName: 'qwen3:32b'),
      );
      await _runProbe(tester);
      final context = _text(tester, 'probe-context');
      expect(context, contains('Contesto in uso: 4${_n}096 token'));
      expect(context, contains('perde l\'inizio'));
      expect(http.sent['model'], 'qwen3:32b');
    });

    testWidgets('the request that was sent is shown folded, and copies', (
      tester,
    ) async {
      final http = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(tester, http: http);
      await _runProbe(tester);
      // Folded until asked for.
      expect(_key('probe-sent'), findsNothing);
      await _openBlock(tester, 'probe-sent-block');
      expect(_key('probe-sent'), findsOneWidget);
      final shown =
          jsonDecode(tester.widget<CopyBlock>(_key('probe-sent')).text)
              as Map<String, Object?>;
      expect(shown, http.sent);
      expect(shown['max_tokens'], 16);
      expect(shown['messages'], [
        {
          'role': 'user',
          'content': 'Conta da 1 a 40, separando i numeri con una virgola.',
        },
      ]);
    });

    testWidgets('a refusal says what the real request would do', (
      tester,
    ) async {
      final http = _ProbeHttp(
        onPost: (_, _) => const ProbeHttpResponse(
          400,
          '{"error":{"message":"Unknown field top_k"}}',
        ),
      );
      await _pumpProbe(
        tester,
        http: http,
        settings: _on(
          'llamacpp',
          profiles: ModelProfiles.defaults.withEngine(
            LocalAiBackend.llamacpp,
            const EngineTuning(topK: 20),
          ),
        ),
      );
      await _runProbe(tester);
      expect(_text(tester, 'probe-error'), contains('Unknown field top_k'));
      expect(_text(tester, 'probe-summary'), contains('HTTP 400'));
      expect(
        find.descendant(
          of: _key('probe-refusals'),
          matching: find.textContaining('ha rifiutato top_k'),
        ),
        findsOneWidget,
      );
      expect(
        _text(tester, 'probe-length'),
        contains('non verificabile: il motore ha risposto HTTP 400'),
      );
    });

    testWidgets('an engine that does not answer says so', (tester) async {
      final http = _ProbeHttp(); // nobody answers
      await _pumpProbe(tester, http: http);
      await _runProbe(tester);
      expect(_text(tester, 'probe-error'), 'Nessun motore.');
      expect(_text(tester, 'probe-summary'), contains('nessuna risposta'));
    });

    testWidgets('probe waits on a busy gate and holds it', (tester) async {
      final gate = InferenceGate()..enter(); // a chat reply is in flight
      final http = _ProbeHttp(
        onPost: (_, _) {
          // The turn is the probe's while it asks.
          expect(gate.busy, isTrue);
          return _probeReply();
        },
      );
      await _pumpProbe(tester, http: http, gate: gate);

      await _tap(tester, 'probe-run');
      await tester.pump();
      expect(
        _text(tester, 'probe-queue'),
        'In coda: la GPU sta rispondendo a un\'altra richiesta.',
      );
      expect(_key('probe-cancel'), findsOneWidget);
      expect(http.posted, isEmpty);

      // The chat reply ends: the probe goes, and puts the GPU back.
      gate.leave();
      await tester.pumpAndSettle();
      expect(http.posted, hasLength(1));
      expect(gate.busy, isFalse);
      expect(_key('probe-queue'), findsNothing);
      expect(_key('probe-result'), findsOneWidget);
    });

    testWidgets('«Annulla» in the queue asks nothing and leaves nothing', (
      tester,
    ) async {
      final gate = InferenceGate()..enter();
      final http = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(tester, http: http, gate: gate);
      await _tap(tester, 'probe-run');
      await tester.pump();
      await _tap(tester, 'probe-cancel');
      await tester.pumpAndSettle();
      expect(http.posted, isEmpty);
      expect(_key('probe-queue'), findsNothing);
      expect(_key('probe-result'), findsNothing);
      expect(_runEnabled(tester), isTrue);
      // The chat reply that was holding the GPU still does.
      expect(gate.busy, isTrue);
      gate.leave();
      await tester.pumpAndSettle();
      expect(http.posted, isEmpty);
    });

    testWidgets('the button is off, with the reason, while an agent task '
        'holds the GPU', (tester) async {
      final http = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(tester, http: http, taskRunning: true);
      expect(_runEnabled(tester), isFalse);
      expect(
        _text(tester, 'probe-disabled-reason'),
        contains('compito dell\'agente sta usando la GPU'),
      );
    });

    testWidgets('a model not chosen is a reason, not an error', (tester) async {
      final http = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(
        tester,
        http: http,
        settings: _on('ollama'), // no Ollama model chosen
      );
      expect(_runEnabled(tester), isFalse);
      // La prova sta nella pagina dei parametri: la card del motore è nella
      // scheda Motore, e il posto si dice per intero.
      expect(
        _text(tester, 'probe-disabled-reason'),
        'Nessun modello scelto per Ollama: sceglilo in $kSettingsModels.',
      );
      expect(kSettingsModels, 'Impostazioni → Motore → card del motore');
      expect(
        kSettingsOllamaModels,
        'Impostazioni → Motore → Modelli di Ollama',
      );
    });

    testWidgets('«Personalizzato» without an address is a reason too', (
      tester,
    ) async {
      final http = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(tester, http: http);
      await _probeCard(tester, 'Personalizzato');
      expect(_runEnabled(tester), isFalse);
      expect(
        _text(tester, 'probe-disabled-reason'),
        'Personalizzato non ha un indirizzo: scrivilo in $kSettingsEngine, '
        'nel campo «Indirizzo» della sua card.',
      );
    });

    testWidgets('it is about the profile and the call selected in the '
        'preview', (tester) async {
      final http = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(tester, http: http);
      await _open(tester, ModelProfileId.research);
      await _pickCall(tester, 'Note');
      expect(
        _text(tester, 'probe-heading'),
        contains('Profilo Ricerca · Note'),
      );
      await _runProbe(tester);
      expect(http.sent['temperature'], 0.1);
      expect(
        _text(tester, 'probe-summary'),
        contains('Profilo Ricerca · Note'),
      );
    });

    testWidgets('a result stays about what it was run on', (tester) async {
      final http = _ProbeHttp(onPost: (_, _) => _probeReply());
      await _pumpProbe(tester, http: http);
      await _runProbe(tester);
      await _open(tester, ModelProfileId.agent);
      expect(_text(tester, 'probe-summary'), contains('Profilo Chat'));
    });

    testWidgets('a second probe replaces the first', (tester) async {
      var n = 0;
      final http = _ProbeHttp(
        onPost: (_, _) => _probeReply(tokens: 16 + n++ * 21, finish: 'stop'),
      );
      await _pumpProbe(tester, http: http);
      await _runProbe(tester);
      expect(_text(tester, 'probe-length'), contains('16'));
      await _runProbe(tester);
      expect(_text(tester, 'probe-length'), contains('37'));
      expect(find.byKey(const Key('probe-result')), findsOneWidget);
    });
  });

  group('i loghi dei modelli', () {
    testWidgets('each profile names its engine with the logo of its model; '
        'the background one answers per agent, without a logo', (tester) async {
      await _pump(tester);
      for (final id in ModelProfileId.values) {
        final row = _key('params-row-${id.name}');
        expect(
          find.descendant(
            of: row,
            matching: findModelLogo(ModelMaker.qwen, size: 14),
          ),
          id == ModelProfileId.background ? findsNothing : findsOneWidget,
          reason: id.name,
        );
      }
    });
  });
}
