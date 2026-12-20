import 'dart:async';

import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/workspace3d/office/phase_dwell.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_presence_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../dashboard/dashboard_fakes.dart';

const path = '/ws/rete7';
const gameplay = AgentRef(
  kind: AgentRefKind.project,
  projectPath: path,
  agentId: 'gameplay',
);
const level = AgentRef(
  kind: AgentRefKind.project,
  projectPath: path,
  agentId: 'level',
);

Future<void> turns() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late Completer<AgentRunResult> hold;
  late InferenceActivity meter;
  late BackgroundAgentQueue queue;
  late ProviderContainer c;
  // L'orologio dell'attesa delle fasi: fermo finché un test non lo muove.
  var now = Duration.zero;

  setUp(() async {
    now = Duration.zero;
    hold = Completer();
    meter = InferenceActivity(frame: Duration.zero);
    queue = memAgentQueue(
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) => hold.future,
    );
    c = ProviderContainer(
      overrides: [
        backgroundAgentQueueProvider.overrideWith((ref) => queue),
        inferenceActivityProvider.overrideWithValue(meter),
        officePhaseClockProvider.overrideWithValue(() => now),
        runClockProvider.overrideWith((ref) => Stream.value(kBoardNow)),
        agentRunsProvider.overrideWithValue(const [
          AgentRunInfo(
            nodeId: 'r1',
            prompt: 'uno',
            agent: 'project:gameplay',
            project: path,
          ),
          AgentRunInfo(
            nodeId: 'r2',
            prompt: 'altro',
            agent: 'project:level',
            project: path,
          ),
          AgentRunInfo(
            nodeId: 'r3',
            prompt: 'altrove',
            agent: 'project:gameplay',
            project: '/ws/x',
          ),
          AgentRunInfo(
            nodeId: 'r4',
            prompt: 'due',
            agent: 'project:gameplay',
            project: path,
          ),
        ]),
      ],
    );
    addTearDown(c.dispose);
    c.read(backgroundAgentQueueProvider);
    await agentQueueRestored(queue);
    // L'orologio delle run, letto una volta, resta lì.
    c.listen(runClockProvider, (_, _) {});
    await turns();
  });

  tearDown(() {
    if (!hold.isCompleted) {
      hold.complete(
        const AgentRunResult(steps: [], completed: true, iterations: 0),
      );
    }
  });

  test('al lavoro il compito attivo, in coda il secondo, numerato', () async {
    final presence = <Map<AgentRef, AgentPresence>>[];
    c.listen(officePresenceProvider, (_, next) => presence.add(next));
    queue.enqueue('primo', agent: gameplay, planMode: true);
    queue.enqueue('secondo', agent: level);
    await turns();
    final now = c.read(officePresenceProvider);
    expect(now[gameplay]!.kind, PresenceKind.working);
    expect(presenceWords(now[level]!), 'In coda · n° 1');
    expect(
      now.values.where((p) => p.kind == PresenceKind.working),
      hasLength(1),
    );
  });

  test('la fase della chiamata aperta del compito attivo, a parole', () async {
    c.listen(officePhaseProvider, (_, _) {});
    final id = queue.enqueue('primo', agent: gameplay);
    await turns();
    expect(c.read(officePhaseProvider), isNull);

    final call = await InferenceScope(
      ScopeKind.background,
      owner: queue.inferenceOwnerOf(id),
    ).run(() async => meter.begin(url: 'http://127.0.0.1:8081', model: 'q'));
    expect(c.read(officePhaseProvider), 'legge');
    expect(
      presenceWords(c.read(officePresenceProvider)[gameplay]!),
      'Al lavoro · passo 0 · legge',
    );

    // Una chiamata di qualcun altro (la chat) non è sua.
    final chat = await InferenceScope(
      ScopeKind.chat,
      owner: Object(),
    ).run(() async => meter.begin(url: 'http://127.0.0.1:8081', model: 'q'));
    expect(c.read(officePhaseProvider), 'legge');
    chat.end(CallEnd.ok);

    call.end(CallEnd.ok);
    // «legge» resta almeno kPhaseDwell, poi la chiamata chiusa si vede.
    expect(c.read(officePhaseProvider), 'legge');
    await Future<void>.delayed(kPhaseDwell + const Duration(milliseconds: 50));
    expect(c.read(officePhaseProvider), isNull);
  });

  test('una fase breve resta 300 ms; poi passa l\'ultima arrivata', () async {
    final d = c;
    final seen = <String?>[];
    d.listen(officePhaseProvider, (_, next) => seen.add(next));
    final id = queue.enqueue('primo', agent: gameplay);
    await turns();
    final call = await InferenceScope(
      ScopeKind.background,
      owner: queue.inferenceOwnerOf(id),
    ).run(() async => meter.begin(url: 'http://127.0.0.1:8081', model: 'q'));
    expect(d.read(officePhaseProvider), 'legge');
    now = const Duration(milliseconds: 40);
    call.onEvent({
      'choices': [
        {
          'delta': {'reasoning_content': 'hmm'},
        },
      ],
    });
    now = const Duration(milliseconds: 60);
    call.onEvent({
      'choices': [
        {
          'delta': {'content': 'parola'},
        },
      ],
    });
    expect(d.read(officePhaseProvider), 'legge');
    await Future<void>.delayed(kPhaseDwell + const Duration(milliseconds: 50));
    // «pensa» non si è vista: dopo «legge» viene l'ultima, «scrive».
    expect(d.read(officePhaseProvider), 'scrive');
    expect(seen.whereType<String>(), ['legge', 'scrive']);
    call.end(CallEnd.ok);
  });

  test('«Fermo» resta finché la sua Scheda non è vista', () async {
    SharedPreferences.setMockInitialValues({});
    hold.completeError(StateError('rotto'));
    final id = queue.enqueue('affidato', agent: gameplay);
    await turns();
    expect(c.read(officePresenceProvider)[gameplay]!.kind, PresenceKind.failed);
    await c.read(officeSeenProvider.notifier).see(id);
    expect(c.read(officeSeenProvider), [id]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(kOfficeSeenPrefsKey), [id]);
  });

  test(
    'finito resta finito; un compito senza agente non accende nessuno',
    () async {
      queue.enqueue('senza agente');
      queue.enqueue('affidato', agent: gameplay);
      await turns();
      hold.complete(
        const AgentRunResult(steps: [], completed: true, iterations: 0),
      );
      await turns();
      final now = c.read(officePresenceProvider);
      expect(now.keys, [gameplay]);
      expect(now[gameplay]!.kind, PresenceKind.done);
      expect(
        c.read(backgroundAgentQueueProvider).tasks.last.status,
        TaskStatus.completed,
      );
    },
  );

  test('le ultime run dell\'agente: sue e del suo progetto', () {
    expect(c.read(officeAgentRunsProvider(gameplay)).map((r) => r.nodeId), [
      'r1',
      'r4',
    ]);
  });
}
