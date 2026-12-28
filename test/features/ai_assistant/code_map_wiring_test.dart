import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/core/instagram/instagram_api.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_desk.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_outbox.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_providers.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_publisher.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_providers.dart';
import 'package:brainiac_plus/core/seo/io/seo_machine.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/connections/seo/seo_providers.dart';
import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/code_map_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_graph_access.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_instagram.dart';

// F7 spec §4.1, §3.6, D14, D15 (commit 7): the code map wired into the
// chat's runner and the background queue. The runner asks for the map at
// the start of a new run and never watches the scan (F7-ENG-01); the tool
// keeps itself fresh from the app's writes, whoever made them (F7-ENG-02).

const _on = CodeMapFeatures(brief: true, tool: true);
const _all = CodeMapFeatures(brief: true, tool: true, plannerMap: true);

String _call(Map<String, Object?> json) => '```tool\n${jsonEncode(json)}\n```';
String _map(String path) => _call({'tool': 'code_map', 'path': path});
const _addImport = "import 'b.dart';\nclass A {}\n";

/// One call to the model: what it was sent.
class _Call {
  _Call(this.index, this.messages, this.tools, this.params);
  final int index;
  final List<ChatMessage> messages;
  final List<Map<String, dynamic>>? tools;

  /// What the call asked the model for (the profile's, resolved).
  final ModelParams params;

  String get system => messages.first.content;

  /// Everything in the conversation, flattened.
  String get transcript => messages.map((m) => m.content).join('\n');

  /// Replies the model already gave in this conversation.
  int get turns => messages.where((m) => m.role == 'assistant').length;
}

/// The model, under the transport: answers from [reply], by call.
class _Model extends OllamaService {
  _Model(this.reply, {super.baseUrl});
  final String Function(_Call call) reply;
  final calls = <_Call>[];

  /// Runs before call N is answered: what happens while the run works.
  void Function(int index)? before;

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    final call = _Call(calls.length, List.of(messages), tools, params);
    before?.call(call.index);
    calls.add(call);
    return reply(call);
  }
}

/// A scanner that reads on this isolate and counts its scans. [delay]
/// holds each result back; [versions] stands for the disk, one list of
/// files per scan (the last one repeats).
class _Scanner extends SourceGraphScanner {
  _Scanner({this.delay, this.versions}) : super(inIsolate: false);
  final Duration? delay;
  final List<List<String>>? versions;
  var starts = 0;

  @override
  SourceScan start(
    String projectRoot, {
    int maxFiles = SourceGraph.defaultMaxFiles,
  }) {
    final n = starts++;
    final at = DateTime.now().toUtc();
    final vs = versions;
    SourceGraph graph() => vs == null
        ? scanSourceGraphSync(projectRoot, maxFiles: maxFiles)
        : SourceGraph.build(
            root: projectRoot,
            files: vs[math.min(n, vs.length - 1)],
            packageName: null,
            readDart: (_) => '',
            scannedAt: at,
          );
    final wait = delay;
    final result = wait == null
        ? Future.sync(graph)
        : Future.delayed(wait, graph);
    // As the real one: a folder that cannot be read is the scan's error.
    return _Scan(
      result.onError<FileSystemException>(
        (e, _) => throw SourceScanException.of(e),
      ),
    );
  }
}

class _Scan implements SourceScan {
  _Scan(this.result);
  @override
  final Future<SourceGraph> result;
  @override
  bool get isCancelled => false;
  @override
  void cancel() {}
}

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

class _SilentNotifier implements SystemNotifier {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {}
}

Set<String> _names(List<Map<String, dynamic>> schemas) => {
  for (final s in schemas) (s['function'] as Map)['name'] as String,
};

void main() {
  // The chat's runner watches the MCP connection, which reads the
  // settings store: a binding and an empty store.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late String root;
  late Directory checkpoints;
  late FakeInstagram meta;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    meta = FakeInstagram(key: kFakeInstagramKey);
    home = Directory.systemTemp.createTempSync('code_map_wiring');
    root = p.normalize(Directory('${home.path}/rete7').absolute.path);
    Directory(root).createSync();
    checkpoints = Directory('${home.path}/checkpoints')..createSync();
  });
  tearDown(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  void seed() {
    File('$root/lib/a.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('class A {}\n');
    File('$root/lib/b.dart').writeAsStringSync('class B {}\n');
  }

  /// The app's providers, fakes only at the edges: the model, the scan,
  /// the task store, the memory, the notifications, the decision engine.
  ProviderContainer app(
    _Model llm, {
    String? project,
    // Null: the real provider, the Agente and Sfondo profiles' switches.
    CodeMapFeatures? features = _on,
    SourceGraphScanner? scanner,
    AgentMode mode = AgentMode.agent,
  }) {
    final c = ProviderContainer(
      overrides: [
        // No real decision engine from a test: Rizzo may be up here.
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        ollamaServiceProvider.overrideWithValue(llm),
        llmClientForAgentProvider.overrideWith((ref, _) => llm),
        // No SEO tool from this machine: Node may be installed here.
        seoMachineProvider.overrideWithValue(
          SeoMachine(
            home: '/nonexistent',
            runner: const SystemProcessRunner(),
            pathEnv: '',
            exists: (_) => false,
          ),
        ),
        activeProjectProvider.overrideWith((ref) => project),
        agentModeProvider.overrideWith((ref) => mode),
        if (features != null)
          codeMapFeaturesProvider.overrideWith((ref, _) => features),
        sourceGraphScannerProvider.overrideWithValue(scanner ?? _Scanner()),
        workspaceScannerProvider.overrideWithValue(WorkspaceScanner(home.path)),
        // WhatsApp della home di prova (mai collegato): lo strumento non
        // dipende da questa macchina.
        whatsappDeskProvider.overrideWithValue(
          WhatsappDesk(
            store: WhatsappStore(home.path),
            outbox: WhatsappOutbox(home.path),
            clientFor: (k) => OpenWaClient(apiKey: k),
          ),
        ),
        // Nor Instagram: a home of its own and a Meta made up.
        instagramHomeProvider.overrideWithValue(home.path),
        instagramApiProvider.overrideWithValue(
          (key) => InstagramApi(key: key, open: meta.open),
        ),
        instagramWaitProvider.overrideWithValue((_) async {}),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
        backgroundCheckpointRootProvider.overrideWithValue(() => checkpoints),
        systemNotifierProvider.overrideWithValue(_SilentNotifier()),
        autopilotLimitsProvider.overrideWithValue(
          const AutopilotLimits(enabled: false),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  /// Waits (in real time: files, a shell) until the queued task is over.
  Future<BackgroundTask> settle(ProviderContainer c) async {
    final until = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final tasks = c.read(backgroundAgentQueueProvider).tasks;
      if (tasks.isNotEmpty && !tasks.single.isActive) return tasks.single;
    }
    fail('the background task never finished');
  }

  group('the chat\'s runner (F7-ENG-01)', () {
    // Spec 2026-11-23 scheda col titolo enorme (PW-BG-TAB, DEV B+): the
    // chat's browser asks with a card before closing a tab.
    test('the chat\'s browser asks before closing a huge-title tab', () async {
      final c = app(_Model((_) => 'Ciao.'));
      final browser = c.read(agentRunnerProvider).executor.browser!;
      final broker = c.read(interactionBrokerProvider)..addViewer();
      final asked = browser.confirmCloseTabs!(['evil.test']);
      await Future<void>.delayed(Duration.zero);
      expect(broker.pending.single.title, contains('evil.test'));
      broker.cancel(broker.pending.single.id);
      expect(await asked, isNull);
    });

    // Spec 2026-12-28-instagram-publishing: from the words of the chat to the
    // post, past the person's yes and never past their no.
    test('Instagram comes with a connected profile, and publishes only on the '
        'person\'s yes', () async {
      seed();
      writeFakeVideo(Directory(root), 'reel.mp4', bytes: fakeVideo());
      final publish = _call({
        'tool': 'instagram',
        'action': 'publish',
        'path': 'reel.mp4',
        'account': 'casa.di.prova',
        'content': 'Guarda',
      });
      final llm = _Model((call) => call.turns == 0 ? publish : 'Fatto.');
      final c = app(llm, project: root);
      expect(c.read(agentRunnerProvider).executor.instagram, isNull);
      await c.read(instagramLinkProvider.notifier).connect(kFakeInstagramKey);
      final broker = c.read(interactionBrokerProvider)..addViewer();

      Future<AgentRunResult> ask(ApprovalScope answer) async {
        final run = c.read(agentRunnerProvider).run('pubblica il reel');
        while (broker.pending.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(meta.prepared, isEmpty);
        final card = broker.pending.single;
        expect(card.title, 'pubblicare questo reel su @casa.di.prova');
        broker.answer(card.id, InteractionAnswer(approval: answer));
        return run;
      }

      final no = (await ask(ApprovalScope.never)).steps.first.results.single;
      expect(no.ok, isFalse);
      expect(meta.prepared, isEmpty);
      final yes = (await ask(ApprovalScope.once)).steps.first.results.single;
      expect(yes.output, startsWith('Pubblicato su @casa.di.prova: reel'));
      expect(meta.public.single.body['caption'], 'Guarda');
      expect(_names(llm.calls.first.tools!), contains('instagram'));
      await pumpEventQueue();
    });

    test('agentRunnerProvider watches nothing of the map: a rescan, a '
        'write and a new memory leave the same runner', () async {
      seed();
      final c = app(_Model((_) => 'Ciao.'), project: root);
      final built = <AgenticRunner>[];
      c.listen<AgenticRunner>(
        agentRunnerProvider,
        (_, next) => built.add(next),
        fireImmediately: true,
      );

      final source = projectSourceGraphProvider(root);
      final look = c.listen(source, (_, _) {});
      await c.read(source.future);
      c.refresh(source);
      await c.read(source.future);
      c.read(sourceChangesProvider).wroteFile('$root/lib/a.dart');
      c.invalidate(knowledgeGraphProvider);
      c.invalidate(runTouchesProvider);
      // Past the scan's pause after a write: it read the project again.
      await Future<void>.delayed(const Duration(milliseconds: 700));
      look.close();
      expect(built, hasLength(1));

      // One of today's dependencies: the test does see a rebuild.
      c.read(agentModeProvider.notifier).state = AgentMode.plan;
      await Future<void>.delayed(Duration.zero);
      expect(built, hasLength(2));
    });

    test('a new graph mid-run: the same run maps and lists projects, and '
        'its runner is still the provider\'s', () async {
      seed();
      final scanner = _Scanner(
        versions: [
          ['lib/a.dart', 'lib/b.dart'],
          ['lib/a.dart', 'lib/b.dart', 'lib/new.dart'],
        ],
      );
      late ProviderContainer c;
      final llm =
          _Model(
              (call) => switch (call.index) {
                0 => _map('lib'),
                1 =>
                  '${_map('lib')}\n'
                      '${_call({'tool': 'projects', 'action': 'list'})}',
                _ => 'Fatto.',
              },
            )
            ..before = (i) {
              if (i != 1) return;
              // While the run works, the app writes a file: the scan
              // reads the project again and emits a new graph.
              File('$root/lib/new.dart').writeAsStringSync('class N {}\n');
              c.read(sourceChangesProvider).wroteFile('$root/lib/new.dart');
            };
      c = app(llm, project: root, scanner: scanner);
      final runner = c.read(agentRunnerProvider);
      final result = await runner.run('mappa il progetto');

      expect(scanner.starts, greaterThanOrEqualTo(2));
      expect(result.steps[0].results.single.output, isNot(contains('new')));
      final second = result.steps[1].results;
      expect(second.map((r) => r.ok), [true, true]);
      expect(second.first.output, contains('lib/new.dart'));
      expect(c.read(agentRunnerProvider), same(runner));
    });

    test('the first send after a project is opened has the CODE MAP, when '
        'its scan comes within 2 s', () async {
      seed();
      final scanner = _Scanner(delay: const Duration(milliseconds: 300));
      final llm = _Model((_) => 'Ciao.');
      final c = app(
        llm,
        scanner: scanner,
        features: const CodeMapFeatures(brief: true),
      );
      c.read(activeProjectProvider.notifier).state = root;
      await c.read(agentRunnerProvider).run('cosa c\'è qui?');

      final system = llm.calls.single.system;
      final toolchain = RegExp(r'\nToolchain: [^\n]*\n').firstMatch(system)!;
      expect(system.substring(toolchain.end), startsWith('CODE MAP'));
      expect(system, contains('- lib/a.dart'));
      expect(system, isNot(contains('(code map not ready at start)')));
      expect(scanner.starts, 1);
    });

    test('as shipped: no code_map in the runner nor in what it sends, and '
        'the list of files in the context', () async {
      seed();
      final scanner = _Scanner();
      final llm = _Model((_) => 'Ciao.');
      final c = app(
        llm,
        project: root,
        features: CodeMapFeatures.shipped,
        scanner: scanner,
      );
      final runner = c.read(agentRunnerProvider);
      expect(runner.executor.codeMap, isNull);
      await runner.run('ciao');

      final call = llm.calls.single;
      expect(
        _names(call.tools!),
        _names(
          // La chat offre anche `phone` (il selettore PC/telefono), il
          // `browser` (spec 2026-11-18) e, in un progetto, `github` e
          // `threads` (il coordinatore, spec 2026-12-02); `images` ogni run
          // (spec 2026-12-26).
          AgentToolSchemas.forRun(
            CodeMapFeatures.shipped,
            sandbox: false,
            phone: true,
            github: true,
            browser: true,
            threads: true,
            images: true,
          ),
        ),
      );
      expect(call.system, isNot(contains('CODE MAP')));
      expect(call.system, isNot(contains('"tool": "code_map"')));
      expect(call.system, contains('\n- lib/'));
      expect(scanner.starts, 0);
    });

    // The sandbox (no project) is left out here: building its runner
    // creates ~/BrainiacPlus/agent_workspace. Its catalogue without
    // code_map is AgentToolSchemas.forRun's (code_map_agent_test).
    test('with the tool on: code_map in a project, on the run\'s budget', () {
      seed();
      final c = app(_Model((_) => ''), project: root);
      final runner = c.read(agentRunnerProvider);
      final tool = runner.executor.codeMap!;
      expect(tool.root, root);
      expect(tool.maxContextChars, runner.maxContextChars);
      expect(tool.changes, same(c.read(sourceChangesProvider)));
      expect(tool.access, same(c.read(codeGraphAccessProvider)));
    });
  });

  group('the profiles reach the runners (spec 2026-10-20-model-params)', () {
    /// The saved profiles, with [json] on top of the defaults. The settings
    /// controller reads the store once, when it is built: it is waited for,
    /// so what it read cannot land on top of the change.
    Future<void> saveProfiles(
      ProviderContainer c,
      Map<String, Object?> json,
    ) async {
      final settings = c.read(extendedSettingsProvider.notifier);
      while (!settings.isLoaded) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await settings.setSettings(
        ExtendedAppSettings(
          modelProfiles: ModelProfiles.fromJson({'v': 1, ...json}),
        ),
      );
    }

    test('codeMapFeaturesProvider reads the profile; the defaults turn the '
        'map and the tool on (C6) and leave the API notes off', () {
      final c = app(_Model((_) => ''), features: null);
      for (final id in [ModelProfileId.agent, ModelProfileId.background]) {
        final f = c.read(codeMapFeaturesProvider(id));
        expect(
          (f.brief, f.tool, f.api, f.plannerMap),
          (true, true, false, true),
          reason: '$id',
        );
        // The baseline of a run built without a profile is not what the app
        // runs: it keeps only the planner's map.
        expect(f.plannerMap, CodeMapFeatures.shipped.plannerMap);
        expect(CodeMapFeatures.shipped.brief, isFalse);
        expect(CodeMapFeatures.shipped.tool, isFalse);
      }
    });

    test('the features are each profile\'s own: the agent may have the map '
        'and the background not', () async {
      final c = app(_Model((_) => ''), features: null);
      await saveProfiles(c, {
        'profiles': {
          'agent': {
            'tools': {'codeMapBrief': false},
          },
        },
      });

      final agent = c.read(codeMapFeaturesProvider(ModelProfileId.agent));
      final background = c.read(
        codeMapFeaturesProvider(ModelProfileId.background),
      );
      expect((agent.brief, agent.tool), (false, false));
      expect((background.brief, background.tool), (true, true));
    });

    test('the Agente profile\'s tools build the runner: code_map in a '
        'project by default (C6), and not once the profile takes the tool '
        'off', () async {
      seed();
      final c = app(_Model((_) => ''), project: root, features: null);
      expect(c.read(agentRunnerProvider).executor.codeMap, isNotNull);

      await saveProfiles(c, {
        'profiles': {
          'agent': {
            'tools': {'codeMapTool': false},
          },
        },
      });

      // The map stays (the brief), the tool goes.
      final runner = c.read(agentRunnerProvider);
      expect(runner.executor.codeMap, isNull);
      expect(runner.features.brief, isTrue);
      expect(runner.features.tool, isFalse);
    });

    test('a slider change applies to the next agent step without rebuilding '
        'the runner (R8)', () async {
      seed();
      final llm = _Model((_) => 'Ciao.');
      final c = app(llm, project: root, features: null);
      final built = <AgenticRunner>[];
      c.listen<AgenticRunner>(
        agentRunnerProvider,
        (_, next) => built.add(next),
        fireImmediately: true,
      );
      final runner = c.read(agentRunnerProvider);
      await runner.run('uno');
      expect(llm.calls.single.params.use, ModelUse.agentStep);
      expect(llm.calls.single.params.maxTokens, 16384);

      await saveProfiles(c, {
        'profiles': {
          'agent': {
            'calls': {
              'agentStep': {'answerTokens': 1000, 'temperature': 0.2},
            },
          },
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(built, hasLength(1), reason: 'a length rebuilds nothing');
      expect(c.read(agentRunnerProvider), same(runner));

      await runner.run('due');
      expect(llm.calls.last.params.maxTokens, 9192);
      expect(llm.calls.last.params.temperature, 0.2);
    });

    test('a switch of the tools block counts from the next task: the next '
        'runner has it, the running one keeps its own (D18)', () async {
      seed();
      final c = app(_Model((_) => ''), project: root, features: null);
      final built = <AgenticRunner>[];
      c.listen<AgenticRunner>(
        agentRunnerProvider,
        (_, next) => built.add(next),
        fireImmediately: true,
      );
      final first = c.read(agentRunnerProvider);
      // The defaults have the tool on (C6).
      expect(first.executor.codeMap, isNotNull);

      await saveProfiles(c, {
        'profiles': {
          'agent': {
            'tools': {'codeMapBrief': false},
          },
        },
      });
      await Future<void>.delayed(Duration.zero);

      expect(built, hasLength(2));
      expect(first.executor.codeMap, isNotNull);
      expect(c.read(agentRunnerProvider).executor.codeMap, isNull);
    });

    test('native tool calls off: the runner asks in text, with no tools on '
        'the wire', () async {
      seed();
      final llm = _Model((_) => 'Ciao.');
      final c = app(llm, project: root, features: null);
      await saveProfiles(c, {
        'profiles': {
          'agent': {
            'tools': {'nativeToolCalls': false},
          },
        },
      });

      await c.read(agentRunnerProvider).run('ciao');

      expect(llm.calls.single.tools, isNull);
    });

    test('maxContextChars follows the engine\'s tuning, not the URL: 120 000 '
        'on Qwen and 24 000 elsewhere until the user says otherwise', () async {
      seed();
      for (final (url, engine, today) in [
        (LocalAiPresets.llamacppBaseUrl, 'llamacpp', 120000),
        (LocalAiPresets.ollamaBaseUrl, 'ollama', 24000),
        (LocalAiPresets.ds4BaseUrl, 'ds4', 24000),
        ('http://127.0.0.1:9000', 'custom', 24000),
      ]) {
        // Each engine on a clean store: the one before saved its change there.
        SharedPreferences.setMockInitialValues({});
        final plain = app(_Model((_) => '', baseUrl: url), project: root);
        expect(
          plain.read(agentRunnerProvider).maxContextChars,
          today,
          reason: '$engine, as before',
        );

        final tuned = app(_Model((_) => '', baseUrl: url), project: root);
        await saveProfiles(tuned, {
          'engines': {
            engine: {'contextChars': 55000},
          },
        });
        final runner = tuned.read(agentRunnerProvider);
        expect(runner.maxContextChars, 55000, reason: '$engine, tuned');
        // The code_map tool trims to the same budget as the run.
        expect(runner.executor.codeMap?.maxContextChars ?? 55000, 55000);
      }
    });

    test('another engine\'s tuning does not reach this client: Ollama\'s '
        'budget is not Qwen\'s', () async {
      seed();
      final c = app(
        _Model((_) => '', baseUrl: LocalAiPresets.llamacppBaseUrl),
        project: root,
      );
      await saveProfiles(c, {
        'engines': {
          'ollama': {'contextChars': 9000},
        },
      });
      expect(c.read(agentRunnerProvider).maxContextChars, 120000);
    });

    test('a background run asks with the Sfondo profile', () async {
      seed();
      final llm = _Model((_) => 'Fatto.');
      final c = app(llm, features: null);
      await saveProfiles(c, {
        'profiles': {
          'background': {
            'calls': {
              'backgroundStep': {'answerTokens': 700},
            },
          },
        },
      });
      final queue = c.read(backgroundAgentQueueProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      queue.enqueue('ciao', projectPath: root);
      await settle(c);

      expect(llm.calls.first.params.use, ModelUse.backgroundStep);
      expect(llm.calls.first.params.maxTokens, 700 + 8192);
    });
  });

  group('freshness, whoever wrote (F7-ENG-02)', () {
    test('a background run nobody watches: a write, then code_map, has the '
        'new import', () async {
      seed();
      final scanner = _Scanner();
      final llm = _Model(
        (call) => switch (call.index) {
          0 => _call({
            'tool': 'write_file',
            'path': 'lib/a.dart',
            'content': _addImport,
          }),
          1 => _map('lib/a.dart'),
          _ => 'Fatto.',
        },
      );
      final c = app(llm, scanner: scanner);
      // The dashboard looked at the project, then went: the scan is
      // kept, and nobody watches it.
      final source = projectSourceGraphProvider(root);
      final look = c.listen(source, (_, _) {});
      await c.read(source.future);
      look.close();

      final queue = c.read(backgroundAgentQueueProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      queue.enqueue('aggiungi l\'import', projectPath: root);
      final task = await settle(c);

      expect(task.status, TaskStatus.completed);
      expect(llm.calls[2].transcript, contains('uses: lib/b.dart'));
      expect(scanner.starts, 2);
    });

    test('a command that creates a file: the next code_map has it', () async {
      seed();
      final llm = _Model(
        (call) => switch (call.index) {
          0 => _map('lib'),
          1 => _call({'tool': 'run', 'command': 'touch lib/c.dart'}),
          2 => _map('lib'),
          _ => 'Fatto.',
        },
      );
      final c = app(llm, project: root);
      final result = await c.read(agentRunnerProvider).run('crea c');

      expect(result.steps[1].results.single.ok, isTrue);
      expect(File('$root/lib/c.dart').existsSync(), isTrue);
      expect(result.steps[0].results.single.output, isNot(contains('c.dart')));
      expect(result.steps[2].results.single.output, contains('lib/c.dart'));
    });

    test('Plan mode: a simulated write says nothing and reads nothing '
        'again', () async {
      seed();
      final scanner = _Scanner();
      final llm = _Model(
        (call) => switch (call.index) {
          0 => _map('lib/a.dart'),
          1 => _call({
            'tool': 'write_file',
            'path': 'lib/a.dart',
            'content': _addImport,
          }),
          2 => _map('lib/a.dart'),
          _ => 'Piano: aggiungere l\'import in lib/a.dart.',
        },
      );
      final c = app(llm, project: root, scanner: scanner, mode: AgentMode.plan);
      final heard = <SourceChange>[];
      c.read(sourceChangesProvider).listen(heard.add);
      final result = await c.read(agentRunnerProvider).run('proponi');

      expect(result.steps[1].results.single.output, startsWith('PLAN:'));
      expect(
        result.steps[2].results.single.output,
        contains('unchanged since your earlier code_map lib/a.dart,'),
      );
      expect(heard, isEmpty);
      expect(scanner.starts, 1);
      expect(File('$root/lib/a.dart').readAsStringSync(), 'class A {}\n');
    });

    test('a team: subtask 2 maps the file subtask 1 wrote, and the planner '
        'read the map', () async {
      seed();
      final llm = _Model((call) {
        final s = call.system;
        if (s.startsWith('You are a task planner')) {
          return '{"mode":"team","subtasks":['
              '{"title":"Scrivi","prompt":"WRITE-X: create lib/x.dart",'
              '"agentId":"dashboard"},'
              '{"title":"Mappa","prompt":"MAP-LIB: map lib/",'
              '"agentId":"test"}]}';
        }
        if (s.startsWith('Summarize what a team')) return 'Fatto in squadra.';
        final t = call.transcript;
        if (t.contains('MAP-LIB')) {
          return call.turns == 0 ? _map('lib') : 'Mappato.';
        }
        if (t.contains('WRITE-X') && call.turns == 0) {
          return _call({
            'tool': 'write_file',
            'path': 'lib/x.dart',
            'content': 'class X {}\n',
          });
        }
        return 'Fatto.';
      });
      final c = app(llm, features: _all);
      final queue = c.read(backgroundAgentQueueProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      queue.enqueue('scrivi x\npoi mappa lib', projectPath: root);
      final task = await settle(c);

      expect(task.status, TaskStatus.completed);
      final planner = llm.calls.first;
      expect(planner.system, startsWith('You are a task planner'));
      expect(planner.system, contains('PROJECT CODE MAP'));
      expect(planner.system, contains('lib/a.dart'));
      final mapped = llm.calls.firstWhere(
        (c) => c.transcript.contains('MAP-LIB') && c.turns == 1,
      );
      expect(mapped.transcript, contains('lib/x.dart'));
    });

    test('as shipped the planner reads the map (it passed the §9 measure), '
        'and the worker gets no code_map', () async {
      seed();
      final llm = _Model((call) {
        if (call.system.startsWith('You are a task planner')) {
          return '{"mode":"single"}';
        }
        return 'Fatto.';
      });
      final c = app(llm, features: CodeMapFeatures.shipped);
      final queue = c.read(backgroundAgentQueueProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      queue.enqueue('guarda\npoi dimmi', projectPath: root);
      await settle(c);
      expect(llm.calls.first.system, startsWith('You are a task planner'));
      expect(llm.calls.first.system, contains('CODE MAP'));
      // Only the planner: the worker keeps today's catalogue.
      for (final call in llm.calls.skip(1)) {
        expect(call.system, isNot(contains('CODE MAP')));
      }
    });

    test(
      'edit_file and code_map in one reply: the map has the new arc',
      () async {
        seed();
        final llm = _Model(
          (call) => switch (call.index) {
            0 => _map('lib/a.dart'),
            1 =>
              '${_call({'tool': 'edit_file', 'path': 'lib/a.dart', 'old_text': 'class A {}', 'new_text': "import 'b.dart';\nclass A {}"})}\n'
                  '${_map('lib/a.dart')}',
            _ => 'Fatto.',
          },
        );
        final c = app(llm, project: root);
        final result = await c.read(agentRunnerProvider).run('importa b');

        expect(result.steps[0].results.single.output, isNot(contains('uses:')));
        final step = result.steps[1].results;
        expect(step.first.ok, isTrue);
        expect(step.last.output, contains('uses: lib/b.dart'));
      },
    );
  });

  group('ProviderCodeGraphAccess', () {
    test('reads the scan the app keeps, without a second one', () async {
      seed();
      final scanner = _Scanner();
      final c = app(_Model((_) => ''), scanner: scanner);
      final source = projectSourceGraphProvider(root);
      final look = c.listen(source, (_, _) {});
      final shown = await c.read(source.future);

      final access = c.read(codeGraphAccessProvider);
      expect(await access.read(root), same(shown));
      expect(scanner.starts, 1);
      look.close();
    });

    test('a write nobody watched, heard: the next read scans again at '
        'once', () async {
      seed();
      final scanner = _Scanner();
      final c = app(_Model((_) => ''), scanner: scanner);
      final access = c.read(codeGraphAccessProvider);
      final source = projectSourceGraphProvider(root);
      final look = c.listen(source, (_, _) {});
      final before = await c.read(source.future);
      look.close();

      File('$root/lib/c.dart').writeAsStringSync('class C {}\n');
      c.read(sourceChangesProvider).wroteFile('$root/lib/c.dart');
      // Within the provider's pause: it has not read again by itself.
      final after = await access.read(root);
      expect(after, isNot(same(before)));
      expect(after.files, contains('lib/c.dart'));
      expect(scanner.starts, 2);
    });

    test('a write nobody watched, before the access existed: the read '
        'waits for the provider to read again', () async {
      seed();
      final scanner = _Scanner();
      final c = app(_Model((_) => ''), scanner: scanner);
      final source = projectSourceGraphProvider(root);
      final look = c.listen(source, (_, _) {});
      final before = await c.read(source.future);
      look.close();

      File('$root/lib/c.dart').writeAsStringSync('class C {}\n');
      c.read(sourceChangesProvider).wroteFile('$root/lib/c.dart');
      // Past the pause: the provider knows it is stale, nobody watches.
      await Future<void>.delayed(
        projectSourceRescanPause + const Duration(milliseconds: 100),
      );
      expect(scanner.starts, 1);
      final after = await c.read(codeGraphAccessProvider).read(root);
      expect(after, isNot(same(before)));
      expect(after.files, contains('lib/c.dart'));
      expect(scanner.starts, 2);
    });

    test(
      'changedAfter past the scan in hand reads the project again',
      () async {
        seed();
        final scanner = _Scanner();
        final c = app(_Model((_) => ''), scanner: scanner);
        final access = c.read(codeGraphAccessProvider);
        final first = await access.read(root);
        final later = DateTime.now().toUtc().add(
          const Duration(milliseconds: 1),
        );
        await Future<void>.delayed(const Duration(milliseconds: 2));
        final again = await access.read(root, changedAfter: later);
        expect(again, isNot(same(first)));
        expect(again.scannedAt!.isBefore(later), isFalse);
        expect(scanner.starts, 2);
      },
    );

    test('hold keeps the scan watched: a write is read again on its own, '
        'and letting go stops it', () async {
      seed();
      final scanner = _Scanner();
      final c = app(_Model((_) => ''), scanner: scanner);
      final access = c.read(codeGraphAccessProvider);
      final release = access.hold(root);
      await access.read(root);
      c.read(sourceChangesProvider).wroteFile('$root/lib/a.dart');
      await Future<void>.delayed(
        projectSourceRescanPause + const Duration(milliseconds: 200),
      );
      expect(scanner.starts, 2);

      release();
      c.read(sourceChangesProvider).wroteFile('$root/lib/a.dart');
      await Future<void>.delayed(
        projectSourceRescanPause + const Duration(milliseconds: 200),
      );
      expect(scanner.starts, 2);
    });

    test('a failed scan is the scan\'s error', () async {
      final c = app(_Model((_) => ''));
      await expectLater(
        c.read(codeGraphAccessProvider).read('${home.path}/gone'),
        throwsA(isA<SourceScanException>()),
      );
    });
  });

  test('commandFilter refuses a command before it runs, and the model '
      'reads why', () async {
    seed();
    final llm = _Model(
      (call) => switch (call.index) {
        0 => _call({'tool': 'run', 'command': 'touch filtered.txt # ~'}),
        _ => 'Fatto.',
      },
    );
    final asked = <String>[];
    final runner = buildAgenticRunner(
      use: ModelUse.agentStep,
      ollama: llm,
      projectPath: root,
      planMode: false,
      attended: true,
      commandFilter: (command) {
        asked.add(command);
        return command.contains('~') ? 'reaches outside the copy' : null;
      },
    );
    final result = await runner.run('prova');

    final r = result.steps.first.results.single;
    expect(r.ok, isFalse);
    expect(r.output, contains('Blocked command (reaches outside the copy)'));
    expect(File('$root/filtered.txt').existsSync(), isFalse);
    expect(asked, ['touch filtered.txt # ~']);
  });

  // TQ-08: D16 through the runner the app builds, not only the catalogue:
  // a run without a project works in the sandbox, and its model is never
  // offered code_map, whatever the switches. The model answers in prose:
  // nothing is written in the sandbox.
  test(
    'a runner built for the sandbox never sends the code_map schema',
    () async {
      final llm = _Model((_) => 'Ciao.');
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: llm,
        projectPath: null,
        planMode: false,
        attended: true,
        features: _all,
        codeGraph: ScannerCodeGraphAccess(),
      );
      await runner.run('ciao');
      final tools = llm.calls.single.tools!;
      expect(_names(tools), contains('list_dir'));
      expect(_names(tools), isNot(contains('code_map')));
    },
  );

  // The acceptance of commit 7: on the real projects, the map's weight in
  // the first turn is §1.2's (±5%), counted by the model's own tokenizer
  // (POST /tokenize: CPU only, no inference). Copies of the projects, not
  // the projects: the runner is built on them.
  //   F7_MEASURE='rete7=/tmp/…/rete7,bp=/tmp/…/bp' \
  //   EVAL_URL=http://127.0.0.1:8081 flutter test \
  //     test/features/ai_assistant/code_map_wiring_test.dart -t eval \
  //     --run-skipped
  test('first-turn weight on real projects (F7 spec §1.2)', () async {
    final url = Platform.environment['EVAL_URL'] ?? 'http://127.0.0.1:8081';
    final pairs = (Platform.environment['F7_MEASURE'] ?? '')
        .split(',')
        .where((s) => s.contains('='))
        .map((s) => s.split('='))
        .toList();
    if (pairs.isEmpty) fail('F7_MEASURE names no project copy');
    // §1.2: the revised map, in characters and tokens.
    const expected = {'rete7': (627, 165), 'bp': (799, 229)};
    final client = HttpClient();
    addTearDown(client.close);
    Future<Object?> http(String method, String path, [Object? body]) async {
      final req = await client.openUrl(method, Uri.parse('$url$path'));
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      return jsonDecode(await res.transform(utf8.decoder).join());
    }

    final slots = await http('GET', '/slots') as List;
    if (slots.any((s) => (s as Map)['is_processing'] == true)) {
      fail('the model is busy (/slots): not measuring now');
    }
    Future<int> tokens(String text) async =>
        ((await http('POST', '/tokenize', {'content': text}) as Map)['tokens']
                as List)
            .length;

    for (final [name, copy] in pairs) {
      expect(copy, startsWith(Directory.systemTemp.path));
      Future<String> system(CodeMapFeatures features) async {
        final llm = _Model((_) => 'ok');
        await buildAgenticRunner(
          use: ModelUse.agentStep,
          ollama: llm,
          projectPath: copy,
          planMode: false,
          attended: false,
          features: features,
          codeGraph: ScannerCodeGraphAccess(),
        ).run('F7-commit7/weight/$name');
        return llm.calls.single.system;
      }

      final today = await system(CodeMapFeatures.shipped);
      final mapped = await system(const CodeMapFeatures(brief: true));
      final withTool = await system(_on);
      String mapIn(String system) =>
          system.substring(system.lastIndexOf('\nCODE MAP') + 1);
      // §1.2 measured the map as the tool's switch shows it: on a map by
      // areas, with D17's rule in its last line.
      final map = mapIn(withTool);
      final header = RegExp(r'Project: [^\n]*\n').firstMatch(today)!.start;
      final list = today.substring(header);
      final mapTokens = await tokens(map);
      final row = {
        'project': name,
        'mapChars': map.length,
        'mapTokens': mapTokens,
        'mapWithoutRuleChars': mapIn(mapped).length,
        'mapWithoutRuleTokens': await tokens(mapIn(mapped)),
        'todayBriefChars': list.length,
        'todayBriefTokens': await tokens(list),
        'systemToday': await tokens(today),
        'systemMap': await tokens(mapped),
        'systemMapAndTool': await tokens(withTool),
      };
      // ignore: avoid_print
      print('F7-commit7 ${jsonEncode(row)}');
      final want = expected[name];
      if (want != null) {
        expect(map.length, closeTo(want.$1, want.$1 * 0.05), reason: name);
        expect(mapTokens, closeTo(want.$2, want.$2 * 0.05), reason: name);
      }
    }
  }, tags: ['eval']);
}
