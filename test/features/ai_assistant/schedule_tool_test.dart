import 'dart:io';

import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_scheduler.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../automation/automation_test_harness.dart';

void main() {
  late Directory ws;
  late List<Automation> saved;

  setUp(() {
    ws = Directory.systemTemp.createTempSync('schedule_tool');
    saved = [];
  });
  tearDown(() => ws.deleteSync(recursive: true));

  AgentToolExecutor executorWith({
    bool canSchedule = true,
    bool readOnly = false,
    bool writerThrows = false,
  }) => AgentToolExecutor(
    workspaceRoot: ws.path,
    runCommand: (_) async => const ProcessRunResult.ok(''),
    readOnly: readOnly,
    scheduleWriter: canSchedule
        ? (automation) async {
            if (writerThrows) throw StateError('database chiuso');
            saved.add(automation);
            return automation.id;
          }
        : null,
  );

  const call = AgentToolCall(
    tool: ToolType.schedule,
    taskName: 'Controllo mattutino',
    instruction: 'Controlla i progetti e dimmi cosa è rosso',
    when: 'ogni mattina alle 8',
  );

  test('crea un\'automazione che il motore dispaccerebbe davvero', () async {
    final result = await executorWith().execute(call);

    expect(result.ok, isTrue);
    expect(saved, hasLength(1));

    final automation = saved.single;
    // La chiusura del cerchio: agentPromptOf è la funzione con cui il motore
    // decide se consegnare all'agente. Senza questo, il tool creerebbe
    // automazioni che non partono.
    expect(
      agentPromptOf(automation),
      'Controlla i progetti e dimmi cosa è rosso',
    );
    expect(automation.cronSchedule, '0 8 * * *');
    expect(automation.triggerType, TriggerType.scheduled);
    expect(automation.isActive, isTrue);
    expect(result.output, contains('0 8 * * *'));
  });

  test('un cron scritto a mano vale quanto una frase', () async {
    await executorWith().execute(
      const AgentToolCall(
        tool: ToolType.schedule,
        taskName: 'x',
        instruction: 'fai una cosa',
        when: '30 7 * * 1',
      ),
    );

    expect(saved.single.cronSchedule, '30 7 * * 1');
  });

  test('senza istruzione non si crea niente', () async {
    final result = await executorWith().execute(
      const AgentToolCall(
        tool: ToolType.schedule,
        taskName: 'x',
        when: '0 8 * * *',
      ),
    );

    expect(result.ok, isFalse);
    expect(result.output, contains('instruction'));
    expect(saved, isEmpty);
  });

  test('senza pianificazione non si crea niente', () async {
    final result = await executorWith().execute(
      const AgentToolCall(
        tool: ToolType.schedule,
        taskName: 'x',
        instruction: 'fai una cosa',
      ),
    );

    expect(result.ok, isFalse);
    expect(result.output, contains('when'));
    expect(saved, isEmpty);
  });

  test(
    'una pianificazione incomprensibile viene rifiutata, non indovinata',
    () async {
      final result = await executorWith().execute(
        const AgentToolCall(
          tool: ToolType.schedule,
          taskName: 'x',
          instruction: 'fai una cosa',
          when: 'quando ti pare',
        ),
      );

      expect(result.ok, isFalse);
      expect(saved, isEmpty);
    },
  );

  test('un nome mancante non è un motivo per rifiutare', () async {
    final result = await executorWith().execute(
      const AgentToolCall(
        tool: ToolType.schedule,
        instruction: 'Controlla i progetti ogni mattina',
        when: '0 8 * * *',
      ),
    );

    expect(result.ok, isTrue);
    expect(saved.single.name, isNotEmpty);
  });

  test('in una run non presidiata si rifiuta, e si dice perché', () async {
    final result = await executorWith(canSchedule: false).execute(call);

    // Stessa forma del rifiuto MCP non fidato: chi non ha un umano davanti
    // non si pianifica lavoro futuro da solo.
    expect(result.ok, isFalse);
    expect(result.output, contains('unattended'));
    expect(saved, isEmpty);
  });

  test('in plan mode si simula, non si installa un cron', () async {
    final result = await executorWith(readOnly: true).execute(call);

    expect(result.ok, isTrue);
    expect(result.output, startsWith('PLAN:'));
    expect(saved, isEmpty);
  });

  test(
    'se il salvataggio fallisce lo dice, invece di annunciarlo riuscito',
    () async {
      final result = await executorWith(writerThrows: true).execute(call);

      expect(result.ok, isFalse);
      expect(result.output, contains('database chiuso'));
    },
  );

  // Una run chiesta da un telefono col permesso di far lavorare l'agente:
  // quello che pianifica viene da quel telefono, come le attività che il
  // telefono crea da sé (`automations.create`), e non parte finché chi è
  // davanti al PC non la conferma. Il pannello lo promette: «non partono
  // finché non le accendi da questo computer».
  group('chiesta da un telefono', () {
    test('l\'attività porta il tag del telefono e nasce in pausa; la risposta '
        'non promette che parta da sola', () async {
      final executor = executorWith()..phoneOrigin = '7f3a9c1e';

      final result = await executor.execute(call);

      expect(result.ok, isTrue, reason: result.output);
      final automation = saved.single;
      expect(automation.tags, [phoneOriginTag('7f3a9c1e')]);
      expect(automation.isActive, isFalse);
      expect(awaitsPhoneConfirmation(automation), isTrue);
      expect(result.output, contains('0 8 * * *'));
      expect(result.output, contains('paused'));
      expect(result.output, isNot(contains('run by itself')));
    });

    test('col controller vero e lo scrittore della chat: in pausa, da '
        'confermare, e il cron non la pianifica', () async {
      final bench = await AutomationTestBench.open();
      addTearDown(bench.close);
      final container = ProviderContainer(overrides: bench.overrides());
      addTearDown(container.dispose);
      final controller = container.read(automationControllerProvider.notifier);
      await controller.initialLoad;
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        runCommand: (_) async => const ProcessRunResult.ok(''),
        // Lo scrittore della chat (agentRunnerProvider).
        scheduleWriter: (automation) async {
          final ok = await controller.createAutomation(automation);
          if (!ok) throw StateError('rifiutata');
          return automation.id;
        },
      )..phoneOrigin = '7f3a9c1e';

      final result = await executor.execute(call);

      expect(result.ok, isTrue, reason: result.output);
      final all = container
          .read(automationControllerProvider)
          .activeAutomations;
      final created = all.single;
      expect(phoneOriginOf(created), '7f3a9c1e');
      expect(created.isActive, isFalse);
      expect(awaitsPhoneConfirmation(created), isTrue);
      expect(scheduledAutomations(all), isEmpty);
      final disk = await AutomationRepository.getAutomationById(created.id);
      expect(phoneOriginOf(disk!), '7f3a9c1e');
      expect(disk.isActive, isFalse);
    });
  });

  test('lo schema e typeFromName restano allineati', () {
    expect(AgentToolSchemas.names, contains('schedule'));
    expect(AgentToolCall.typeFromName('schedule'), ToolType.schedule);
    for (final name in AgentToolSchemas.names) {
      expect(
        AgentToolCall.typeFromName(name),
        isNot(ToolType.unknown),
        reason: name,
      );
    }
  });

  test('il parser legge i campi del tool', () {
    final calls = ToolCallParser().parse('''
```tool
{"tool":"schedule","name":"Controllo","instruction":"guarda i progetti","when":"ogni mattina alle 8"}
```
''');

    expect(calls, hasLength(1));
    expect(calls.single.tool, ToolType.schedule);
    expect(calls.single.taskName, 'Controllo');
    expect(calls.single.instruction, 'guarda i progetti');
    expect(calls.single.when, 'ogni mattina alle 8');
  });

  test('creare automazioni è una capacità a sé, non annotazione', () {
    // Il suo effetto sopravvive alla run e si ripete: la policy deve poterlo
    // distinguere da «status» o «done».
    expect(capabilityOf(ToolType.schedule), CapabilityClass.appStateMutation);
    expect(capabilityOf(ToolType.schedule), isNot(CapabilityClass.bookkeeping));
  });

  group('sotto la policy VERA di produzione', () {
    // I test qui sopra costruiscono l'executor senza policy, ed è per questo
    // che non si sono accorti che il perimetro rifiutava il tool in ogni
    // percorso reale. buildAgenticRunner attacca ExecutionPolicy.forProject
    // quando non gliene viene passata una.
    test('forProject permette di creare un\'automazione', () async {
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        policy: ExecutionPolicy.forProject(ws.path, attended: true),
        runCommand: (_) async => const ProcessRunResult.ok(''),
        scheduleWriter: (a) async {
          saved.add(a);
          return a.id;
        },
      );

      final result = await executor.execute(call);

      expect(result.ok, isTrue, reason: result.output);
      expect(saved, hasLength(1));
    });

    test('una policy di sola lettura lo rifiuta, e lo dice', () async {
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        policy: ExecutionPolicy.readOnly(),
        runCommand: (_) async => const ProcessRunResult.ok(''),
        scheduleWriter: (a) async {
          saved.add(a);
          return a.id;
        },
      );

      final result = await executor.execute(call);

      expect(result.ok, isFalse);
      expect(saved, isEmpty);
    });

    test('il permesso c\'è per ogni capacità che il catalogo espone', () {
      // Il difetto in forma generale: uno strumento annunciato al modello e
      // vietato dal perimetro è una promessa che la run non può mantenere.
      const policy = ExecutionPolicy();
      for (final name in AgentToolSchemas.names) {
        final type = AgentToolCall.typeFromName(name);
        expect(
          policy.allowedCapabilities,
          contains(capabilityOf(type)),
          reason: 'il tool «$name» richiede ${capabilityOf(type).label}',
        );
      }
    });
  });
}
