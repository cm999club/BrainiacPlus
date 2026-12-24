import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/projects_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:flutter_test/flutter_test.dart';

WorkspaceProject proj(String name, {ProjectKind kind = ProjectKind.flutter}) =>
    WorkspaceProject(name: name, path: '/dev/$name', hasLib: true, kind: kind);

void main() {
  group('resolveProject', () {
    final projects = [
      proj('brainiac_plus'),
      proj('brainiac_web', kind: ProjectKind.node),
      proj('Verdeurbano'),
    ];

    test('esatto, poi case-insensitive, poi prefisso', () {
      expect(
        (resolveProject('brainiac_web', projects) as ProjectFound).project.name,
        'brainiac_web',
      );
      expect(
        (resolveProject('VERDEURBANO', projects) as ProjectFound).project.name,
        'Verdeurbano',
      );
      expect(
        (resolveProject('verde', projects) as ProjectFound).project.name,
        'Verdeurbano',
      );
    });

    test('l\'ambiguità è un errore che nomina i candidati', () {
      // Un agente che indovina quale aprire poi ci scrive dentro.
      final match = resolveProject('brainiac', projects);

      expect(match, isA<ProjectAmbiguous>());
      expect(
        (match as ProjectAmbiguous).candidates.map((p) => p.name),
        containsAll(['brainiac_plus', 'brainiac_web']),
      );
    });

    test('non trovato è non trovato', () {
      expect(resolveProject('inesistente', projects), isA<ProjectNotFound>());
      expect(resolveProject('  ', projects), isA<ProjectNotFound>());
    });
  });

  test('formatProjectList: vuoto è una frase, non un elenco vuoto', () {
    expect(formatProjectList(const []), contains('Nessun progetto'));
    final listed = formatProjectList([proj('demo')]);
    expect(listed, contains('demo'));
    expect(listed, contains('FLUTTER'));
    expect(listed, contains('/dev/demo'));
  });

  group('il tool sotto la policy vera', () {
    late Directory ws;
    late List<String> opened;
    late List<({String prompt, String? projectPath})> dispatched;
    late List<List<String>> createdWith;

    setUp(() {
      ws = Directory.systemTemp.createTempSync('projects_tool');
      opened = [];
      dispatched = [];
      createdWith = [];
    });
    tearDown(() => ws.deleteSync(recursive: true));

    AgentToolExecutor executor({
      bool attended = true,
      bool readOnly = false,
      List<WorkspaceProject> projects = const [],
      bool withDispatch = false,
      ToolchainProbe? probe,
    }) => AgentToolExecutor(
      workspaceRoot: ws.path,
      policy: ExecutionPolicy.forProject(ws.path, attended: true),
      readOnly: readOnly,
      runCommand: (_) async => const ProcessRunResult.ok(''),
      listProjects: attended ? () async => projects : null,
      openProject: attended ? opened.add : null,
      dispatchBuildAgent: withDispatch
          ? (prompt, {projectPath}) async {
              dispatched.add((prompt: prompt, projectPath: projectPath));
              return 'task-finto';
            }
          : null,
      createProject: attended
          ? ({
              required name,
              required recipe,
              root,
              craftApps = const [],
            }) async {
              createdWith.add(craftApps);
              // The wizard's controller, with real git and no real verify.
              final c = ProjectCreationController(
                probe: probe ?? ToolchainProbe(),
                shell: (cmd) => Future.value(const ProcessRunResult.ok('')),
                // Hermetic: a temporary HOME with a fake identity.
                git: (args) => runSafeGit(args, safeGit: _hermeticGit(ws)),
              );
              await c.start(
                CreationRequest(
                  recipe: recipe,
                  name: name,
                  root: ws.path,
                  craftApps: craftApps,
                ),
              );
              final st = c.snapshot;
              c.dispose();
              return ScaffoldResult(
                ok: st.phase == CreationPhase.done,
                message: st.message ?? '',
                projectPath: st.projectPath,
                missingTools: st.missingTools,
              );
            }
          : null,
    );

    test('list elenca con toolchain e percorso', () async {
      final result = await executor(
        projects: [proj('demo')],
      ).execute(const AgentToolCall(tool: ToolType.projects, action: 'list'));

      expect(result.ok, isTrue, reason: result.output);
      expect(result.output, contains('demo'));
    });

    test('open risolve, apre, e chiude il turno', () async {
      const call = AgentToolCall(
        tool: ToolType.projects,
        action: 'open',
        taskName: 'demo',
      );

      // Il runner è costruito sulla cartella attiva: un open non terminale
      // sarebbe un agente convinto di aver cambiato stanza mentre è ancora
      // nella vecchia.
      expect(AgentToolExecutor.isTerminal(call), isTrue);
      // «Open» maiuscolo eseguiva il cambio ma sfuggiva al gate: le due
      // decisioni (terminale, dispatch) devono leggere la stessa azione.
      expect(
        AgentToolExecutor.isTerminal(
          const AgentToolCall(
            tool: ToolType.projects,
            action: 'Open',
            taskName: 'demo',
          ),
        ),
        isTrue,
      );

      final result = await executor(projects: [proj('demo')]).execute(call);

      expect(result.ok, isTrue);
      expect(opened, ['/dev/demo']);
      expect(result.output, contains('prossimo messaggio'));
    });

    test('open ambiguo non apre niente e nomina i candidati', () async {
      final result =
          await executor(
            projects: [proj('brainiac_plus'), proj('brainiac_web')],
          ).execute(
            const AgentToolCall(
              tool: ToolType.projects,
              action: 'open',
              taskName: 'brainiac',
            ),
          );

      expect(result.ok, isFalse);
      expect(opened, isEmpty);
      expect(result.output, contains('brainiac_plus'));
      expect(result.output, contains('brainiac_web'));
    });

    test('create crea DAVVERO su disco, riconoscibile', () async {
      final result = await executor().execute(
        const AgentToolCall(
          tool: ToolType.projects,
          action: 'create',
          taskName: 'Demo Api',
          toolchain: 'node',
        ),
      );

      expect(result.ok, isTrue, reason: result.output);
      final path = '${ws.path}/demo_api';
      expect(detectProjectKind(path), ProjectKind.node);
      expect(Directory('$path/.git').existsSync(), isTrue);
      // Il risultato insegna il passo dopo.
      expect(result.output, contains('"action":"open"'));
    });

    test(
      'create con instruction mette in coda un agente, non suggerisce open',
      () async {
        final result = await executor(withDispatch: true).execute(
          const AgentToolCall(
            tool: ToolType.projects,
            action: 'create',
            taskName: 'Demo Api',
            toolchain: 'node',
            instruction: 'crea un\'API per salvare note',
          ),
        );

        expect(result.ok, isTrue, reason: result.output);
        expect(dispatched, hasLength(1));
        expect(dispatched.single.prompt, 'crea un\'API per salvare note');
        expect(dispatched.single.projectPath, '${ws.path}/demo_api');
        // Due scritture concorrenti sulla stessa cartella (il modello che
        // "apre" mentre l'agente in coda ci scrive) sono la corsa da evitare.
        expect(result.output, isNot(contains('"action":"open"')));
      },
    );

    test(
      'create con instruction ma senza un dispatcher cade sull\'apertura',
      () async {
        final result = await executor(withDispatch: false).execute(
          const AgentToolCall(
            tool: ToolType.projects,
            action: 'create',
            taskName: 'Demo Api',
            toolchain: 'node',
            instruction: 'crea un\'API per salvare note',
          ),
        );

        expect(result.ok, isTrue, reason: result.output);
        expect(dispatched, isEmpty);
        expect(result.output, contains('"action":"open"'));
      },
    );

    test(
      'create con instruction ma scaffold fallito non mette in coda niente',
      () async {
        // Una cartella già esistente fa fallire lo scaffold PRIMA del
        // dispatch: non c'è un progetto in cui l'agente potrebbe scrivere.
        Directory('${ws.path}/demo_api').createSync();

        final result = await executor(withDispatch: true).execute(
          const AgentToolCall(
            tool: ToolType.projects,
            action: 'create',
            taskName: 'Demo Api',
            toolchain: 'node',
            instruction: 'crea un\'API per salvare note',
          ),
        );

        expect(result.ok, isFalse);
        expect(dispatched, isEmpty);
      },
    );

    test('create con un tool mancante che apt dà: il risultato nomina i '
        'pacchetti e il tool package', () async {
      // A PATH with nothing on it: the machine running the tests may well
      // have a real cargo.
      final result =
          await executor(
            probe: ToolchainProbe(env: {'PATH': '/nonexistent-bin'}),
          ).execute(
            const AgentToolCall(
              tool: ToolType.projects,
              action: 'create',
              taskName: 'Demo Rust',
              toolchain: 'rust',
            ),
          );

      expect(result.ok, isFalse);
      expect(result.output, contains('Manca cargo'));
      expect(result.output, contains('apt: cargo rustc rust-clippy rustfmt'));
      expect(result.output, contains('"tool":"package"'));
      expect(Directory('${ws.path}/demo_rust').existsSync(), isFalse);
    });

    test(
      'create con un tool mancante che apt non dà: il testo non cambia',
      () async {
        final result =
            await executor(
              probe: ToolchainProbe(env: {'PATH': '/nonexistent-bin'}),
            ).execute(
              const AgentToolCall(
                tool: ToolType.projects,
                action: 'create',
                taskName: 'Demo Api',
                toolchain: 'node',
              ),
            );

        expect(result.ok, isFalse);
        expect(result.output, startsWith('Manca node.'));
        expect(result.output, isNot(contains('apt:')));
        expect(result.output, isNot(contains('"tool":"package"')));
      },
    );

    test('in una run non presidiata si rifiuta, per ogni azione', () async {
      for (final action in ['list', 'open', 'create']) {
        final result = await executor(attended: false).execute(
          AgentToolCall(
            tool: ToolType.projects,
            action: action,
            taskName: 'x',
            toolchain: 'node',
          ),
        );
        expect(result.ok, isFalse, reason: action);
        expect(result.output, contains('unattended'), reason: action);
      }
    });

    test('in plan mode open e create simulano', () async {
      final open = await executor(readOnly: true, projects: [proj('demo')])
          .execute(
            const AgentToolCall(
              tool: ToolType.projects,
              action: 'open',
              taskName: 'demo',
            ),
          );
      expect(open.output, startsWith('PLAN:'));
      expect(opened, isEmpty);

      final create = await executor(readOnly: true).execute(
        const AgentToolCall(
          tool: ToolType.projects,
          action: 'create',
          taskName: 'x',
          toolchain: 'node',
        ),
      );
      expect(create.output, startsWith('PLAN:'));
      expect(Directory('${ws.path}/x').existsSync(), isFalse);
    });

    test(
      'in plan mode, con instruction, l\'anteprima nomina l\'agente in coda',
      () async {
        // Plan mode promette di dire esattamente cosa succederebbe: un
        // agente che si mette a scrivere codice da solo è un effetto ben
        // più grande di «crea una cartella», e va nominato in anteprima.
        final create = await executor(readOnly: true, withDispatch: true)
            .execute(
              const AgentToolCall(
                tool: ToolType.projects,
                action: 'create',
                taskName: 'x',
                toolchain: 'node',
                instruction: 'crea un\'API per salvare note',
              ),
            );

        expect(create.output, startsWith('PLAN:'));
        expect(create.output, contains('crea un\'API per salvare note'));
        expect(dispatched, isEmpty);
      },
    );

    test('create con recipe usa lo stack del catalogo', () async {
      final result = await executor().execute(
        const AgentToolCall(
          tool: ToolType.projects,
          action: 'create',
          taskName: 'Note',
          recipe: 'other.blank',
        ),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(ProjectManifest.load('${ws.path}/note')!.recipe, 'other.blank');
    });

    test('una recipe sconosciuta o nascosta viene rifiutata con gli id', () {
      for (final id in ['api.django', 'legacy.node']) {
        final r = resolveCreateRecipe(recipeId: id);
        expect(r.recipe, isNull, reason: id);
        expect(r.error, contains('api.fastapi'), reason: id);
        // The offered list never names a hidden recipe.
        expect(
          r.error!.split('Use one of:').last,
          isNot(contains('legacy.')),
          reason: id,
        );
      }
      expect(resolveCreateRecipe(toolchain: 'rust').recipe!.id, 'legacy.rust');
      expect(
        resolveCreateRecipe(
          recipeId: 'api.fastapi',
          toolchain: 'rust',
        ).recipe!.id,
        'api.fastapi',
      );
    });

    test('root: solo una cartella dei progetti', () {
      const roots = ['/h/BrainiacPlus/agent_workspace', '/h/sviluppo'];
      expect(resolveCreationRoot(null, roots, home: '/h'), roots.first);
      expect(resolveCreationRoot('~/sviluppo/', roots, home: '/h'), roots.last);
      expect(resolveCreationRoot('/etc', roots, home: '/h'), isNull);
      expect(resolveCreationRoot('~/sviluppo/../x', roots, home: '/h'), isNull);
    });

    test('create di una recipe creativa collega le sue app', () async {
      final result = await executor().execute(
        const AgentToolCall(
          tool: ToolType.projects,
          action: 'create',
          taskName: 'bar',
          recipe: 'creative.brand',
        ),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(createdWith.single, ['vectorcraft', 'photocraft', 'designcraft']);
      expect(const ProjectCraftLinkStore().read('${ws.path}/bar').apps, [
        'vectorcraft',
        'photocraft',
        'designcraft',
      ]);
      expect(
        Directory('${ws.path}/bar/assets/vectorcraft').existsSync(),
        isTrue,
      );
    });

    test('apps vince sulla recipe; gli id sconosciuti sono detti', () async {
      final result = await executor().execute(
        const AgentToolCall(
          tool: ToolType.projects,
          action: 'create',
          taskName: 'bar',
          recipe: 'creative.brand',
          apps: 'photocraft, nope',
        ),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(createdWith.single, ['photocraft']);
      expect(const ProjectCraftLinkStore().read('${ws.path}/bar').apps, [
        'photocraft',
      ]);
      expect(result.output, contains('app sconosciuta ignorata: nope'));
    });

    test('apps su una recipe non creativa: il link, nessuna cartella di '
        'asset', () async {
      final result = await executor().execute(
        const AgentToolCall(
          tool: ToolType.projects,
          action: 'create',
          taskName: 'note',
          recipe: 'other.blank',
          apps: 'VectorCraft',
        ),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(const ProjectCraftLinkStore().read('${ws.path}/note').apps, [
        'vectorcraft',
      ]);
      expect(Directory('${ws.path}/note/assets').existsSync(), isFalse);
    });

    test('il launcher non è un\'app da collegare', () async {
      final result = await executor().execute(
        const AgentToolCall(
          tool: ToolType.projects,
          action: 'create',
          taskName: 'note',
          recipe: 'other.blank',
          apps: 'artcraft-launcher',
        ),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(createdWith.single, isEmpty);
      expect(
        result.output,
        contains('app sconosciuta ignorata: artcraft-launcher'),
      );
    });

    test('in plan mode create nomina le app che collegherebbe', () async {
      final result = await executor(readOnly: true).execute(
        const AgentToolCall(
          tool: ToolType.projects,
          action: 'create',
          taskName: 'bar',
          recipe: 'creative.photo',
        ),
      );
      expect(result.ok, isTrue);
      expect(createdWith, isEmpty);
      expect(result.output, contains('lightcraft'));
    });

    test('lo schema elenca le sette recipe creative e l\'argomento apps', () {
      final text = AgentToolSchemas.all.toString();
      for (final id in const [
        'creative.brand',
        'creative.video',
        'creative.photo',
        'creative.docs',
        'creative.cad',
        'creative.3d',
        'creative.custom',
      ]) {
        expect(text, contains(id), reason: id);
      }
      expect(text, contains('app creative da collegare'));
      // The valid ids are in the description, as the recipe ids are.
      expect(text, contains('cadcraft'));
      expect(text, isNot(contains('Optional: a creative')));
    });

    test(
      'apps fatti solo di id sbagliati: restano le app della recipe',
      () async {
        final result = await executor().execute(
          const AgentToolCall(
            tool: ToolType.projects,
            action: 'create',
            taskName: 'bar',
            recipe: 'creative.brand',
            apps: 'vectorkraft',
          ),
        );
        expect(result.ok, isTrue, reason: result.output);
        expect(createdWith.single, [
          'vectorcraft',
          'photocraft',
          'designcraft',
        ]);
        expect(
          result.output,
          contains('app sconosciuta ignorata: vectorkraft'),
        );
      },
    );

    test('il parser legge apps, anche come lista', () {
      final parser = ToolCallParser();
      final one = parser
          .parse(
            '```tool\n{"tool":"projects","action":"create","name":"bar",'
            '"apps":"photocraft, vectorcraft"}\n```',
          )
          .single;
      expect(one.apps, 'photocraft, vectorcraft');
      final list = parser
          .parse(
            '```tool\n{"tool":"projects","action":"create","name":"bar",'
            '"apps":["photocraft","vectorcraft"]}\n```',
          )
          .single;
      expect(list.apps, 'photocraft,vectorcraft');
      expect(ToolCallParser.renderBlock(one), contains('"apps"'));
    });

    test('lo schema elenca gli stack dal catalogo', () {
      final text = AgentToolSchemas.all.toString();
      expect(text, contains('api.fastapi'));
      expect(text, isNot(contains('legacy.node')));
    });

    test('un toolchain sconosciuto viene rifiutato con l\'elenco', () async {
      final result = await executor().execute(
        const AgentToolCall(
          tool: ToolType.projects,
          action: 'create',
          taskName: 'x',
          toolchain: 'cobol',
        ),
      );

      expect(result.ok, isFalse);
      expect(result.output, contains('flutter, dart, node'));
    });
  });

  test('catalogo, typeFromName e capacità restano allineati', () {
    expect(AgentToolSchemas.names, contains('projects'));
    expect(AgentToolCall.typeFromName('projects'), ToolType.projects);
    expect(
      const ExecutionPolicy().allowedCapabilities,
      contains(capabilityOf(ToolType.projects)),
    );
  });

  test('le parole per web e generico arrivano al kind giusto', () {
    expect(kindFromWord('web'), ProjectKind.web);
    expect(kindFromWord('sito'), ProjectKind.web);
    expect(kindFromWord('generico'), ProjectKind.generic);
    expect(kindFromWord('qualsiasi'), ProjectKind.generic);
    expect(kindFromWord('vuoto'), ProjectKind.generic);
    expect(kindFromWord('cobol'), isNull);
  });

  group('createdProjectMessage', () {
    test('dice le app collegate', () {
      final m = createdProjectMessage(
        name: 'bar',
        recipeLabel: 'Identità visiva',
        path: '/w/bar',
        craftLinked: const ['vectorcraft', 'photocraft'],
      );
      expect(m, startsWith('Creato bar (Identità visiva) in /w/bar.'));
      expect(m, contains('App collegate: VectorCraft, PhotoCraft.'));
    });

    test('senza app non ne parla', () {
      final m = createdProjectMessage(
        name: 'note',
        recipeLabel: 'Cartella vuota',
        path: '/w/note',
      );
      expect(m, 'Creato note (Cartella vuota) in /w/note.');
    });

    test('un collegamento non scritto è detto, non taciuto', () {
      final m = createdProjectMessage(
        name: 'bar',
        recipeLabel: 'Identità visiva',
        path: '/w/bar',
        craftLinkFailed: true,
      );
      expect(m, contains('non sono collegate'));
      expect(m, isNot(contains('App collegate')));
    });

    test('la verifica rossa resta detta', () {
      final m = createdProjectMessage(
        name: 'x',
        recipeLabel: 'Prova',
        path: '/w/x',
        verifyOk: false,
      );
      expect(m, contains('la sua verifica iniziale non passa'));
    });
  });

  group('projects create fallito a metà', () {
    test('se la cartella è già stata scritta, il messaggio la nomina', () {
      final text = createProjectFailureMessage(
        'Comando fallito: flutter create',
        partialPath: '/home/u/dev/demo_api',
      );

      expect(text, startsWith('Comando fallito: flutter create'));
      expect(text, contains('/home/u/dev/demo_api'));
      expect(text, contains('parziale'));
    });

    test('nessuna cartella scritta, nessuna nota: il messaggio resta', () {
      expect(createProjectFailureMessage('Manca docker.'), 'Manca docker.');
    });

    test('la cartella annotata come parziale è nominata solo se esiste', () {
      expect(
        partialFolderLeft('/dev/demo', exists: (p) => p == '/dev/demo'),
        '/dev/demo',
      );
      // Il percorso è fissato prima di scrivere nulla: se la cartella non
      // c'è, il messaggio non deve chiederne la rimozione.
      expect(partialFolderLeft('/dev/demo', exists: (_) => false), isNull);
      expect(partialFolderLeft(null, exists: (_) => true), isNull);
    });

    test('un messaggio che nomina già la cartella non la ripete', () {
      const msg = 'Interrotto. La cartella parziale è in /dev/demo.';
      expect(createProjectFailureMessage(msg, partialPath: '/dev/demo'), msg);
    });
  });
}

/// SafeGit with a temporary HOME next to [ws] holding only a fake identity:
/// never the machine's ~/.gitconfig.
SafeGit _hermeticGit(Directory ws) {
  final home = Directory('${ws.path}.home')..createSync(recursive: true);
  addTearDown(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });
  File('${home.path}/.gitconfig').writeAsStringSync(
    '[user]\n\tname = Test\n\temail = test@example.invalid\n',
  );
  return SafeGit(environment: {'PATH': '/usr/bin:/bin', 'HOME': home.path});
}
