import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  _executedCommandTests();
  late Directory workspace;
  late Directory outside;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('bp-policy-ws');
    outside = Directory.systemTemp.createTempSync('bp-policy-out');
  });

  tearDown(() {
    workspace.deleteSync(recursive: true);
    outside.deleteSync(recursive: true);
  });

  AgentToolExecutor build({ExecutionPolicy? policy}) => AgentToolExecutor(
    workspaceRoot: workspace.path,
    runCommand: (cmd) async => ProcessRunResult.ok('ok'),
    lockedFiles: const {},
    policy: policy,
  );

  test('una scrittura dentro il perimetro passa e il file esiste', () async {
    final executor = build(
      policy: ExecutionPolicy.forProject(workspace.path, attended: true),
    );

    final result = await executor.execute(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'lib/a.dart',
        content: 'void main() {}',
      ),
    );

    expect(result.ok, isTrue);
    expect(File('${workspace.path}/lib/a.dart').existsSync(), isTrue);
    expect(executor.policyRefusals, isEmpty);
  });

  test(
    'una risalita fuori dal perimetro non scrive niente sul disco',
    () async {
      // La prova che conta: non basta che il risultato dica «no», il file non
      // deve esistere.
      final escape = '${outside.path}/rubato.txt';
      final executor = build(
        policy: ExecutionPolicy.forProject(workspace.path, attended: true),
      );

      final result = await executor.execute(
        AgentToolCall(tool: ToolType.writeFile, path: escape, content: 'preso'),
      );

      expect(result.ok, isFalse);
      expect(result.output, contains('perimetro'));
      expect(File(escape).existsSync(), isFalse);
      expect(executor.policyRefusals, hasLength(1));
    },
  );

  test('i segreti del progetto non si riscrivono', () async {
    final executor = build(
      policy: ExecutionPolicy.forProject(workspace.path, attended: true),
    );

    final result = await executor.execute(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'secrets/chiave.pem',
        content: 'nuova',
      ),
    );

    expect(result.ok, isFalse);
    expect(File('${workspace.path}/secrets/chiave.pem').existsSync(), isFalse);
  });

  test('una run di sola lettura non esegue comandi', () async {
    var ran = 0;
    final executor = AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (cmd) async {
        ran++;
        return const ProcessRunResult.ok('ok');
      },
      lockedFiles: const {},
      policy: ExecutionPolicy.readOnly(),
    );

    final result = await executor.execute(
      const AgentToolCall(tool: ToolType.run, command: 'rm -rf /'),
    );

    expect(result.ok, isFalse);
    // Il comando non è stato solo segnalato: non è proprio arrivato alla shell.
    expect(ran, 0);
  });

  test('uscire dal workspace era già impedito, con o senza policy', () async {
    // Verificato, non supposto: l'executor risolve i «..» e rifiuta da sé.
    // La policy non aggiunge questa protezione, ne aggiunge altre.
    final escape = '${outside.path}/consentito.txt';

    for (final executor in [
      build(),
      build(policy: ExecutionPolicy.forProject(workspace.path, attended: true)),
    ]) {
      final result = await executor.execute(
        AgentToolCall(tool: ToolType.writeFile, path: escape, content: 'ok'),
      );
      expect(result.ok, isFalse);
    }
    expect(File(escape).existsSync(), isFalse);
  });

  test('il perimetro tiene fuori secrets/ di un progetto utente', () async {
    // Con lockedFiles vuoto — cioè quando l'agente lavora su un progetto
    // DELL'UTENTE, che è il caso normale — niente impediva di riscrivere i
    // suoi segreti. Questo è ciò che il perimetro dichiarato aggiunge.
    final senzaPerimetro = build();
    final prima = await senzaPerimetro.execute(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'secrets/chiave.pem',
        content: 'sovrascritta',
      ),
    );
    expect(prima.ok, isTrue, reason: 'stato di partenza: era permesso');
    File('${workspace.path}/secrets/chiave.pem').deleteSync();

    final conPerimetro = build(
      policy: ExecutionPolicy.forProject(workspace.path, attended: true),
    );
    final dopo = await conPerimetro.execute(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'secrets/chiave.pem',
        content: 'sovrascritta',
      ),
    );

    expect(dopo.ok, isFalse);
    expect(File('${workspace.path}/secrets/chiave.pem').existsSync(), isFalse);
  });

  test(
    'un .env di un progetto utente si scrive (decisione del 2026-11-21)',
    () async {
      final conPerimetro = build(
        policy: ExecutionPolicy.forProject(workspace.path, attended: true),
      );
      final result = await conPerimetro.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: '.env',
          content: 'DEBUG=1\n',
        ),
      );

      expect(result.ok, isTrue, reason: result.output);
      expect(File('${workspace.path}/.env').readAsStringSync(), 'DEBUG=1\n');
    },
  );

  test('il rifiuto torna al modello come testo, non come eccezione', () async {
    final executor = build(policy: ExecutionPolicy.readOnly());

    // Deve poter leggere il motivo e cambiare mossa: è un confine, non un muro.
    await expectLater(
      executor.execute(const AgentToolCall(tool: ToolType.run, command: 'ls')),
      completes,
    );
  });
}

void _executedCommandTests() {
  group('comandi eseguiti e consegna reale', () {
    late Directory ws;

    setUp(() => ws = Directory.systemTemp.createTempSync('bp-delivery'));
    tearDown(() => ws.deleteSync(recursive: true));

    test('i comandi eseguiti vengono registrati con il loro esito', () async {
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        runCommand: (cmd) async => cmd.contains('fallisce')
            ? throw Exception('rosso')
            : const ProcessRunResult.ok('ok'),
        lockedFiles: const {},
        policy: ExecutionPolicy(
          allowedPaths: [ws.path],
          requiredQa: const ['prova'],
        ),
      );

      await executor.execute(
        const AgentToolCall(tool: ToolType.run, command: 'prova qualcosa'),
      );

      expect(executor.executedCommands, hasLength(1));
      expect(executor.executedCommands.single.command, contains('prova'));
      expect(executor.executedCommands.single.ok, isTrue);
    });

    test('consegna verificata sul disco vero, non sulle intenzioni', () async {
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ok'),
        lockedFiles: const {},
        policy: ExecutionPolicy(
          allowedPaths: [ws.path],
          expectedDeliverables: const ['lib/atteso.dart'],
        ),
      );

      expect(executor.checkDelivery()!.missing, ['lib/atteso.dart']);

      await executor.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'lib/atteso.dart',
          content: 'void main() {}',
        ),
      );

      expect(executor.checkDelivery()!.complete, isTrue);
    });

    test(
      'il check dichiarato del progetto conta solo se è davvero girato',
      () async {
        // A recipe project declares its check in .brainiac/project.json; a
        // build task is held to it (requiredQa).
        Directory('${ws.path}/.brainiac').createSync();
        File('${ws.path}/.brainiac/project.json').writeAsStringSync(
          '{"schema":1,"type":"web","recipe":"web.vite-react","kind":"node",'
          '"verify":"npm run build"}',
        );
        File('${ws.path}/package.json').writeAsStringSync('{}');
        final ran = <String>[];
        final executor = AgentToolExecutor(
          workspaceRoot: ws.path,
          runCommand: (cmd) async {
            ran.add(cmd);
            return ProcessRunResult.ok('ok');
          },
          lockedFiles: const {},
          policy: ExecutionPolicy.forProject(
            ws.path,
            attended: false,
            requiredQa: const ['npm run build'],
          ),
        );
        expect(executor.checkDelivery()!.qaNotRun, ['npm run build']);

        await executor.execute(const AgentToolCall(tool: ToolType.verify));

        expect(ran.single, contains('npm run build'));
        expect(executor.checkDelivery()!.complete, isTrue);
      },
    );

    test('senza perimetro non c\'è consegna da verificare', () {
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ok'),
        lockedFiles: const {},
      );
      expect(executor.checkDelivery(), isNull);
    });
  });
}
