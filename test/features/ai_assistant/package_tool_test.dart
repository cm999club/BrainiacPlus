import 'dart:io';

import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/models/package_intent.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PackageIntent: frase ed esecuzione nascono dallo stesso valore', () {
    test('describe dice esattamente cosa succederà', () {
      const install = PackageIntent(
        action: PackageToolAction.install,
        package: 'htop',
        source: 'apt',
      );
      expect(install.describe, 'Installo «htop» da apt.');

      const update = PackageIntent(action: PackageToolAction.updateLists);
      expect(update.describe, 'Aggiorno gli elenchi dei pacchetti.');
    });

    test('la firma distingue pacchetti e sorgenti', () {
      const a = PackageIntent(
        action: PackageToolAction.install,
        package: 'htop',
      );
      const b = PackageIntent(
        action: PackageToolAction.install,
        package: 'htop',
        source: 'snap',
      );
      expect(a.signature, isNot(b.signature));
    });
  });

  group('il tool sotto la policy vera', () {
    late Directory ws;
    late List<PackageIntent> executed;
    late List<PackageIntent> asked;

    setUp(() {
      ws = Directory.systemTemp.createTempSync('pkg_tool');
      executed = [];
      asked = [];
    });
    tearDown(() => ws.deleteSync(recursive: true));

    AgentToolExecutor executor({
      bool attended = true,
      bool readOnly = false,
      bool approve = true,
      PackageActionResult outcome = const PackageActionResult(
        ok: true,
        message: 'htop installato.',
      ),
    }) => AgentToolExecutor(
      workspaceRoot: ws.path,
      policy: ExecutionPolicy.forProject(ws.path, attended: attended),
      readOnly: readOnly,
      runCommand: (_) async => const ProcessRunResult.ok(''),
      packageActor: attended
          ? (intent) async {
              executed.add(intent);
              return outcome;
            }
          : null,
      confirmPackage: attended
          ? (intent) async {
              asked.add(intent);
              return approve;
            }
          : null,
    );

    const call = AgentToolCall(
      tool: ToolType.package,
      action: 'install',
      taskName: 'htop',
    );

    test('conferma → esecuzione, e la conferma riceve L\'INTENT', () async {
      final result = await executor().execute(call);

      expect(result.ok, isTrue, reason: result.output);
      // La frase confermata e l'azione eseguita sono lo stesso valore: il
      // modello non può descrivere una cosa e farne un'altra.
      expect(asked.single.describe, 'Installo «htop» da apt.');
      expect(executed.single.signature, asked.single.signature);
      expect(result.output, 'htop installato.');
    });

    test('un no non esegue, e la stessa richiesta non si ripropone', () async {
      final e = executor(approve: false);

      final first = await e.execute(call);
      expect(first.ok, isFalse);
      expect(executed, isEmpty);
      expect(asked, hasLength(1));

      // Un modello che ricicla la chiamata dopo un «no» sta lavando un
      // rifiuto: la seconda volta non si chiede nemmeno.
      final second = await e.execute(call);
      expect(second.ok, isFalse);
      expect(second.output, contains('Already declined'));
      expect(asked, hasLength(1));
    });

    test(
      'polkit annullato conta come no per le richieste successive',
      () async {
        final e = executor(
          outcome: const PackageActionResult(
            ok: false,
            cancelled: true,
            message: 'Autenticazione annullata: non ho fatto niente.',
          ),
        );

        await e.execute(call);
        expect(executed, hasLength(1));

        final second = await e.execute(call);
        expect(second.output, contains('Already declined'));
        expect(executed, hasLength(1));
      },
    );

    test(
      'non presidiata: rifiuto dal perimetro, confermer mai chiamato',
      () async {
        final result = await executor(attended: false).execute(call);

        expect(result.ok, isFalse);
        // La policy rifiuta prima ancora dei collaboratori null.
        expect(result.output, contains('azione privilegiata'));
        expect(asked, isEmpty);
        expect(executed, isEmpty);
      },
    );

    test('remove e upgrade rimandano alla schermata Pacchetti', () async {
      for (final action in ['remove', 'upgrade']) {
        final result = await executor().execute(
          AgentToolCall(
            tool: ToolType.package,
            action: action,
            taskName: 'htop',
          ),
        );
        expect(result.ok, isFalse, reason: action);
        expect(result.output, contains('Packages screen'), reason: action);
        expect(asked, isEmpty);
      }
    });

    test('plan mode: si dice cosa si farebbe, nessun dialogo', () async {
      final result = await executor(readOnly: true).execute(call);

      expect(result.ok, isTrue);
      expect(result.output, 'PLAN: Installo «htop» da apt.');
      expect(asked, isEmpty);
      expect(executed, isEmpty);
    });

    test('sorgente sconosciuta e nome mancante si rifiutano prima', () async {
      final noName = await executor().execute(
        const AgentToolCall(tool: ToolType.package, action: 'install'),
      );
      expect(noName.ok, isFalse);
      expect(noName.output, contains('name'));

      final badSource = await executor().execute(
        const AgentToolCall(
          tool: ToolType.package,
          action: 'install',
          taskName: 'htop',
          source: 'flatpak',
        ),
      );
      expect(badSource.ok, isFalse);
      expect(badSource.output, contains('flatpak'));
      expect(asked, isEmpty);
    });
  });

  test('catalogo, typeFromName e capacità restano allineati', () {
    expect(AgentToolSchemas.names, contains('package'));
    expect(AgentToolCall.typeFromName('package'), ToolType.package);
    expect(capabilityOf(ToolType.package), CapabilityClass.privilegedAction);
    // E il perimetro presidiato la permette: uno strumento annunciato e
    // vietato è una promessa che la run non può mantenere.
    expect(
      ExecutionPolicy.forProject('/x', attended: true).allowedCapabilities,
      contains(CapabilityClass.privilegedAction),
    );
  });
}
