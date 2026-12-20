// La presenza dell'ufficio fuori dalla stanza: chi ti aspetta, chi si è
// fermato, chi lavora, in un valore che cambia solo sui passaggi. Piano
// «i dialoghi della stanza», task 7.
import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_headline_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_presence_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../dashboard/dashboard_fakes.dart';

const rete7 = '/ws/rete7';
const atlante = '/ws/atlante';

AgentRef sub(String id, [String path = rete7]) =>
    AgentRef(kind: AgentRefKind.project, projectPath: path, agentId: id);

AgentRef generalist(String path) =>
    AgentRef(kind: AgentRefKind.generalist, projectPath: path);

final listings = {
  rete7: ProjectAgentListing(
    projectExists: true,
    agents: const [
      ProjectAgent(id: 'revisore', name: 'Revisore'),
      ProjectAgent(id: 'grafico', name: 'Grafico'),
      ProjectAgent(id: 'tester', name: 'Tester'),
    ],
  ),
  atlante: ProjectAgentListing(projectExists: true),
};

/// La presenza che il test detta, al posto di quella derivata dalla coda.
final fakePresence = StateProvider<Map<AgentRef, AgentPresence>>(
  (ref) => const {},
);

Future<void> turns() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

AgentPresence working({int step = 1, String? phase}) =>
    AgentPresence(PresenceKind.working, step: step, phase: phase, taskId: 'w');

AgentPresence needsYou([String task = 'n']) =>
    AgentPresence(PresenceKind.needsYou, taskId: task, line: 'Quale?');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('dalla presenza dettata', () {
    late ProviderContainer c;

    setUp(() async {
      c = ProviderContainer(
        overrides: [
          officePresenceProvider.overrideWith((ref) => ref.watch(fakePresence)),
          projectAgentsProvider.overrideWith(
            (ref, path) async =>
                listings[path] ?? ProjectAgentListing(projectExists: false),
          ),
        ],
      );
      addTearDown(c.dispose);
      c.listen(officeHeadlineProvider, (_, _) {});
      await turns();
    });

    Future<OfficeHeadline?> show(Map<AgentRef, AgentPresence> p) async {
      c.read(fakePresence.notifier).state = p;
      // I nomi arrivano con la lettura dei sottoagenti.
      c.read(officeHeadlineProvider);
      await turns();
      return c.read(officeHeadlineProvider);
    }

    test('in pace non c\'è niente da dire', () async {
      expect(await show(const {}), isNull);
      expect(
        await show({
          sub('revisore'): const AgentPresence(
            PresenceKind.queued,
            queuePosition: 1,
          ),
          sub('grafico'): const AgentPresence(PresenceKind.done, taskId: 'd'),
          sub('tester'): const AgentPresence(PresenceKind.waitingForChat),
        }),
        isNull,
      );
    });

    test('uno al lavoro: lui, col nome del file', () async {
      final h = (await show({sub('revisore'): working()}))!;
      expect(h.agent, sub('revisore'));
      expect(h.name, 'Revisore');
      expect(h.kind, PresenceKind.working);
      expect(h.needsYou, 0);
      expect(h.working, 1);
      expect(officeHeadlineWords(h), 'Revisore al lavoro');
    });

    test('chi ti aspetta passa davanti a chi lavora', () async {
      final h = (await show({
        sub('revisore'): working(),
        sub('grafico'): needsYou(),
      }))!;
      expect(h.agent, sub('grafico'));
      expect(h.kind, PresenceKind.needsYou);
      expect(h.needsYou, 1);
      expect(h.working, 1);
      expect(officeHeadlineWords(h), 'Grafico ti aspetta');
    });

    test(
      'più d\'uno ti aspetta: il primo per nome, gli altri contati',
      () async {
        var h = (await show({
          sub('tester'): needsYou('a'),
          sub('grafico'): needsYou('b'),
        }))!;
        expect(h.name, 'Grafico');
        expect(officeHeadlineWords(h), 'Grafico e un altro ti aspettano');
        h = (await show({
          sub('tester'): needsYou('a'),
          sub('grafico'): needsYou('b'),
          sub('revisore'): needsYou('c'),
        }))!;
        expect(h.needsYou, 3);
        expect(officeHeadlineWords(h), 'Grafico e altri 2 ti aspettano');
      },
    );

    test('al lavoro con un altro compito che ti aspetta: ti aspetta', () async {
      final h = (await show({
        sub('revisore'): const AgentPresence(
          PresenceKind.working,
          step: 4,
          taskId: 'w',
          alsoNeedsYou: 1,
          waitingTaskId: 'n',
        ),
      }))!;
      expect(h.kind, PresenceKind.needsYou);
      expect(h.needsYou, 1);
      expect(officeHeadlineWords(h), 'Revisore ti aspetta');
    });

    test('fermo e non visto lo dice; visto, non più', () async {
      final h = (await show({
        sub('revisore'): const AgentPresence(
          PresenceKind.failed,
          taskId: 'bgtask:9',
          line: 'rotto',
        ),
      }))!;
      expect(h.kind, PresenceKind.failed);
      expect(officeHeadlineWords(h), 'Revisore si è fermato');
      await c.read(officeSeenProvider.notifier).see('bgtask:9');
      await turns();
      expect(c.read(officeHeadlineProvider), isNull);
    });

    test('due generalisti: il progetto li distingue', () async {
      final h = (await show({
        generalist(rete7): needsYou('a'),
        generalist(atlante): needsYou('b'),
      }))!;
      expect(h.name, anyOf('Generalista · rete7', 'Generalista · atlante'));
      final one = (await show({generalist(rete7): needsYou('a')}))!;
      expect(one.name, 'Generalista');
    });

    test('un sottoagente che non si legge si chiama col suo id', () async {
      final h = (await show({sub('sparito'): working()}))!;
      expect(h.name, 'sparito');
    });

    test(
      'costo: fase e passi non cambiano il valore; il passaggio sì',
      () async {
        await show({sub('revisore'): working()});
        var heard = 0;
        c.listen(officeHeadlineProvider, (_, _) => heard++);
        const phases = ['legge', 'pensa', 'scrive', 'usa run'];
        for (var i = 0; i < 10; i++) {
          c.read(fakePresence.notifier).state = {
            sub('revisore'): working(step: 1, phase: phases[i % phases.length]),
          };
          c.read(officeHeadlineProvider);
        }
        for (var i = 0; i < 10; i++) {
          c.read(fakePresence.notifier).state = {
            sub('revisore'): working(step: i + 2, phase: 'pensa'),
          };
          c.read(officeHeadlineProvider);
        }
        await turns();
        expect(heard, 0);
        c.read(fakePresence.notifier).state = {
          sub('revisore'): working(step: 12),
          sub('grafico'): needsYou(),
        };
        c.read(officeHeadlineProvider);
        await turns();
        expect(heard, 1);
      },
    );
  });

  test('costo, dalla coda vera: dieci fasi e dieci passi, zero '
      'notifiche; il compito che si ferma, una', () async {
    final hold = Completer<AgentRunResult>();
    void Function(AgentStep step)? step;
    final queue = memAgentQueue(
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) {
            step = onStep;
            return hold.future;
          },
    );
    final phase = StateProvider<String?>((ref) => null);
    final c = ProviderContainer(
      overrides: [
        backgroundAgentQueueProvider.overrideWith((ref) => queue),
        officePhaseProvider.overrideWith((ref) => ref.watch(phase)),
        runClockProvider.overrideWith((ref) => Stream.value(kBoardNow)),
        projectAgentsProvider.overrideWith(
          (ref, path) async =>
              listings[path] ?? ProjectAgentListing(projectExists: false),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.read(backgroundAgentQueueProvider);
    await agentQueueRestored(queue);
    c.listen(runClockProvider, (_, _) {});
    var presenceChanges = 0;
    c.listen(officePresenceProvider, (_, _) => presenceChanges++);
    var heard = 0;
    c.listen(officeHeadlineProvider, (_, _) => heard++);
    queue.enqueue('Rivedi il codice', agent: sub('revisore'));
    await turns();
    expect(
      officeHeadlineWords(c.read(officeHeadlineProvider)!),
      'Revisore al lavoro',
    );
    heard = 0;
    presenceChanges = 0;

    const phases = ['legge', 'pensa', 'scrive', 'usa run'];
    for (var i = 0; i < 10; i++) {
      c.read(phase.notifier).state = phases[i % phases.length];
      await turns();
    }
    for (var i = 0; i < 10; i++) {
      step!(AgentStep(assistantText: 'passo $i', results: const []));
      await turns();
    }
    // La presenza è cambiata davvero, venti volte o quasi: il test non è
    // vuoto.
    expect(presenceChanges, greaterThanOrEqualTo(10));
    expect(heard, 0);

    hold.completeError(StateError('rotto'));
    await turns();
    expect(
      c.read(backgroundAgentQueueProvider).tasks.single.status,
      TaskStatus.failed,
    );
    expect(heard, 1);
    expect(c.read(officeHeadlineProvider)!.kind, PresenceKind.failed);
  });
}
