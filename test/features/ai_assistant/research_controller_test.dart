import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/notification_service.dart'
    show scaffoldMessengerKey;
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelProfiles, ModelUse, ThinkingMode;
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_research.dart';
import 'package:brainiac_plus/features/ai_assistant/research/readable_page.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/ai_assistant/services/web_search_service.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../onboarding/wizard_test_utils.dart' show FixedSettings;

const _questionsReply =
    '{"questions": ["Quale state management?"], '
    '"queries": ["flutter state management 2026"]}';

/// A model that tells the three calls apart by the prompt: questions (JSON),
/// a note per page, the proposal.
String _reply(String prompt) {
  if (prompt.contains('"queries"')) return _questionsReply;
  if (prompt.contains('IRRILEVANTE')) return '- Riverpod 3 è stabile';
  return '```content\n- Usa Riverpod 3\n```\n'
      'MOTIVAZIONE:\n- Riverpod 3 è stabile [1]';
}

/// Ten tokens at 0.1 with the reasoning off: what a probe through the
/// adapter needs, whatever the profile says.
const _short = ModelParams(
  use: ModelUse.researchNote,
  thinking: ThinkingMode.off,
  temperature: 0.1,
  answerTokens: TokenLimit.limited(10),
);

/// A pipeline on fakes; its proposal is written under the request's project.
ResearchPipeline _pipeline({ResearchLlm? llm}) => ResearchPipeline(
  paramsFor: ModelParamsSource.fixed().call,
  llm: llm ?? (prompt, {required params, signal}) async => _reply(prompt),
  search: (q) async => const [
    SearchResult(
      title: 'Riverpod',
      url: 'https://riverpod.dev/docs',
      provider: 'searxng',
    ),
  ],
  fetch: (url) async => ReadablePage(url: url, title: 'Page', text: 'Testo'),
);

/// A model that never answers, until the research is cancelled.
ResearchLlm _stuckLlm({void Function(CancellationSignal?)? sawSignal}) =>
    (prompt, {required params, signal}) {
      sawSignal?.call(signal);
      final reply = Completer<String>();
      signal?.onCancel(() => reply.completeError(OllamaCancelledException()));
      return reply.future;
    };

/// The state the controller reaches once a research ended.
Future<ResearchState> _finished(ProviderContainer c) {
  final done = Completer<ResearchState>();
  c.listen(researchControllerProvider, (_, s) {
    if (!s.running && s.outcome != null && !done.isCompleted) done.complete(s);
  }, fireImmediately: true);
  return done.future;
}

/// A model that answers each call in one piece; the adapter reads it as a
/// stream, like the real client's.
class _FakeOllama extends OllamaService {
  final Future<String> Function(
    List<ChatMessage> messages,
    double? temperature,
    int? maxTokens,
    CancelToken? token,
  )
  onChat;
  _FakeOllama(this.onChat);

  /// What each call asked about reasoning, in order.
  final List<ThinkingMode> thinking = [];

  /// Why the last stream stopped, as the real client reports it.
  String? finish;

  @override
  String? get lastFinishReason => finish;

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    thinking.add(params.thinking);
    yield await onChat(
      messages,
      params.temperature,
      params.maxTokens,
      cancelToken,
    );
  }
}

/// A model whose reply the test feeds piece by piece, as the stream the real
/// client opens; cancelling the request token ends it like the real one does.
class _StreamingOllama extends OllamaService {
  final StreamController<String> pieces = StreamController<String>();
  CancelToken? token;
  int calls = 0;

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    calls++;
    token = cancelToken;
    final aborted = Completer<void>();
    unawaited(
      cancelToken?.whenCancel.then((_) {
        if (!aborted.isCompleted) aborted.complete();
      }),
    );
    final it = StreamIterator(pieces.stream);
    while (true) {
      final next = it.moveNext();
      final got = await Future.any([next, aborted.future.then((_) => false)]);
      if (aborted.isCompleted) throw OllamaCancelledException();
      if (!got) return;
      yield it.current;
    }
  }
}

void main() {
  late Directory proj;

  setUp(() {
    proj = Directory.systemTemp.createTempSync('research_controller');
    File('${proj.path}/.brainiac/rules.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('- Usa Provider');
  });
  tearDown(() => proj.deleteSync(recursive: true));

  ResearchRequest request({
    ContextField field = ContextField.rules,
    bool useNotebook = false,
    bool deep = false,
  }) => ResearchRequest(
    projectPath: proj.path,
    field: field,
    useNotebook: useNotebook,
    deep: deep,
  );

  ProviderContainer container(ResearchPipeline Function() build) {
    final c = ProviderContainer(
      overrides: [
        researchPipelineFactoryProvider.overrideWithValue((ref, r) => build()),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  group('controller', () {
    test('start runs it: running, then a proposal and generation 1', () async {
      final c = container(_pipeline);
      final states = <ResearchState>[];
      c.listen(researchControllerProvider, (_, s) => states.add(s));
      expect(c.read(researchControllerProvider).running, isFalse);
      expect(c.read(researchControllerProvider).generation, 0);

      final done = _finished(c);
      expect(
        c.read(researchControllerProvider.notifier).start(request()),
        null,
      );
      expect(c.read(researchControllerProvider).running, isTrue);
      expect(c.read(researchControllerProvider).outcome, isNull);

      final s = await done;
      expect(s.running, isFalse);
      expect(s.progress, isNull);
      expect(s.outcome!.kind, ResearchOutcomeKind.proposed);
      expect(s.generation, 1);
      expect(s.request!.projectPath, proj.path);
      // Progress reached the state on the way.
      final messages = [
        for (final st in states)
          if (st.progress != null) st.progress!.message,
      ];
      expect(messages, containsAll(['Domande', 'Cerco 1/1', 'Leggo 1/1']));
    });

    test('every model call of a research runs in a research scope', () async {
      final kinds = <ScopeKind?>[];
      final c = container(
        () => _pipeline(
          llm: (prompt, {required params, signal}) {
            kinds.add(InferenceScope.current?.kind);
            return Future.value(_reply(prompt));
          },
        ),
      );
      final done = _finished(c);
      c.read(researchControllerProvider.notifier).start(request());
      await done;

      expect(kinds, isNotEmpty);
      expect(kinds, everyElement(ScopeKind.research));
    });

    test('a second start while running says where it runs', () async {
      final c = container(() => _pipeline(llm: _stuckLlm()));
      final ctrl = c.read(researchControllerProvider.notifier);
      expect(ctrl.start(request()), isNull);

      final folder = proj.path.split(Platform.pathSeparator).last;
      expect(ctrl.start(request()), "C'è già una ricerca in corso su $folder");
      // The refused one changed nothing.
      expect(c.read(researchControllerProvider).running, isTrue);
      expect(c.read(researchControllerProvider).generation, 0);

      final done = _finished(c);
      ctrl.cancel();
      await done;
    });

    test('cancel during a slow model ends it as cancelled', () async {
      final c = container(() => _pipeline(llm: _stuckLlm()));
      final ctrl = c.read(researchControllerProvider.notifier);
      final done = _finished(c);
      expect(ctrl.start(request()), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(researchControllerProvider).running, isTrue);

      ctrl.cancel();
      final s = await done;
      expect(s.outcome!.kind, ResearchOutcomeKind.cancelled);
      expect(s.running, isFalse);
      expect(s.generation, 1);
    });

    test('cancel with nothing running does nothing', () {
      final c = container(_pipeline);
      c.read(researchControllerProvider.notifier).cancel();
      final s = c.read(researchControllerProvider);
      expect(s.running, isFalse);
      expect(s.outcome, isNull);
      expect(s.generation, 0);
    });

    test('after one ended a new one starts, with its own generation', () async {
      final c = container(_pipeline);
      final ctrl = c.read(researchControllerProvider.notifier);
      await (() {
        final first = _finished(c);
        ctrl.start(request());
        return first;
      })();
      expect(c.read(researchControllerProvider).generation, 1);

      // A new run clears the old outcome while it works.
      expect(ctrl.start(request(field: ContextField.description)), isNull);
      final during = c.read(researchControllerProvider);
      expect(during.running, isTrue);
      expect(during.outcome, isNull);
      expect(during.request!.field, ContextField.description);

      while (c.read(researchControllerProvider).running) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(c.read(researchControllerProvider).generation, 2);
    });

    test(
      'dismiss clears a finished outcome and keeps the generation',
      () async {
        final c = container(_pipeline);
        final ctrl = c.read(researchControllerProvider.notifier);
        final done = _finished(c);
        ctrl.start(request());
        await done;

        ctrl.dismiss();
        final s = c.read(researchControllerProvider);
        expect(s.outcome, isNull);
        expect(s.running, isFalse);
        expect(s.isFor(proj.path, ContextField.rules), isFalse);
        expect(s.generation, 1);
      },
    );

    test('dismiss does not stop a research that is running', () async {
      final c = container(() => _pipeline(llm: _stuckLlm()));
      final ctrl = c.read(researchControllerProvider.notifier);
      ctrl.start(request());
      ctrl.dismiss();
      expect(c.read(researchControllerProvider).running, isTrue);
      final done = _finished(c);
      ctrl.cancel();
      await done;
    });

    test('isFor matches project, field and (by slug) skill', () async {
      final c = container(() => _pipeline(llm: _stuckLlm()));
      final ctrl = c.read(researchControllerProvider.notifier);
      expect(
        c.read(researchControllerProvider).isFor(proj.path, ContextField.rules),
        isFalse,
        reason: 'nothing has run yet',
      );

      ctrl.start(
        ResearchRequest(
          projectPath: proj.path,
          field: ContextField.skill,
          skill: 'Deploy Fly',
        ),
      );
      final s = c.read(researchControllerProvider);
      expect(s.isFor(proj.path, ContextField.skill, skill: 'Deploy Fly'), true);
      expect(s.isFor(proj.path, ContextField.skill, skill: 'deploy-fly'), true);
      expect(s.isFor(proj.path, ContextField.skill, skill: 'other'), isFalse);
      expect(s.isFor(proj.path, ContextField.skill), isFalse);
      expect(s.isFor(proj.path, ContextField.rules), isFalse);
      expect(
        s.isFor('/elsewhere', ContextField.skill, skill: 'deploy-fly'),
        isFalse,
      );

      final done = _finished(c);
      ctrl.cancel();
      await done;
    });

    test('a pipeline that cannot be built is a reason, not a throw', () {
      final c = ProviderContainer(
        overrides: [
          researchPipelineFactoryProvider.overrideWithValue(
            (ref, r) => throw StateError('no model'),
          ),
        ],
      );
      addTearDown(c.dispose);
      final reason = c
          .read(researchControllerProvider.notifier)
          .start(request());
      expect(reason, isNotNull);
      expect(reason, contains('no model'));
      expect(c.read(researchControllerProvider).running, isFalse);
    });

    test('a container disposed mid-research cancels it quietly', () async {
      CancellationSignal? seen;
      final c = ProviderContainer(
        overrides: [
          researchPipelineFactoryProvider.overrideWithValue(
            (ref, r) => _pipeline(llm: _stuckLlm(sawSignal: (s) => seen = s)),
          ),
        ],
      );
      c.read(researchControllerProvider.notifier).start(request());
      await Future<void>.delayed(Duration.zero);
      expect(seen, isNotNull);

      c.dispose();
      // The pipeline ends after the dispose; setting state then would throw.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(seen!.isCancelled, isTrue);
    });
  });

  group('snackbar', () {
    Future<ProviderContainer> host(WidgetTester t, ResearchLlm? llm) async {
      final c = container(() => _pipeline(llm: llm));
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            scaffoldMessengerKey: scaffoldMessengerKey,
            home: const Scaffold(body: SizedBox()),
          ),
        ),
      );
      return c;
    }

    testWidgets('a research that ends tells the user, wherever they are', (
      t,
    ) async {
      final c = await host(t, null);
      final done = _finished(c);
      c.read(researchControllerProvider.notifier).start(request());
      await done;
      await t.pump();
      expect(
        find.text('Approfondisci Regole: Proposta pronta: 1 fonte'),
        findsOneWidget,
      );
    });

    testWidgets('what went wrong without stopping it is in the snackbar '
        'too', (t) async {
      final c = await host(
        t,
        (prompt, {required params, signal}) async =>
            prompt.contains('"queries"') ? 'boh' : _reply(prompt),
      );
      final done = _finished(c);
      c.read(researchControllerProvider.notifier).start(request());
      await done;
      await t.pump();
      expect(
        find.text('Approfondisci Regole: Proposta pronta: 1 fonte'),
        findsOneWidget,
      );
      expect(
        find.text('Il modello non ha dato domande: cerco «Usa Provider»'),
        findsOneWidget,
      );
    });

    testWidgets('a cancelled one is silent', (t) async {
      final c = await host(t, _stuckLlm());
      final done = _finished(c);
      final ctrl = c.read(researchControllerProvider.notifier);
      ctrl.start(request());
      await t.pump();
      ctrl.cancel();
      final s = await done;
      await t.pump();
      expect(s.outcome!.kind, ResearchOutcomeKind.cancelled);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('default pipeline', () {
    test("talks to the app's model through the app's gate", () async {
      final gate = InferenceGate();
      var busyDuringCall = false;
      String? prompt;
      final c = ProviderContainer(
        overrides: [
          inferenceGateProvider.overrideWithValue(gate),
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(const ExtendedAppSettings()),
          ),
          llmClientProvider.overrideWithValue(
            _FakeOllama((messages, _, _, _) async {
              busyDuringCall = gate.busy;
              prompt = messages.single.content;
              return 'fatto';
            }),
          ),
        ],
      );
      addTearDown(c.dispose);
      final built = c.read(Provider((ref) => defaultPipeline(ref, request())));

      expect(await built.llm('domanda', params: _short), 'fatto');
      expect(prompt, 'domanda');
      expect(busyDuringCall, isTrue);
      expect(gate.busy, isFalse);
      expect(
        built.notebook,
        isNull,
        reason: 'NotebookLM is only asked for when the request says so',
      );
    });

    group('the profile of the research', () {
      ProviderContainer app(ExtendedAppSettings settings) {
        final c = ProviderContainer(
          overrides: [
            inferenceGateProvider.overrideWithValue(InferenceGate()),
            extendedSettingsProvider.overrideWith(
              (ref) => FixedSettings(settings),
            ),
            llmClientProvider.overrideWithValue(
              _FakeOllama((_, _, _, _) async => 'x'),
            ),
          ],
        );
        addTearDown(c.dispose);
        return c;
      }

      ExtendedAppSettings withResearch(Map<String, Object?> research) =>
          ExtendedAppSettings(
            modelProfiles: ModelProfiles.fromJson({
              'v': 1,
              'profiles': {'research': research},
            }),
          );

      test('research calls send the profile\'s thinking; defaults are off, '
          'and the numbers are the ones the pipeline used to write', () {
        final c = app(const ExtendedAppSettings());
        final built = c.read(
          Provider((ref) => defaultPipeline(ref, request())),
        );

        for (final (use, temperature, tokens) in [
          (ModelUse.researchQuestions, 0.2, 600),
          (ModelUse.researchNote, 0.1, 400),
          (ModelUse.researchCompose, 0.3, 3000),
          (ModelUse.researchAudit, 0.1, 3000),
          (ModelUse.researchContext, 0.1, 600),
        ]) {
          final p = built.paramsFor(use);
          expect(p.use, use);
          expect(p.thinking, ThinkingMode.off, reason: '$use');
          expect(p.temperature, temperature, reason: '$use');
          expect(p.maxTokens, tokens, reason: '$use');
        }
      });

      test('the profile is read at every call: a change in the settings '
          'moves the next one of the same pipeline', () async {
        final c = app(const ExtendedAppSettings());
        final built = c.read(
          Provider((ref) => defaultPipeline(ref, request())),
        );
        expect(
          built.paramsFor(ModelUse.researchNote).thinking,
          ThinkingMode.off,
        );

        await c
            .read(extendedSettingsProvider.notifier)
            .setSettings(withResearch({'thinking': 'on'}));

        expect(
          built.paramsFor(ModelUse.researchNote).thinking,
          ThinkingMode.on,
        );
        expect(built.paramsFor(ModelUse.researchNote).maxTokens, 400 + 4096);
      });

      test('the ceiling of the whole research is the profile\'s, read when '
          'the research starts', () {
        expect(
          app(
            const ExtendedAppSettings(),
          ).read(Provider((ref) => defaultPipeline(ref, request()))).ceiling,
          const Duration(minutes: 15),
        );
        expect(
          app(
            withResearch({'researchCeilingMin': 30}),
          ).read(Provider((ref) => defaultPipeline(ref, request()))).ceiling,
          const Duration(minutes: 30),
        );
      });

      test('the profile\'s time limit reaches the call: the transport stops '
          'the reply, the research keeps what arrived', () {
        final c = app(withResearch({'timeLimitSec': 120}));
        final built = c.read(
          Provider((ref) => defaultPipeline(ref, request())),
        );
        expect(
          built.paramsFor(ModelUse.researchCompose).timeLimit,
          const Duration(seconds: 120),
        );
      });
    });

    test('wires NotebookLM with the shared notebooks when the request asks '
        'for it', () async {
      final c = ProviderContainer(
        overrides: [
          inferenceGateProvider.overrideWithValue(InferenceGate()),
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(
              const ExtendedAppSettings(researchSharedNotebooks: ['lib-a']),
            ),
          ),
          llmClientProvider.overrideWithValue(
            _FakeOllama((_, _, _, _) async => 'x'),
          ),
        ],
      );
      addTearDown(c.dispose);

      final built = c.read(
        Provider((ref) => defaultPipeline(ref, request(useNotebook: true))),
      );

      final notebook = built.notebook;
      expect(notebook, isA<NotebookLmResearch>());
      expect((notebook! as NotebookLmResearch).sharedNotebookIds, ['lib-a']);
    });
  });

  group('gated model call', () {
    test('holds the GPU gate for the call, then lets it go', () async {
      final gate = InferenceGate();
      final seen = <String, Object?>{};
      final llm = gatedResearchLlm(
        gate,
        _FakeOllama((messages, temperature, maxTokens, token) async {
          seen['busy'] = gate.busy;
          seen['role'] = messages.single.role;
          seen['prompt'] = messages.single.content;
          seen['temperature'] = temperature;
          seen['maxTokens'] = maxTokens;
          seen['token'] = token;
          return 'risposta';
        }),
      );
      expect(gate.busy, isFalse);
      expect(
        await llm(
          'ciao',
          params: const ModelParams(
            use: ModelUse.researchCompose,
            thinking: ThinkingMode.off,
            temperature: 0.3,
            answerTokens: TokenLimit.limited(50),
          ),
        ),
        'risposta',
      );
      expect(seen['busy'], isTrue);
      expect(seen['role'], 'user');
      expect(seen['prompt'], 'ciao');
      expect(seen['temperature'], 0.3);
      expect(seen['maxTokens'], 50);
      expect(seen['token'], isA<CancelToken>());
      expect(gate.busy, isFalse);
    });

    test('sends the parameters it is given, untouched: the reasoning is the '
        'profile\'s choice, not a line here', () async {
      final model = _FakeOllama((_, _, _, _) async => 'ok');
      final llm = gatedResearchLlm(InferenceGate(), model);
      await llm('a', params: _short);
      await llm('b', params: _short.copyWith(thinking: ThinkingMode.on));
      await llm(
        'c',
        params: _short.copyWith(thinking: ThinkingMode.engineDefault),
      );
      expect(model.thinking, [
        ThinkingMode.off,
        ThinkingMode.on,
        ThinkingMode.engineDefault,
      ]);
    });

    test('a call with no limit sends no length at all', () async {
      final seen = <int?>[];
      final llm = gatedResearchLlm(
        InferenceGate(),
        _FakeOllama((_, _, maxTokens, _) async {
          seen.add(maxTokens);
          return 'ok';
        }),
      );
      await llm('a', params: _short);
      await llm(
        'b',
        params: _short.copyWith(answerTokens: TokenLimit.unlimited),
      );
      expect(seen, [10, null]);
    });

    group('a model that spends the whole budget reasoning', () {
      test('an empty answer cut by the budget says so, for the pipeline to '
          'ask again', () async {
        final gate = InferenceGate();
        final model = _FakeOllama((_, _, _, _) async => '<think>penso…')
          ..finish = 'length';
        await expectLater(
          gatedResearchLlm(gate, model)('x', params: _short),
          throwsA(isA<ResearchOutOfTokens>()),
        );
        expect(gate.busy, isFalse);
      });

      test('an empty answer that ended on its own is just empty', () async {
        final model = _FakeOllama((_, _, _, _) async => '<think>penso</think>')
          ..finish = 'stop';
        expect(
          await gatedResearchLlm(InferenceGate(), model)('x', params: _short),
          isEmpty,
        );
      });

      test('an empty answer that the app stopped itself (time limit, a '
          'loop) is just empty: more tokens would not help', () async {
        for (final why in ['time_limit', 'repetition']) {
          final model = _FakeOllama((_, _, _, _) async => '<think>penso…')
            ..finish = why;
          expect(
            await gatedResearchLlm(InferenceGate(), model)('x', params: _short),
            isEmpty,
            reason: why,
          );
        }
      });

      test('an answer cut by the budget is still an answer', () async {
        final model = _FakeOllama((_, _, _, _) async => '{"queries": ["a"')
          ..finish = 'length';
        expect(
          await gatedResearchLlm(InferenceGate(), model)('x', params: _short),
          '{"queries": ["a"',
        );
      });
    });

    test('lets the gate go when the call fails', () async {
      final gate = InferenceGate();
      final llm = gatedResearchLlm(
        gate,
        _FakeOllama((_, _, _, _) async => throw OllamaException('down')),
      );
      await expectLater(
        llm('x', params: _short),
        throwsA(isA<OllamaException>()),
      );
      expect(gate.busy, isFalse);
    });

    test('cancelling the research aborts the request', () async {
      final gate = InferenceGate();
      CancelToken? token;
      final llm = gatedResearchLlm(
        gate,
        _FakeOllama((_, _, _, t) {
          token = t;
          final reply = Completer<String>();
          t!.whenCancel.then(
            (_) => reply.completeError(OllamaCancelledException()),
          );
          return reply.future;
        }),
      );
      final signal = CancellationSignal();
      final call = llm('x', params: _short, signal: signal);
      final failed = expectLater(
        call,
        throwsA(isA<OllamaCancelledException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(gate.busy, isTrue);
      expect(token!.isCancelled, isFalse);

      signal.cancel();
      await failed;
      expect(token!.isCancelled, isTrue);
      expect(gate.busy, isFalse);
    });

    testWidgets('a model silent for 120 s is a timeout, not a cancel', (
      t,
    ) async {
      final gate = InferenceGate();
      final model = _StreamingOllama();
      final pipeline = ResearchPipeline(
        paramsFor: ModelParamsSource.fixed().call,
        llm: gatedResearchLlm(gate, model),
        search: (q) async => const [],
        fetch: (url) async => ReadablePage(url: url, title: '', text: ''),
      );
      final run = pipeline.run(request(), signal: CancellationSignal());

      await t.pump(const Duration(seconds: 119));
      expect(gate.busy, isTrue, reason: 'still waiting for the model');
      await t.pump(const Duration(seconds: 2));
      final out = await run;
      expect(out.kind, ResearchOutcomeKind.timedOut);
      expect(out.message, 'Il modello non ha risposto in tempo');
      expect(gate.busy, isFalse);
    });

    testWidgets('a reply that keeps arriving is not cut however long it '
        'takes: the limit is between chunks', (t) async {
      final model = _StreamingOllama();
      final llm = gatedResearchLlm(InferenceGate(), model);
      final reply = llm('x', params: _short);

      // Five pieces, 100 s apart: 500 s in all, never 120 s of silence.
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(seconds: 100));
        model.pieces.add('p$i;');
        await t.pump();
      }
      await model.pieces.close();
      await t.pump();

      expect(await reply, 'p0;p1;p2;p3;p4;');
      expect(model.token!.isCancelled, isFalse);
    });

    testWidgets('a reply that stalls between chunks is cut 120 s after the '
        'last one', (t) async {
      final gate = InferenceGate();
      final model = _StreamingOllama();
      final llm = gatedResearchLlm(gate, model);
      final reply = llm('x', params: _short);
      final failed = expectLater(
        reply,
        throwsA(isA<OllamaCancelledException>()),
      );

      await t.pump(const Duration(seconds: 100));
      model.pieces.add('mezza ');
      await t.pump(const Duration(seconds: 119));
      expect(model.token!.isCancelled, isFalse, reason: 'the clock restarted');
      expect(gate.busy, isTrue);

      await t.pump(const Duration(seconds: 2));
      await failed;
      expect(model.token!.isCancelled, isTrue);
      expect(gate.busy, isFalse);
    });

    testWidgets('a stall ends the research as timedOut, not cancelled', (
      t,
    ) async {
      final model = _StreamingOllama();
      final pipeline = ResearchPipeline(
        paramsFor: ModelParamsSource.fixed().call,
        llm: gatedResearchLlm(InferenceGate(), model),
        search: (q) async => const [],
        fetch: (url) async => ReadablePage(url: url, title: '', text: ''),
      );
      final run = pipeline.run(request(), signal: CancellationSignal());
      await t.pump(const Duration(seconds: 50));
      model.pieces.add('{"questions": ["a"], "queri');
      await t.pump(const Duration(seconds: 121));

      final out = await run;
      expect(out.kind, ResearchOutcomeKind.timedOut);
      expect(out.message, 'Il modello non ha risposto in tempo');
    });

    test('the limit is an argument', () async {
      final model = _StreamingOllama();
      final llm = gatedResearchLlm(
        InferenceGate(),
        model,
        idleTimeout: const Duration(milliseconds: 40),
      );
      await expectLater(
        llm('x', params: _short),
        throwsA(isA<OllamaCancelledException>()),
      );
    });

    group('one inference at a time', () {
      test('waits for a chat that holds the gate, then goes', () async {
        final gate = InferenceGate()..enter(); // the chat is answering
        final model = _StreamingOllama();
        final call = gatedResearchLlm(gate, model)('x', params: _short);

        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(model.calls, 0, reason: 'the model is not asked while busy');
        expect(gate.waiting, 1);

        gate.leave(); // the chat is done
        await Future<void>.delayed(Duration.zero);
        expect(model.calls, 1);
        expect(gate.busy, isTrue, reason: 'the research holds it now');
        expect(gate.waiting, 0);

        model.pieces.add('fatto');
        await model.pieces.close();
        expect(await call, 'fatto');
        expect(gate.busy, isFalse);
      });

      test('a call that finds the gate free does not wait', () async {
        final gate = InferenceGate();
        final model = _StreamingOllama();
        final call = gatedResearchLlm(gate, model)('x', params: _short);
        await Future<void>.delayed(Duration.zero);
        expect(model.calls, 1);
        model.pieces.add('ok');
        await model.pieces.close();
        expect(await call, 'ok');
      });

      test('Stop while it waits ends it as cancelled, never asking the '
          'model', () async {
        final gate = InferenceGate()..enter();
        final model = _StreamingOllama();
        final signal = CancellationSignal();
        final pipeline = ResearchPipeline(
          paramsFor: ModelParamsSource.fixed().call,
          llm: gatedResearchLlm(gate, model),
          search: (q) async => const [],
          fetch: (url) async => ReadablePage(url: url, title: '', text: ''),
        );
        final run = pipeline.run(request(), signal: signal);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(gate.waiting, 1);

        signal.cancel();
        final out = await run;
        expect(out.kind, ResearchOutcomeKind.cancelled);
        expect(model.calls, 0);
        expect(gate.waiting, 0);
        expect(
          gate.busy,
          isTrue,
          reason: "the chat's hold is not the research's to release",
        );
        gate.leave();
        expect(gate.busy, isFalse);
      });

      test('a background agent still waits for the research', () async {
        final gate = InferenceGate();
        final model = _StreamingOllama();
        final call = gatedResearchLlm(gate, model)('x', params: _short);
        await Future<void>.delayed(Duration.zero);

        var agentRan = false;
        final agent = gate.whenIdle().then((_) => agentRan = true);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(agentRan, isFalse);

        model.pieces.add('ok');
        await model.pieces.close();
        await call;
        await agent;
        expect(agentRan, isTrue);
      });

      testWidgets('the idle limit starts when the model does, not while the '
          'research waits for the chat', (t) async {
        final gate = InferenceGate()..enter();
        final model = _StreamingOllama();
        final call = gatedResearchLlm(gate, model)('x', params: _short);

        await t.pump(const Duration(minutes: 10)); // a long chat answer
        gate.leave();
        await t.pump();
        expect(model.calls, 1);
        expect(model.token!.isCancelled, isFalse);

        await t.pump(const Duration(seconds: 100));
        model.pieces.add('ok');
        await model.pieces.close();
        await t.pump();
        expect(await call, 'ok');
        expect(model.token!.isCancelled, isFalse);
      });
    });

    group('reasoning', () {
      Future<String> reply(String raw) async {
        final model = _StreamingOllama();
        final llm = gatedResearchLlm(InferenceGate(), model);
        final call = llm('x', params: _short);
        await Future<void>.delayed(Duration.zero);
        model.pieces.add(raw);
        await model.pieces.close();
        return call;
      }

      test('a think block never reaches the parsers', () async {
        expect(
          await reply('<think>{"questions": ["falso"]}</think>{"queries": []}'),
          '{"queries": []}',
        );
      });

      test('the reasoning the client folds back in is dropped too', () async {
        expect(await reply('<think>penso'), isEmpty);
        expect(await reply('<think>penso</think>risposta'), 'risposta');
      });

      test('a reply without reasoning is returned as it is', () async {
        expect(await reply('  - Usa Riverpod 3'), '  - Usa Riverpod 3');
      });

      test('a stream that carries nothing is an empty reply', () async {
        final model = _StreamingOllama();
        final call = gatedResearchLlm(InferenceGate(), model)(
          'x',
          params: _short,
        );
        final failed = expectLater(
          call,
          throwsA(isA<OllamaEmptyReplyException>()),
        );
        await Future<void>.delayed(Duration.zero);
        await model.pieces.close();
        await failed;
      });

      test('the questions are read from after the think block', () async {
        final queries = <String>[];
        final model = _StreamingOllama();
        final pipeline = ResearchPipeline(
          paramsFor: ModelParamsSource.fixed().call,
          llm: gatedResearchLlm(InferenceGate(), model),
          search: (q) async {
            queries.add(q);
            return const [];
          },
          fetch: (url) async => ReadablePage(url: url, title: '', text: ''),
        );
        final run = pipeline.run(request());
        await Future<void>.delayed(Duration.zero);
        model.pieces.add(
          '<think>{"questions": ["falso"], "queries": ["sbagliata"]}</think>',
        );
        model.pieces.add('{"questions": ["vera"], "queries": ["giusta"]}');
        await model.pieces.close();
        await run;
        expect(queries, ['giusta']);
      });
    });
  });
}
