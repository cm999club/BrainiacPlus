import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show buildAgenticRunner;
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/apps_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart'
    show isChangingTool;
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('formatCraftAppList: una riga per app, mai il catalogo intero', () {
    final text = formatCraftAppList(craftSuite, const {
      'photocraft': CraftInstall(version: '0.8.2', installation: 'user'),
    });

    expect(text, contains('1 di 12 installate'));
    expect(text, contains('photocraft · PhotoCraft · Fotoritocco · 0.8.2'));
    expect(
      text,
      contains('gridcraft · GridCraft · Fogli di calcolo · non installata'),
    );
    // Ogni carattere qui è prefill: niente estensioni, niente launcher (non
    // è un'app da aprire con un file).
    expect(text, isNot(contains('psd')));
    expect(text, isNot(contains('artcraft-launcher')));
  });

  test('resolveAppFilePath: relativo dal lavoro, ~/ dalla home', () {
    expect(
      resolveAppFilePath('foto.png', workspaceRoot: '/ws'),
      '/ws/foto.png',
    );
    expect(resolveAppFilePath('a/../b.png', workspaceRoot: '/ws'), '/ws/b.png');
    expect(
      resolveAppFilePath('~/Immagini/x.png', workspaceRoot: '/ws', home: '/h'),
      '/h/Immagini/x.png',
    );
    expect(
      resolveAppFilePath('  /tmp/y.pdf ', workspaceRoot: '/ws'),
      '/tmp/y.pdf',
    );
  });

  group('appFileRefusal: segreti e file protetti non vanno a un\'app', () {
    String? refusal(String file, {Set<String> locked = const {}}) =>
        appFileRefusal(
          file,
          workspaceRoot: '/ws',
          home: '/h',
          lockedFiles: locked,
        );

    test('.env e .env.qualcosa, ovunque', () {
      for (final f in [
        '/ws/.env',
        '/h/progetto/.env.local',
        '/altrove/.env.production',
        '/ws/.ENV',
      ]) {
        expect(refusal(f), contains('.env'), reason: f);
      }
    });

    test('chiavi: .key e .pem, maiuscole comprese', () {
      for (final f in ['/h/certs/server.pem', '/ws/a/id.KEY', '/x/ca.Pem']) {
        expect(refusal(f), isNotNull, reason: f);
      }
    });

    test('key.properties, la firma di Android', () {
      expect(refusal('/ws/android/key.properties'), contains('key.properties'));
    });

    test('tutto sotto ~/.ssh e ~/.gnupg, qualunque estensione', () {
      expect(refusal('/h/.ssh/id_ed25519'), contains('.ssh'));
      expect(refusal('/h/.ssh/config.png'), contains('.ssh'));
      expect(refusal('/h/.gnupg/pubring.kbx'), contains('.gnupg'));
    });

    test('dentro i sottoalberi che nessuna run tocca (alwaysForbidden)', () {
      for (final f in [
        '/ws/.git/config',
        '/ws/secrets/logo.png',
        '/ws/build/app/icon.png',
        '/ws/.brainiac/project.json',
      ]) {
        expect(refusal(f), isNotNull, reason: f);
      }
      // Lo stesso elenco della policy, non una copia.
      for (final name in ExecutionPolicy.alwaysForbidden) {
        expect(refusal(p.join('/ws', name, 'x.png')), isNotNull, reason: name);
      }
    });

    test('il logo e l\'identità del progetto si possono consegnare a un\'app: '
        'sono protetti in scrittura, non nascosti', () {
      for (final f in [
        '/ws/.brainiac/identity/logo.png',
        '/ws/.brainiac/identity/logo.svg',
        '/ws/.brainiac/identity.json',
      ]) {
        expect(refusal(f), isNull, reason: f);
      }
      // Il resto di .brainiac che l'agente propone soltanto resta fuori.
      expect(refusal('/ws/.brainiac/rules.md'), isNotNull);
      expect(refusal('/ws/.brainiac/project.json'), isNotNull);
    });

    test('i file protetti del workspace', () {
      expect(
        refusal('/ws/pubspec.yaml', locked: {'pubspec.yaml'}),
        contains('protected'),
      );
      expect(refusal('/ws/pubspec.yaml'), isNull);
    });

    test('il resto passa: foto, documenti, nomi che somigliano soltanto', () {
      for (final f in [
        '/ws/foto.png',
        '/h/Immagini/vacanze.jpg',
        '/ws/environment.png',
        '/ws/.envrc',
        '/ws/monkey.png',
        '/ws/keynote.pptx',
        '/altrove/build/out.png',
        '/h/.sshfoto/x.png',
      ]) {
        expect(refusal(f), isNull, reason: f);
      }
    });
  });

  group('il tool sotto la policy vera', () {
    late Directory ws;
    late List<({String app, String? file})> launched;

    setUp(() {
      ws = Directory.systemTemp.createTempSync('apps_tool');
      launched = [];
    });
    tearDown(() => ws.deleteSync(recursive: true));

    /// Un file vero nella cartella di lavoro: il tool guarda il disco.
    String touch(String rel) => p.normalize(
      (File(p.join(ws.path, rel))..createSync(recursive: true)).path,
    );

    AgentToolExecutor executor({
      bool attended = true,
      bool attendedPolicy = true,
      bool readOnly = false,
      Map<String, CraftInstall> installed = const {},
      CraftAppLister? lister,
      CraftLaunchResult? launchResult,
      List<CraftApp> Function()? catalogue,
    }) => AgentToolExecutor(
      craftCatalogue: catalogue,
      workspaceRoot: ws.path,
      policy: ExecutionPolicy.forProject(ws.path, attended: attendedPolicy),
      readOnly: readOnly,
      runCommand: (_) async => const ProcessRunResult.ok(''),
      listCraftApps: attended ? (lister ?? () async => installed) : null,
      launchCraftApp: attended
          ? (app, {file}) async {
              launched.add((app: app.id, file: file));
              return launchResult ?? CraftLaunchResult.ok('Aperta ${app.name}');
            }
          : null,
    );

    AgentToolCall open({String? name, String? path, String action = 'open'}) =>
        AgentToolCall(
          tool: ToolType.apps,
          action: action,
          taskName: name,
          path: path,
        );

    test('list: le 12 app con la versione installata', () async {
      final result = await executor(
        installed: const {
          'gridcraft': CraftInstall(version: '0.4.1', installation: 'user'),
        },
      ).execute(const AgentToolCall(tool: ToolType.apps, action: 'list'));

      expect(result.ok, isTrue, reason: result.output);
      expect(
        result.output,
        contains('gridcraft · GridCraft · Fogli di calcolo · 0.4.1'),
      );
      expect(
        result.output,
        contains('photocraft · PhotoCraft · Fotoritocco · non installata'),
      );
      expect(launched, isEmpty);
    });

    test('le app che arrivano dal Launcher si elencano e si aprono', () async {
      const ani = CraftApp(
        id: 'anicraft',
        name: 'AniCraft',
        labelIt: 'Animazione vettoriale 2D',
        repo: 'storytold/anicraft',
        curated: false,
      );
      List<CraftApp> apps() => [...craftSuite, ani, craftLauncher];
      final list = await executor(
        catalogue: apps,
        installed: const {
          'anicraft': CraftInstall(
            version: '0.2.1',
            installation: 'user',
            kind: CraftInstallKind.appImage,
            path: '/h/Applications/anicraft.AppImage',
          ),
        },
      ).execute(const AgentToolCall(tool: ToolType.apps, action: 'list'));
      expect(list.output, contains('1 di 13 installate'));
      expect(
        list.output,
        contains('anicraft · AniCraft · Animazione vettoriale 2D · 0.2.1'),
      );
      expect(list.output, isNot(contains('artcraft-launcher')));

      final opened = await executor(
        catalogue: apps,
      ).execute(open(name: 'AniCraft'));
      expect(opened.ok, isTrue, reason: opened.output);
      expect(launched.single.app, 'anicraft');

      final unknown = await executor(
        catalogue: apps,
      ).execute(open(name: 'nessuna'));
      expect(unknown.output, contains('anicraft'));
    });

    test(
      'list: flatpak che fallisce è un passo fallito, non un crash',
      () async {
        final result = await executor(
          lister: () async =>
              throw const CraftSuiteException('flatpak list: uscita 1'),
        ).execute(const AgentToolCall(tool: ToolType.apps, action: 'list'));

        expect(result.ok, isFalse);
        expect(result.output, contains('flatpak list: uscita 1'));
        expect(result.output, isNot(startsWith('tool crashed')));
      },
    );

    test(
      'open per nome: id, nome, maiuscole, prefisso; non terminale',
      () async {
        for (final name in ['gridcraft', 'GridCraft', 'GRIDCRAFT', 'grid']) {
          final result = await executor().execute(open(name: name));
          expect(result.ok, isTrue, reason: '$name: ${result.output}');
          expect(result.output, 'Aperta GridCraft', reason: name);
        }
        // «Open» maiuscolo: la stessa azione, come per projects.
        final upper = await executor().execute(
          open(name: 'gridcraft', action: 'Open'),
        );
        expect(upper.ok, isTrue, reason: upper.output);

        expect(launched.map((l) => l.app), List.filled(5, 'gridcraft'));
        expect(launched.every((l) => l.file == null), isTrue);
        // Aprire una finestra non cambia la cartella della run: il modello
        // prosegue, e chiude con done.
        expect(AgentToolExecutor.isTerminal(open(name: 'gridcraft')), isFalse);
      },
    );

    test('open con nome e file apre quell\'app con quel file', () async {
      final csv = touch('conti.csv');

      final result = await executor().execute(
        open(name: 'gridcraft', path: csv),
      );

      expect(result.ok, isTrue, reason: result.output);
      expect(launched, [(app: 'gridcraft', file: csv)]);
    });

    test('open con il solo file sceglie l\'app dal tipo', () async {
      final png = touch('foto.png');
      final raw = touch('scatto.CR3');

      await executor().execute(open(path: png));
      await executor().execute(open(path: raw));

      expect(launched, [
        (app: 'photocraft', file: png),
        (app: 'lightcraft', file: raw),
      ]);
    });

    test('un percorso relativo parte dalla cartella di lavoro', () async {
      final docx = touch('docs/lettera.docx');

      final result = await executor().execute(open(path: 'docs/lettera.docx'));

      expect(result.ok, isTrue, reason: result.output);
      expect(launched, [(app: 'wordcraft', file: docx)]);
    });

    test('un file che non c\'è, o una cartella, non apre niente', () async {
      Directory(p.join(ws.path, 'cartella')).createSync();

      for (final path in ['manca.png', 'cartella']) {
        final result = await executor().execute(
          open(name: 'photocraft', path: path),
        );
        expect(result.ok, isFalse, reason: path);
        expect(result.output, contains(path), reason: path);
      }
      expect(launched, isEmpty);
    });

    test('un tipo di file che nessuna app apre chiede il nome', () async {
      touch('note.xyz');

      final result = await executor().execute(open(path: 'note.xyz'));

      expect(result.ok, isFalse);
      expect(result.output, contains('"name"'));
      expect(launched, isEmpty);
    });

    test('senza nome né file non indovina', () async {
      final result = await executor().execute(open());

      expect(result.ok, isFalse);
      expect(result.output, contains('"name"'));
      expect(result.output, contains('"path"'));
      expect(launched, isEmpty);
    });

    test('un nome ambiguo non apre niente e nomina i candidati', () async {
      final result = await executor().execute(open(name: 'de'));

      expect(result.ok, isFalse);
      expect(result.output, contains('DesignCraft'));
      expect(result.output, contains('DeckCraft'));
      expect(launched, isEmpty);
    });

    test('un nome sconosciuto elenca gli id delle app', () async {
      final result = await executor().execute(open(name: 'photoshop'));

      expect(result.ok, isFalse);
      expect(result.output, contains('photoshop'));
      expect(result.output, contains('photocraft'));
      expect(result.output, contains('gridcraft'));
      expect(launched, isEmpty);
    });

    test(
      'un\'azione sconosciuta o assente elenca quelle che ci sono',
      () async {
        for (final action in ['close', null]) {
          final result = await executor().execute(
            AgentToolCall(
              tool: ToolType.apps,
              action: action,
              taskName: 'gridcraft',
            ),
          );
          expect(result.ok, isFalse, reason: '$action');
          expect(result.output, contains('list, open'), reason: '$action');
        }
        expect(launched, isEmpty);
      },
    );

    test('in plan mode open dice cosa aprirebbe, e non apre', () async {
      final png = touch('foto.png');

      final result = await executor(readOnly: true).execute(open(path: png));

      expect(result.ok, isTrue, reason: result.output);
      expect(result.output, startsWith('PLAN:'));
      expect(result.output, contains('PhotoCraft'));
      expect(launched, isEmpty);
    });

    test('in una run non presidiata si rifiuta, per ogni azione', () async {
      for (final action in ['list', 'open', 'link', 'unlink', 'tools']) {
        final result = await executor(attended: false).execute(
          AgentToolCall(
            tool: ToolType.apps,
            action: action,
            taskName: 'gridcraft',
          ),
        );
        expect(result.ok, isFalse, reason: action);
        expect(result.output, contains('Refused:'), reason: action);
        expect(result.output, contains('unattended'), reason: action);
      }
      expect(launched, isEmpty);
    });

    test('la policy non presidiata è la seconda serratura', () async {
      final e = executor(attendedPolicy: false);

      final opened = await e.execute(open(name: 'gridcraft'));
      expect(opened.ok, isFalse);
      expect(opened.output, startsWith('Rifiutato dal perimetro'));
      expect(launched, isEmpty);

      // list è una lettura (capabilityOfCall): il perimetro la lascia.
      final listed = await e.execute(
        const AgentToolCall(tool: ToolType.apps, action: 'list'),
      );
      expect(listed.ok, isTrue, reason: listed.output);
    });

    test('un segreto non parte, nemmeno con il nome dell\'app né in plan '
        'mode', () async {
      touch('.env');
      touch('certs/server.pem');
      touch('android/key.properties');
      touch('.git/config');
      touch('pubspec.yaml');

      for (final path in [
        '.env',
        'certs/server.pem',
        'android/key.properties',
        '.git/config',
        'pubspec.yaml',
      ]) {
        for (final readOnly in [false, true]) {
          final result = await executor(
            readOnly: readOnly,
          ).execute(open(name: 'wordcraft', path: path));
          expect(result.ok, isFalse, reason: path);
          expect(result.output, startsWith('Refused:'), reason: path);
          expect(result.output, contains(path), reason: path);
        }
      }
      expect(launched, isEmpty);
    });

    test(
      'un link con un nome innocuo verso una chiave non la consegna',
      () async {
        final key = touch('certs/server.pem');
        Link(p.join(ws.path, 'foto.png')).createSync(key);

        final result = await executor().execute(open(path: 'foto.png'));

        expect(result.ok, isFalse);
        expect(result.output, startsWith('Refused:'));
        expect(launched, isEmpty);
      },
    );

    test('l\'esito del lancio arriva al modello così com\'è', () async {
      final result = await executor(
        launchResult: const CraftLaunchResult.failed(
          'GridCraft non è installata.',
        ),
      ).execute(open(name: 'gridcraft'));

      expect(result.ok, isFalse);
      expect(result.output, 'GridCraft non è installata.');
      expect(launched, hasLength(1));
    });
  });

  group('buildAgenticRunner', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('apps_runner'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('passa lister e launcher; senza (la coda) il tool rifiuta', () async {
      final opened = <String>[];
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: OllamaService(),
        projectPath: dir.path,
        planMode: false,
        attended: true,
        listCraftApps: () async => const {},
        launchCraftApp: (app, {file}) async {
          opened.add(app.id);
          return CraftLaunchResult.ok('Aperta ${app.name}');
        },
      );

      final ok = await runner.executor.execute(
        const AgentToolCall(
          tool: ToolType.apps,
          action: 'open',
          taskName: 'gridcraft',
        ),
      );
      expect(ok.ok, isTrue, reason: ok.output);
      expect(opened, ['gridcraft']);

      // Come la coda in background: nessun collaboratore.
      final background = buildAgenticRunner(
        use: ModelUse.backgroundStep,
        ollama: OllamaService(),
        projectPath: dir.path,
        planMode: false,
        attended: false,
      );
      final refused = await background.executor.execute(
        const AgentToolCall(tool: ToolType.apps, action: 'list'),
      );
      expect(refused.ok, isFalse);
      expect(refused.output, contains('unattended'));
    });
  });

  test('catalogo, typeFromName e capacità restano allineati', () {
    expect(AgentToolSchemas.names, contains('apps'));
    expect(AgentToolSchemas.names.last, 'done');
    expect(AgentToolCall.typeFromName('apps'), ToolType.apps);
    expect(
      const ExecutionPolicy().allowedCapabilities,
      contains(capabilityOf(ToolType.apps)),
    );
    final schema = AgentToolSchemas.all.firstWhere(
      (t) => (t['function'] as Map)['name'] == 'apps',
    );
    final params = (schema['function'] as Map)['parameters'] as Map;
    final props = params['properties'] as Map;
    expect(params['required'], ['action']);
    expect(props.keys, containsAll(['action', 'name', 'path']));
    expect((props['action'] as Map)['enum'], [
      'list',
      'open',
      'link',
      'unlink',
      'tools',
    ]);
  });

  test('apps apre finestre (modifica dell\'app); list è una lettura', () {
    expect(capabilityOf(ToolType.apps), CapabilityClass.appStateMutation);
    expect(
      capabilityOfCall(
        const AgentToolCall(tool: ToolType.apps, action: 'open'),
      ),
      CapabilityClass.appStateMutation,
    );
    for (final action in ['list', ' List ']) {
      expect(
        capabilityOfCall(AgentToolCall(tool: ToolType.apps, action: action)),
        CapabilityClass.retrieval,
        reason: action,
      );
    }
  });

  test('il parser legge i campi del tool', () {
    final calls = ToolCallParser().parseNative(const [
      NativeToolCall(
        id: 'c1',
        name: 'apps',
        arguments: '{"action":"open","name":"gridcraft","path":"conti.csv"}',
      ),
    ]);

    expect(calls, hasLength(1));
    expect(calls.single.tool, ToolType.apps);
    expect(calls.single.action, 'open');
    expect(calls.single.taskName, 'gridcraft');
    expect(calls.single.path, 'conti.csv');
  });

  test('un\'app aperta è un cambiamento, e in chat il passo si legge «app '
      'creative», per list come per open', () {
    // Come projects: senza, una run che apre davvero la finestra chiesta
    // chiudeva con «Si è conclusa senza toccare niente».
    expect(isChangingTool(ToolType.apps), isTrue);
    final opened = toolResultMarkdown(
      const ToolResult(
        call: AgentToolCall(
          tool: ToolType.apps,
          action: 'open',
          path: '/x/foto.png',
        ),
        ok: true,
        output: 'Aperta PhotoCraft con foto.png',
      ),
    );
    expect(opened, startsWith('**✓ app creative** `/x/foto.png`'));
    // Un verbo («apre») mentiva su list, che non apre niente.
    final listed = toolResultMarkdown(
      const ToolResult(
        call: AgentToolCall(tool: ToolType.apps, action: 'list'),
        ok: true,
        output: 'App creative (0 di 12 installate):',
      ),
    );
    expect(listed, startsWith('**✓ app creative** · '));
  });
}
