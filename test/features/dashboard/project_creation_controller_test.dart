import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/postgres_addon.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/port_allocator.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/scaffold_runner.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_description_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart'
    show appHomeDir;
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/new_project_check.dart';

Recipe _recipe({
  List<RecipeStep> steps = const [],
  ProjectKind kind = ProjectKind.generic,
  List<ToolReq> requires = const [],
  bool needsPort = false,
  String? verify = 'check-it',
  AppType type = AppType.other,
  Map<String, String> files = const {'README.md': '# ciao\n'},
}) => Recipe(
  id: 'test.recipe',
  type: type,
  kind: kind,
  label: 'Prova',
  blurb: 'b',
  requires: requires,
  steps: steps,
  needsPort: needsPort,
  shape: needsPort ? RunShape.server : RunShape.none,
  run: needsPort ? 'serve --port {port}' : null,
  verify: verify,
  files: (_) => files,
);

ProcessRunResult _ok([String out = '']) =>
    ProcessRunResult(exitCode: 0, stdout: out, stderr: '');
ProcessRunResult _red(String err) =>
    ProcessRunResult(exitCode: 1, stdout: '', stderr: err);

void main() {
  late Directory root;
  late List<String> commands;
  late ProcessRunResult verifyResult;
  late List<(String, String)> queued;
  late List<List<String>> queuedQa;
  late DateTime clock;
  String? refusal;
  bool? gitSawBrainiac;
  bool? gitSawDescription;

  setUp(() {
    root = Directory.systemTemp.createTempSync('creation');
    commands = [];
    verifyResult = _ok();
    queued = [];
    queuedQa = [];
    clock = DateTime(2026, 10, 9, 12);
    refusal = null;
    gitSawBrainiac = null;
    gitSawDescription = null;
  });
  tearDown(() => root.deleteSync(recursive: true));

  ProjectCreationController controller({
    Set<int> busy = const {},
    String path = '/usr/bin:/bin',
  }) => ProjectCreationController(
    // Only the test's own PATH: `sh` and coreutils, never the real
    // toolchains of this machine.
    probe: ToolchainProbe(env: {'PATH': path}),
    runner: () => ScaffoldRunner(killGrace: const Duration(seconds: 1)),
    ports: PortAllocator(isFree: (p) async => !busy.contains(p)),
    usedPorts: () => {5100},
    shell: (c) async {
      commands.add(c);
      return c.contains('check-it') ? verifyResult : _ok();
    },
    git: (args) async {
      commands.add('git ${args.join(' ')}');
      if (args.contains('init')) {
        final dir = args[1];
        gitSawBrainiac = File('$dir/.brainiac/project.json').existsSync();
        gitSawDescription = File('$dir/.brainiac/description.md').existsSync();
      }
      return _ok();
    },
    enqueue: (brief, path, qa) {
      queued.add((brief, path));
      queuedQa.add(qa);
      return 'task-1';
    },
    refusal: (_) => refusal,
    now: () => clock,
  );

  CreationRequest request(Recipe r, {List<String> features = const []}) =>
      CreationRequest(
        recipe: r,
        name: 'Demo App',
        root: root.path,
        description: 'Una prova',
        features: features,
        agentBrief: 'Costruisci la prima schermata',
      );

  test('creates the project: every stage done, .brainiac written, the '
      'project\'s own check run, the agent queued', () async {
    final c = controller(busy: {5101});
    final r = _recipe(
      steps: const [
        RecipeStep(['mkdir', '{dir}']),
      ],
      needsPort: true,
    );
    await c.start(request(r, features: ['Login', '  ', 'Lista']));

    final s = c.state;
    expect(s.phase, CreationPhase.done, reason: s.message);
    final dir = '${root.path}/demo_app';
    expect(s.projectPath, dir);
    expect(s.stages.map((x) => x.state), everyElement(StageState.done));
    expect(s.stages[2].label, 'Eseguo mkdir');
    expect(File('$dir/README.md').readAsStringSync(), '# ciao\n');

    final manifest = ProjectManifest.load(dir)!;
    expect(manifest.recipe, 'test.recipe');
    // 5100 is another project's, 5101 is busy on this machine.
    expect(manifest.port, 5102);
    expect(manifest.run, 'serve --port 5102');

    final rules = File('$dir/.brainiac/rules.md').readAsStringSync();
    expect(rules, contains('# Demo App'));
    expect(rules, contains('Una prova'));
    expect(rules, contains('Stack: Prova'));
    expect(rules, contains('2026-10-09'));
    final plan = File('$dir/.brainiac/plan.md').readAsStringSync();
    expect(plan, contains('Login'));
    expect(plan, contains('Lista'));

    expect(commands.take(3), [
      'git -C $dir init -q',
      'git -C $dir add -A',
      'git -C $dir commit -q -m Progetto creato da BrainiacPlus (${r.id})',
    ]);
    // The first commit is the whole project, .brainiac included.
    expect(gitSawBrainiac, isTrue);
    expect(commands.last, "cd '$dir' && check-it");
    expect(s.verifyOk, isTrue);
    expect(queued, [('Costruisci la prima schermata', dir)]);
    // The agent is held to the project's own check.
    expect(queuedQa, [
      ['check-it'],
    ]);
    expect(s.agentNote, 'In coda');
  });

  group('cinematic scroll', () {
    Future<String> make(String recipe) async {
      final c = controller();
      await c.start(
        CreationRequest(
          recipe: recipeById(recipe)!,
          name: 'Demo App',
          root: root.path,
        ),
      );
      expect(c.state.phase, CreationPhase.done, reason: c.state.message);
      return '${c.state.projectPath}/.brainiac/skills';
    }

    test('a site starts with the skill and its engine', () async {
      final skills = await make('site.static');
      expect(File('$skills/cinematic-scroll.md').existsSync(), isTrue);
      expect(File('$skills/cinematic-scroll.js').existsSync(), isTrue);
    });

    test('what has no pages does not', () async {
      final skills = await make('creative.docs');
      expect(File('$skills/cinematic-scroll.md').existsSync(), isFalse);
    });
  });

  group('the team', () {
    List<String> agentsIn(String dir) => [
      for (final a in const ProjectAgentsService().list(dir)) a.id,
    ];

    Future<CreationState> make({List<String>? team, String? recipe}) async {
      final c = controller();
      await c.start(
        CreationRequest(
          recipe: recipe == null ? _recipe() : recipeById(recipe)!,
          name: 'Demo App',
          root: root.path,
          team: team,
        ),
      );
      expect(c.state.phase, CreationPhase.done, reason: c.state.message);
      return c.state;
    }

    test('nobody chose: the one that fits what is made, written before the '
        'first commit', () async {
      final s = await make(recipe: 'creative.photo');
      expect(agentsIn(s.projectPath!), ['controllo-finale', 'fotografia']);
      expect(s.team, ['Controllo finale', 'Fotografia']);
      expect(gitSawBrainiac, isTrue);
    });

    test('the one the person chose, unknown names dropped', () async {
      final s = await make(
        recipe: 'creative.photo',
        team: ['grafica', 'nessuno'],
      );
      expect(agentsIn(s.projectPath!), ['grafica']);
    });

    test('nobody, when the person took everyone away', () async {
      final s = await make(recipe: 'creative.photo', team: const []);
      expect(agentsIn(s.projectPath!), isEmpty);
      expect(s.team, isEmpty);
    });
  });

  group('.brainiac/craft.json', () {
    CreationRequest withApps(Recipe r, List<String> apps) => CreationRequest(
      recipe: r,
      name: 'Demo App',
      root: root.path,
      craftApps: apps,
    );

    test('the chosen apps are linked, and no assets folder is forced on a '
        'recipe that is not creative', () async {
      final c = controller();
      await c.start(withApps(recipeById('other.blank')!, ['photocraft']));
      expect(c.state.phase, CreationPhase.done, reason: c.state.message);
      final dir = '${root.path}/demo_app';
      expect(File('$dir/.brainiac/craft.json').existsSync(), isTrue);
      expect(const ProjectCraftLinkStore().read(dir).apps, ['photocraft']);
      expect(Directory('$dir/assets/photocraft').existsSync(), isFalse);
      expect(c.state.craftLinked, ['photocraft']);
      expect(c.state.craftLinkFailed, isFalse);
    });

    test(
      'a link that cannot be written is in the state, not only the log',
      () async {
        final c = controller();
        // A folder where the file should go: the rename onto it fails.
        final r = _recipe(files: const {'.brainiac/craft.json/x': ''});
        await c.start(withApps(r, ['photocraft']));
        expect(c.state.phase, CreationPhase.done, reason: c.state.message);
        expect(c.state.craftLinked, isEmpty);
        expect(c.state.craftLinkFailed, isTrue);
      },
    );

    test('no apps, no file', () async {
      final c = controller();
      await c.start(withApps(recipeById('other.blank')!, const []));
      expect(c.state.phase, CreationPhase.done, reason: c.state.message);
      expect(
        File('${root.path}/demo_app/.brainiac/craft.json').existsSync(),
        isFalse,
      );
    });

    test('ids that are not suite apps are dropped before writing, and '
        'doubles kept once', () async {
      final c = controller();
      await c.start(
        withApps(recipeById('other.blank')!, [
          'nope',
          'VectorCraft',
          'artcraft-launcher',
          'vectorcraft',
          'cadcraft',
        ]),
      );
      expect(c.state.phase, CreationPhase.done, reason: c.state.message);
      final file = File('${root.path}/demo_app/.brainiac/craft.json');
      expect(const ProjectCraftLinkStore().read(file.parent.parent.path).apps, [
        'vectorcraft',
        'cadcraft',
      ]);
      expect(file.readAsStringSync(), isNot(contains('nope')));
    });

    test('only unknown ids: no file', () async {
      final c = controller();
      await c.start(withApps(recipeById('other.blank')!, ['nope']));
      expect(c.state.phase, CreationPhase.done, reason: c.state.message);
      expect(
        File('${root.path}/demo_app/.brainiac/craft.json').existsSync(),
        isFalse,
      );
    });

    test('the link is in the first commit', () async {
      bool? gitSawCraft;
      final c = ProjectCreationController(
        probe: ToolchainProbe(env: {'PATH': '/usr/bin:/bin'}),
        runner: () => ScaffoldRunner(killGrace: const Duration(seconds: 1)),
        ports: PortAllocator(isFree: (p) async => true),
        usedPorts: () => {},
        shell: (cmd) async => _ok(),
        git: (args) async {
          if (args.contains('init')) {
            gitSawCraft = File('${args[1]}/.brainiac/craft.json').existsSync();
          }
          return _ok();
        },
        enqueue: (_, _, _) => 'task-1',
        refusal: (_) => null,
        now: () => DateTime(2026, 11, 7),
      );
      await c.start(withApps(recipeById('creative.brand')!, ['vectorcraft']));
      expect(c.state.phase, CreationPhase.done, reason: c.state.message);
      expect(gitSawCraft, isTrue);
    });

    test('a creative recipe gets a folder for each app chosen', () async {
      final c = controller();
      await c.start(withApps(recipeById('creative.custom')!, ['filmcraft']));
      expect(c.state.phase, CreationPhase.done, reason: c.state.message);
      final dir = '${root.path}/demo_app';
      expect(File('$dir/assets/filmcraft/.gitkeep').existsSync(), isTrue);
      expect(const ProjectCraftLinkStore().read(dir).apps, ['filmcraft']);
    });

    test('a failed creation links nothing', () async {
      final c = controller();
      final r = _recipe(
        steps: const [
          RecipeStep(['mkdir', '{dir}']),
          RecipeStep(['false'], cwd: StepCwd.dir),
        ],
      );
      await c.start(withApps(r, ['photocraft']));
      expect(Directory('${root.path}/demo_app').existsSync(), isTrue);
      expect(c.state.phase, CreationPhase.failed);
      expect(
        File('${root.path}/demo_app/.brainiac/craft.json').existsSync(),
        isFalse,
      );
    });
  });

  group('.brainiac/description.md', () {
    CreationRequest described(Recipe r, String description) => CreationRequest(
      recipe: r,
      name: 'Demo App',
      root: root.path,
      description: description,
    );

    test('the description becomes the assistant\'s own description file, '
        'the one every chat and agent run reads first', () async {
      final c = controller();
      await c.start(described(_recipe(), 'Gestionale per palestre'));
      expect(c.state.phase, CreationPhase.done, reason: c.state.message);
      final dir = '${root.path}/demo_app';
      expect(
        File('$dir/.brainiac/description.md').readAsStringSync(),
        'Gestionale per palestre',
      );
      // Read back the way the assistant does, no manifest fallback involved.
      final resolved = const ProjectDescriptionService().resolve(dir);
      expect(resolved.text, 'Gestionale per palestre');
      expect(resolved.fromManifest, isFalse);
      // The first commit is the whole project, description included.
      expect(gitSawDescription, isTrue);
    });

    test(
      'is written trimmed, and rules.md keeps the description too',
      () async {
        final c = controller();
        await c.start(described(_recipe(), '  Gestionale per palestre \n\n'));
        final dir = '${root.path}/demo_app';
        expect(
          File('$dir/.brainiac/description.md').readAsStringSync(),
          'Gestionale per palestre',
        );
        expect(
          File('$dir/.brainiac/rules.md').readAsStringSync(),
          contains('Gestionale per palestre'),
        );
      },
    );

    test('no description, no file: nothing to say is not written as an empty '
        'description', () async {
      for (final blank in ['', '   ', '\n \t']) {
        final c = controller();
        await c.start(described(_recipe(), blank));
        expect(c.state.phase, CreationPhase.done, reason: c.state.message);
        final dir = '${root.path}/demo_app';
        expect(
          File('$dir/.brainiac/description.md').existsSync(),
          isFalse,
          reason: 'description «${blank.replaceAll('\n', r'\n')}»',
        );
        // rules.md is still there: only the description file is skipped.
        expect(File('$dir/.brainiac/rules.md').existsSync(), isTrue);
        Directory(dir).deleteSync(recursive: true);
      }
    });

    test('a description longer than the assistant reads is cut to the same '
        'limit, so the panel opens it within its counter', () async {
      final c = controller();
      await c.start(
        described(_recipe(), 'x' * (ProjectDescriptionService.maxChars + 300)),
      );
      final dir = '${root.path}/demo_app';
      expect(
        File('$dir/.brainiac/description.md').readAsStringSync().length,
        ProjectDescriptionService.maxChars,
      );
      // The full text is not lost: rules.md carries it whole.
      expect(
        File('$dir/.brainiac/rules.md').readAsStringSync(),
        contains('x' * (ProjectDescriptionService.maxChars + 300)),
      );
    });

    test('a description that cannot be written is a line in the log, not a '
        'failed creation: the project exists', () async {
      final c = controller();
      // A directory where the file should go: the write cannot succeed.
      await c.start(
        described(
          _recipe(files: const {'.brainiac/description.md/keep': ''}),
          'Gestionale per palestre',
        ),
      );
      final s = c.state;
      expect(s.phase, CreationPhase.done, reason: s.message);
      expect(
        s.stages
            .firstWhere((x) => x.label.startsWith('Scrivo .brainiac'))
            .state,
        StageState.done,
      );
      expect(
        s.log.where((l) => l.contains('.brainiac/description.md')),
        hasLength(1),
      );
    });
  });

  test('rules.md is not written through a .brainiac that is a link into '
      'the token folder', () async {
    final previous = appHomeDir;
    final home = Directory('${root.path}/home')..createSync();
    appHomeDir = () => home.path;
    addTearDown(() => appHomeDir = previous);
    final tokens = Directory('${home.path}/.brainiac/gateway')
      ..createSync(recursive: true);
    final r = _recipe(
      steps: [
        const RecipeStep(['mkdir', '{dir}']),
        // A template that ships `.brainiac` as a link.
        RecipeStep([
          'sh',
          '-c',
          'ln -s "\$1" "\$0/.brainiac"',
          '{dir}',
          tokens.path,
        ]),
      ],
    );
    final c = controller();
    await c.start(request(r));
    // The recipe's own steps ran: the link is there, the creation went on.
    expect(
      FileSystemEntity.isLinkSync('${root.path}/demo_app/.brainiac'),
      isTrue,
      reason: c.state.message,
    );
    expect(tokens.listSync(), isEmpty);
    expect(File('${tokens.path}/rules.md').existsSync(), isFalse);
  });

  test('PostgreSQL: compose and .env written, .env ignored, «Avvia» starts '
      'the database first on a port of its own', () async {
    final c = controller(busy: {5101});
    final r = _recipe(needsPort: true, type: AppType.api);
    await c.start(
      CreationRequest(recipe: r, name: 'Note', root: root.path, postgres: true),
    );
    expect(c.state.phase, CreationPhase.done, reason: c.state.message);
    final dir = '${root.path}/note';
    final m = ProjectManifest.load(dir)!;
    // 5100 is another project's, 5101 busy: the app 5102, the db 5103.
    expect(m.port, 5102);
    expect(m.postgresPort, 5103);
    expect(m.run, runWithDatabase('serve --port 5102'));
    expect(File('$dir/compose.yaml').existsSync(), isTrue);
    expect(
      File('$dir/.env').readAsStringSync(),
      contains('@127.0.0.1:5103/app'),
    );
    expect(File('$dir/.gitignore').readAsLinesSync(), contains('.env'));
    expect(
      File('$dir/.brainiac/rules.md').readAsStringSync(),
      contains('DATABASE_URL'),
    );
  });

  test('PostgreSQL without Docker stops at the environment check', () async {
    final empty = Directory('${root.path}/empty_path')..createSync();
    final c = controller(path: empty.path);
    await c.start(
      CreationRequest(
        recipe: _recipe(needsPort: true, type: AppType.api),
        name: 'Note',
        root: root.path,
        postgres: true,
      ),
    );
    expect(c.state.phase, CreationPhase.failed);
    expect(c.state.message, contains('docker'));
    expect(Directory('${root.path}/note').existsSync(), isFalse);
  });

  test(
    'a recipe that is not a server ignores the PostgreSQL request',
    () async {
      final c = controller();
      await c.start(
        CreationRequest(
          recipe: _recipe(),
          name: 'Note',
          root: root.path,
          postgres: true,
        ),
      );
      expect(c.state.phase, CreationPhase.done);
      expect(File('${root.path}/note/compose.yaml').existsSync(), isFalse);
    },
  );

  test('a real creation with the user\'s files in it', () async {
    if (!Platform.isLinux) return;
    await checkNewProject(trash: false);
  });

  group('the material goes in inbox/', () {
    test(
      'two files with the same name both get in, the first untouched',
      () async {
        final a = File('${root.path}/a/foto.png')
          ..createSync(recursive: true)
          ..writeAsStringSync('a');
        final b = File('${root.path}/b/foto.png')
          ..createSync(recursive: true)
          ..writeAsStringSync('b');
        final project = Directory('${root.path}/p')..createSync();
        expect(await copyMaterials([a.path, b.path], project.path), isEmpty);
        expect(File('${project.path}/inbox/foto.png').readAsStringSync(), 'a');
        expect(
          File('${project.path}/inbox/foto (2).png').readAsStringSync(),
          'b',
        );
      },
    );

    test('a file that is gone is named, the others are copied', () async {
      final a = File('${root.path}/foto.png')..writeAsStringSync('a');
      final project = Directory('${root.path}/p')..createSync();
      expect(
        await copyMaterials(['${root.path}/sparito.mov', a.path], project.path),
        ['sparito.mov'],
      );
      expect(File('${project.path}/inbox/foto.png').existsSync(), isTrue);
    });

    test('never through an inbox that is a link', () async {
      final a = File('${root.path}/foto.png')..writeAsStringSync('a');
      final away = Directory('${root.path}/altrove')..createSync();
      final project = Directory('${root.path}/p')..createSync();
      Link('${project.path}/inbox').createSync(away.path);
      expect(await copyMaterials([a.path], project.path), ['foto.png']);
      expect(away.listSync(), isEmpty);
    });
  });

  test('a missing tool stops before anything is created', () async {
    final c = controller();
    await c.start(
      request(_recipe(requires: const [ToolReq('no-such-tool-xyz')])),
    );
    expect(c.state.phase, CreationPhase.failed);
    expect(c.state.stages.first.state, StageState.failed);
    expect(c.state.message, contains('no-such-tool-xyz'));
    expect(root.listSync(), isEmpty);
  });

  test(
    'every missing tool is named at once, with the ids to look up',
    () async {
      final c = controller(path: '/nonexistent-bin');
      await c.start(
        request(
          _recipe(
            requires: const [ToolReq('cmake'), ToolReq('uv'), ToolReq('ninja')],
          ),
        ),
      );
      expect(c.state.phase, CreationPhase.failed);
      expect(c.state.missingTools, ['cmake', 'uv', 'ninja']);
      expect(c.state.message, contains('Manca cmake.'));
      expect(c.state.message, contains('Manca uv.'));
      expect(c.state.message, contains('Manca ninja.'));
      expect(root.listSync(), isEmpty);
    },
  );

  test(
    'a tool that is only too old is not «missing»: apt would not fix it',
    () async {
      final dir = Directory.systemTemp.createTempSync('bin');
      addTearDown(() => dir.deleteSync(recursive: true));
      File(
        '${dir.path}/cargo',
      ).writeAsStringSync('#!/bin/sh\necho cargo 1.84.0\n');
      Process.runSync('chmod', ['+x', '${dir.path}/cargo']);
      final c = controller(path: dir.path);
      await c.start(
        request(_recipe(requires: const [ToolReq('cargo', min: '1.85')])),
      );
      expect(c.state.phase, CreationPhase.failed);
      expect(c.state.message, contains('troppo vecchio'));
      expect(c.state.missingTools, isEmpty);
    },
  );

  test('the state remembers what was asked, and a reset keeps it: a wizard '
      'reopened after a failure can offer the same plan again', () async {
    final c = controller();
    expect(c.state.request, isNull);

    final ok = request(_recipe());
    await c.start(ok);
    expect(c.state.phase, CreationPhase.done, reason: c.state.message);
    expect(c.state.request, same(ok));

    c.reset();
    expect(c.state.phase, CreationPhase.idle);
    expect(c.state.stages, isEmpty);
    expect(c.state.request, same(ok));
  });

  test(
    'a failed run keeps its request too, and the next run replaces it',
    () async {
      final c = controller(path: '/nonexistent-bin');
      final failing = request(
        _recipe(requires: const [ToolReq('cmake')]),
        features: ['Login'],
      );
      await c.start(failing);
      expect(c.state.phase, CreationPhase.failed);
      expect(c.state.request, same(failing));
      expect(c.state.request!.features, ['Login']);
      expect(c.request, same(failing));

      c.reset();
      expect(c.state.request, same(failing));

      final next = request(_recipe(requires: const [ToolReq('cmake')]));
      await c.start(next);
      expect(c.state.request, same(next));
    },
  );

  test('never overwrites an existing folder', () async {
    Directory('${root.path}/demo_app').createSync();
    final c = controller();
    await c.start(request(_recipe()));
    expect(c.state.phase, CreationPhase.failed);
    expect(c.state.stages[1].state, StageState.failed);
    expect(c.state.message, contains('non la sovrascrivo'));
  });

  test('a failing step marks that step and stops there', () async {
    final c = controller();
    await c.start(
      request(
        _recipe(
          steps: const [
            RecipeStep(['mkdir', '{dir}']),
            RecipeStep(['false'], cwd: StepCwd.dir),
          ],
        ),
      ),
    );
    final stages = c.state.stages;
    expect(c.state.phase, CreationPhase.failed);
    expect(stages[2].state, StageState.done);
    expect(stages[3].state, StageState.failed);
    expect(stages[4].state, StageState.pending);
    expect(c.state.message, contains('false'));
    expect(queued, isEmpty);
  });

  test('a red check is a warning, not a failure: the project exists and the '
      'tool output is kept', () async {
    verifyResult = _red('1 test failed');
    final c = controller();
    await c.start(request(_recipe()));
    expect(c.state.phase, CreationPhase.done);
    expect(c.state.verifyOk, isFalse);
    expect(c.state.message, contains('non passa'));
    expect(c.state.log, contains('1 test failed'));
    expect(queued, hasLength(1));
  });

  test('says when the queue refused the agent', () async {
    refusal = 'percorso protetto';
    final c = controller();
    await c.start(request(_recipe()));
    expect(c.state.phase, CreationPhase.done);
    expect(c.state.agentNote, 'Non partito: percorso protetto');
    expect(c.state.stages.last.state, StageState.failed);
  });

  test('a folder that is not what the recipe promised fails the «Tipo di '
      'progetto» stage, not «.brainiac», and names both kinds', () async {
    final c = controller();
    await c.start(
      request(
        _recipe(
          kind: ProjectKind.rust,
          files: const {'pubspec.yaml': 'name: x\nflutter:\n  uses: true\n'},
        ),
      ),
    );
    expect(c.state.phase, CreationPhase.failed);
    expect(
      c.state.message,
      'Mi aspettavo un progetto Rust, ho trovato Flutter',
    );
    final stages = {for (final s in c.state.stages) s.label: s.state};
    expect(stages['Tipo di progetto'], StageState.failed);
    expect(
      stages['Scrivo .brainiac (regole, manifest, piano, squadra)'],
      StageState.done,
    );
    // Nothing after the check ran.
    expect(stages['Git e primo commit'], StageState.pending);
    expect(stages['Verifico il progetto appena nato'], StageState.pending);
    expect(commands, isEmpty);
  });

  test('a folder with no toolchain marker is named «Generico»', () async {
    final c = controller();
    await c.start(request(_recipe(kind: ProjectKind.node)));
    expect(c.state.phase, CreationPhase.failed);
    expect(
      c.state.message,
      'Mi aspettavo un progetto Node, ho trovato Generico',
    );
  });

  test('the kind check is its own stage between .brainiac and git', () async {
    final c = controller();
    await c.start(request(_recipe()));
    final labels = [for (final s in c.state.stages) s.label];
    final i = labels.indexOf('Tipo di progetto');
    expect(i, greaterThan(0));
    expect(labels[i - 1], startsWith('Scrivo .brainiac'));
    expect(labels[i + 1], 'Git e primo commit');
    expect(c.state.stages[i].state, StageState.done);
  });

  test('startedAt is the clock at start and survives the whole creation and '
      'a reset', () async {
    final c = controller();
    expect(c.state.startedAt, isNull);
    await c.start(request(_recipe()));
    expect(c.state.phase, CreationPhase.done);
    expect(c.state.startedAt, DateTime(2026, 10, 9, 12));
    c.reset();
    expect(c.state.startedAt, isNull);
  });

  test('cancel stops the running step', () async {
    final c = controller();
    final run = c.start(
      request(
        _recipe(
          steps: const [
            RecipeStep(['sleep', '30'], cwd: StepCwd.dir),
          ],
        ),
      ),
    );
    while (c.state.stages.length < 3 ||
        c.state.stages[2].state != StageState.running) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    c.cancel();
    await run.timeout(const Duration(seconds: 10));
    expect(c.state.phase, CreationPhase.cancelled);
    expect(c.state.stages[2].state, StageState.failed);
  });

  group('PortAllocator', () {
    test('skips reserved, used and busy ports', () async {
      final a = PortAllocator(
        isFree: (p) async => p != 5101,
        from: 5099,
        to: 5110,
      );
      expect(await a.pick(used: {5099, 5100}), 5102);
    });

    test('never hands out a reserved port', () async {
      const a = PortAllocator(from: 8080, to: 8081);
      expect(await a.pick(), isNull);
    });

    test('null when the range is exhausted', () async {
      final a = PortAllocator(isFree: (_) async => false, from: 5100, to: 5102);
      expect(await a.pick(), isNull);
    });
  });

  test('stepLabel names what each generator does', () {
    expect(
      stepLabel(['npm', 'create', 'vite@9.2.1', 'x']),
      'Genero con create-vite',
    );
    expect(stepLabel(['npm', 'install']), 'Installo le dipendenze');
    expect(
      stepLabel(['uv', 'add', '--dev', 'pytest']),
      'Installo gli strumenti di sviluppo',
    );
    expect(stepLabel(['uv', 'init', '.']), 'Preparo il progetto Python');
    expect(stepLabel(['cargo', 'fetch']), 'Scarico le dipendenze');
    expect(stepLabel(['make', 'all', 'x']), 'Eseguo make all');
  });

  test('the project keeps the name as it was written', () async {
    final r = _recipe();
    final c = controller();
    await c.start(
      CreationRequest(recipe: r, name: 'Caffè del mattino', root: root.path),
    );
    final path = c.state.projectPath!;
    expect(path, endsWith('caffe_del_mattino'));
    expect(ProjectManifest.load(path)!.title, 'Caffè del mattino');
  });

  group('the first commit, without a name in git', () {
    late List<List<String>> calls;

    ProjectCreationController withGit(
      ProcessRunResult onCommit, {
      required bool named,
    }) {
      calls = [];
      return ProjectCreationController(
        probe: ToolchainProbe(env: {'PATH': '/usr/bin:/bin'}),
        shell: (_) async => _ok(),
        git: (args) async {
          calls.add(args);
          if (args.contains('var')) {
            return named ? _ok() : const ProcessRunResult.failed('chi sei?');
          }
          final signed = args.contains('user.name=BrainiacPlus');
          return args.contains('commit') && !signed ? onCommit : _ok();
        },
      );
    }

    CreationRequest ask() =>
        CreationRequest(recipe: _recipe(), name: 'Demo', root: root.path);

    test('is signed by the app, whatever language git speaks', () async {
      final c = withGit(
        const ProcessRunResult.failed('*** Per favore dimmi chi sei.'),
        named: false,
      );
      await c.start(ask());
      final commits = calls.where((a) => a.contains('commit')).toList();
      expect(commits, hasLength(2));
      expect(
        commits.last,
        containsAllInOrder([
          '-c',
          'user.name=BrainiacPlus',
          '-c',
          'user.email=brainiacplus@local',
          'commit',
        ]),
      );
      expect(c.state.log.where((l) => l.startsWith('git:')), isEmpty);
    });

    test('any other refusal is told, not worked around', () async {
      final c = withGit(
        const ProcessRunResult.failed('disk full'),
        named: true,
      );
      await c.start(ask());
      expect(calls.where((a) => a.contains('commit')), hasLength(1));
      expect(c.state.log, contains('git: disk full'));
    });
  });

  test('a second creation does not count from the first one', () async {
    final c = controller();
    await c.start(
      request(
        _recipe(
          steps: const [
            RecipeStep(['mkdir', '{dir}']),
          ],
        ),
      ),
    );
    clock = clock.add(const Duration(minutes: 5));
    await c.start(
      CreationRequest(recipe: _recipe(), name: 'Altra', root: root.path),
    );
    expect(c.state.phase, CreationPhase.done, reason: c.state.message);
    expect(
      c.state.stages.map((s) => s.took).nonNulls,
      everyElement(Duration.zero),
    );
  });
}
