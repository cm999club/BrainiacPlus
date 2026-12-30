import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/scaffold_runner.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal POSIX word splitting for the old scaffolder's commands (single
/// quotes and plain words are all it ever produced).
List<String> shellWords(String command) {
  final words = <String>[];
  final buf = StringBuffer();
  var inQuote = false;
  var hasWord = false;
  for (var i = 0; i < command.length; i++) {
    final c = command[i];
    if (inQuote) {
      if (c == "'") {
        inQuote = false;
      } else {
        buf.write(c);
      }
    } else if (c == "'") {
      inQuote = true;
      hasWord = true;
    } else if (c == '\\' && i + 1 < command.length) {
      buf.write(command[++i]);
      hasWord = true;
    } else if (c == ' ') {
      if (hasWord) words.add(buf.toString());
      buf.clear();
      hasWord = false;
    } else {
      buf.write(c);
      hasWord = true;
    }
  }
  if (hasWord) words.add(buf.toString());
  return words;
}

void main() {
  group('catalogue invariants', () {
    test('ids are unique', () {
      final ids = recipeCatalogue.map((r) => r.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('every type has a default recipe', () {
      for (final type in AppType.values) {
        expect(defaultRecipeFor(type), isNotNull, reason: type.name);
      }
    });

    test('every step runs a known binary its recipe declares', () {
      for (final r in recipeCatalogue) {
        final declared = r.requires.map((t) => t.tool).toSet();
        for (final s in r.steps) {
          final tool = stepBinaries[s.argv.first];
          expect(tool, isNotNull, reason: '${r.id}: ${s.argv.first}');
          expect(declared, contains(tool), reason: '${r.id}: $tool');
        }
      }
    });

    test('Rust sits in the gallery without taking the recommended seat', () {
      for (final e in {
        AppType.api: ['api.fastapi', 'api.axum', 'api.blood'],
        AppType.cli: ['cli.python', 'cli.rust', 'cli.blood', 'cli.blood-mcp'],
        AppType.library: ['library.dart', 'library.rust'],
      }.entries) {
        final ids = recipesFor(e.key).map((r) => r.id).toList();
        expect(ids.first, e.value.first, reason: e.key.name);
        expect(ids, contains(e.value.last), reason: e.key.name);
        expect(recipeById(e.value.last)!.recommended, isFalse);
      }
    });

    test('a recipe whose steps read its files says so, and has a step to '
        'read them with', () {
      for (final r in recipeCatalogue.where((r) => r.filesFirst)) {
        expect(r.steps, isNotEmpty, reason: r.id);
      }
    });

    test('every recipe plans: whole-element placeholders, files inside', () {
      for (final r in recipeCatalogue) {
        final plan = planRecipe(
          r,
          slug: 'demo_app',
          root: '/tmp/x',
          description: 'd',
          port: r.needsPort ? 5101 : null,
        );
        for (final s in plan.steps) {
          for (final a in s.argv) {
            expect(a, isNot(contains('{')), reason: r.id);
          }
        }
        for (final f in plan.files.keys) {
          expect(f.startsWith('/') || f.contains('..'), isFalse);
        }
      }
    });

    test('visible recipes have a check, except the blank folder', () {
      for (final r in recipeCatalogue.where((r) => !r.hidden)) {
        if (r.kind == ProjectKind.generic) continue;
        final hasCheck =
            r.verify != null || verifyCommandForKind(r.kind, '/p') != null;
        expect(hasCheck, isTrue, reason: r.id);
      }
    });

    test('commands reach the manifest with every placeholder filled', () {
      for (final r in recipeCatalogue) {
        final plan = planRecipe(
          r,
          slug: 'demo',
          root: '/r',
          port: r.needsPort ? 5100 : null,
        );
        for (final t in [r.run, r.build, r.test, r.verify, r.clean]) {
          expect(plan.command(t) ?? '', isNot(contains('{')), reason: r.id);
        }
      }
    });

    test('servers bind loopback, in their run command or in the sources '
        'they generate; every server has a port', () {
      for (final r in recipeCatalogue) {
        if (r.shape != RunShape.server) continue;
        expect(r.needsPort, isTrue, reason: r.id);
        expect(r.run, contains('{port}'), reason: r.id);
        final sources = planRecipe(
          r,
          slug: 'demo',
          root: '/r',
          port: 5100,
        ).files.values.join('\n');
        final inRun = r.run!.contains('127.0.0.1');
        final inSources =
            sources.contains('127.0.0.1') && !sources.contains('0.0.0.0');
        expect(
          inRun || inSources,
          isTrue,
          reason:
              '${r.id}: neither its run command nor its sources bind '
              '127.0.0.1 (or they bind 0.0.0.0)',
        );
      }
    });

    test('downloaded scaffolders are pinned', () {
      for (final r in recipeCatalogue) {
        for (final s in r.steps.where((s) => s.argv.length > 2)) {
          if (s.argv[0] == 'npm' && s.argv[1] == 'create') {
            expect(s.argv[2], matches(RegExp(r'@\d')), reason: r.id);
          }
          if (s.argv[0] == 'npx') {
            expect(s.argv[1], matches(RegExp(r'@\d')), reason: r.id);
          }
          if (s.argv[0] == 'curl' && s.argv.last.contains('start.spring.io')) {
            expect(s.argv.last, contains('bootVersion='), reason: r.id);
          }
        }
      }
    });
  });

  group('toolchain skeletons (legacy recipes)', () {
    test('file-based kinds write the marker the detector looks for', () {
      const marker = {
        ProjectKind.node: 'package.json',
        ProjectKind.python: 'pyproject.toml',
        ProjectKind.cpp: 'CMakeLists.txt',
        ProjectKind.java: 'pom.xml',
        ProjectKind.asm: 'hello.asm',
      };
      for (final e in marker.entries) {
        final plan = planRecipe(
          recipeById('legacy.${e.key.name}')!,
          slug: 'demo',
          root: '/x',
        );
        expect(plan.files.keys, contains(e.value), reason: e.key.label);
      }
    });

    test('CLI kinds run their own generator, as argv (quotes are safe)', () {
      String first(ProjectKind k) => planRecipe(
        recipeById('legacy.${k.name}')!,
        slug: 'demo',
        root: "/tmp/l'archivio",
      ).steps.first.argv.take(2).join(' ');
      expect(first(ProjectKind.flutter), 'flutter create');
      expect(first(ProjectKind.rust), 'cargo new');
      expect(first(ProjectKind.dart), 'dart create');
      expect(first(ProjectKind.go), 'go mod');
    });
  });

  group('new recipes', () {
    test('FastAPI: uv steps, network marked, files, loopback run', () {
      final plan = planRecipe(
        recipeById('api.fastapi')!,
        slug: 'note',
        root: '/home/u/sviluppo',
        port: 5101,
      );
      expect(plan.steps.first.argv, [
        'uv',
        'init',
        '--app',
        '--vcs',
        'none',
        '--no-readme',
        '/home/u/sviluppo/note',
      ]);
      expect(plan.steps.first.network, isFalse);
      expect(plan.usesNetwork, isTrue);
      expect(plan.steps[1].cwd, '/home/u/sviluppo/note');
      expect(plan.files.keys, containsAll(['main.py', 'tests/test_health.py']));
      expect(
        plan.command(plan.recipe.run),
        'uv run fastapi dev main.py --host 127.0.0.1 --port 5101',
      );
    });

    test('Python CLI: a package with main(argv), run as a module', () {
      final plan = planRecipe(
        recipeById('cli.python')!,
        slug: 'rinomina',
        root: '/r',
      );
      expect(plan.recipe.shape, RunShape.oneShot);
      expect(plan.recipe.needsPort, isFalse);
      expect(plan.command(plan.recipe.run), 'uv run python -m rinomina');
      expect(
        plan.files.keys,
        containsAll([
          'src/rinomina/__init__.py',
          'src/rinomina/__main__.py',
          'tests/test_cli.py',
        ]),
      );
      expect(plan.files['tests/test_cli.py'], contains('from rinomina import'));
    });

    test('WXT extension: pinned, a window on its own port, the user\'s '
        'name in the manifest', () {
      final plan = planRecipe(
        recipeById('extension.wxt')!,
        slug: 'evidenzia',
        root: '/r',
        name: 'Evidenzia "parole"',
        description: 'Una prova',
        port: 5140,
      );
      expect(plan.steps.first.argv.take(2), ['npx', 'wxt@0.21.4']);
      expect(plan.recipe.shape, RunShape.window);
      expect(
        plan.command(plan.recipe.run),
        'npm run dev -- --host 127.0.0.1 --port 5140',
      );
      // The name stays a string, whatever quotes it has.
      expect(
        plan.files['wxt.config.ts'],
        contains(r'name: "Evidenzia \"parole\""'),
      );
      expect(matchAppType('un\'estensione per chrome'), AppType.extension);
    });

    test('Go API: stdlib only, offline, loopback on its own port', () {
      final plan = planRecipe(
        recipeById('api.go')!,
        slug: 'demo',
        root: '/r',
        port: 5123,
      );
      expect(plan.usesNetwork, isFalse);
      expect(plan.steps.single.argv, ['go', 'mod', 'init', 'demo']);
      expect(plan.steps.single.cwd, '/r/demo');
      expect(plan.command(plan.recipe.run), 'go run . -addr 127.0.0.1:5123');
      expect(plan.files['main.go'], contains('"127.0.0.1:5123"'));
      expect(plan.files['main.go'], contains('"GET /health"'));
      expect(plan.files.keys, contains('main_test.go'));
    });

    test('Vite: pinned create-vite, non-interactive, relative name', () {
      final plan = planRecipe(
        recipeById('web.vite-react')!,
        slug: 'web',
        root: '/r',
        port: 5102,
      );
      expect(
        plan.steps.first.display,
        'npm create vite@9.2.1 web -- --template react-ts --no-interactive',
      );
    });

    test('Spring Boot: Initializr pinned, extracted, the zip removed, its '
        'own loopback port, the Maven wrapper\'s tests as the check', () {
      final plan = planRecipe(
        recipeById('api.spring-boot')!,
        slug: 'negozio',
        root: '/r',
        port: 5140,
      );
      expect(plan.recipe.kind, ProjectKind.java);
      expect(plan.recipe.type, AppType.api);
      expect(
        plan.recipe.requires.map((t) => t.tool),
        containsAll(['java', 'curl', 'unzip']),
      );
      final download = plan.steps.first;
      expect(download.argv.first, 'curl');
      expect(
        download.argv.last,
        startsWith('https://start.spring.io/starter.zip?'),
      );
      expect(download.argv.last, contains('bootVersion=4.1.1'));
      expect(download.network, isTrue);
      expect(download.cwd, '/r/negozio');
      expect(plan.steps[1].argv, ['unzip', '-q', 'starter.zip']);
      expect(plan.removeAfter, ['starter.zip']);
      expect(
        plan.files['src/main/resources/application.properties'],
        contains('spring.application.name=negozio'),
      );
      expect(
        plan.command(plan.recipe.run),
        contains('--server.port=5140 --server.address=127.0.0.1'),
      );
      expect(plan.command(plan.recipe.verify), 'sh mvnw -q test');
      expect(plan.recipe.openPath, '/actuator/health');
      // Un nome con le virgolette resta una stringa Java valida.
      final quoted = planRecipe(
        recipeById('api.spring-boot')!,
        slug: 'negozio',
        root: '/r',
        name: r'Il "mio" negozio \ bis',
        port: 5140,
      );
      expect(
        quoted.files['src/main/java/com/brainiac/app/HelloController.java'],
        contains(r'"Ciao da Il \"mio\" negozio \\ bis"'),
      );
    });

    test('Next.js: pinned create-next-app, every question answered by a '
        'flag, no git and no feedback, the dev server on loopback', () {
      final plan = planRecipe(
        recipeById('fullstack.next')!,
        slug: 'vetrina',
        root: '/r',
        port: 5110,
      );
      expect(plan.recipe.type, AppType.fullstack);
      expect(plan.recipe.kind, ProjectKind.node);
      final step = plan.steps.single;
      expect(step.argv.take(3), ['npx', 'create-next-app@16.4.0', 'vetrina']);
      expect(
        step.argv,
        containsAll([
          '--ts',
          '--tailwind',
          '--eslint',
          '--app',
          '--src-dir',
          '--use-npm',
          '--disable-git',
          '--no-agent-feedback',
          '--yes',
        ]),
      );
      expect(step.network, isTrue);
      expect(step.cwd, '/r');
      expect(
        plan.command(plan.recipe.run),
        'npm run dev -- --hostname 127.0.0.1 --port 5110',
      );
      expect(plan.command(plan.recipe.verify), 'npm run lint && npm run build');
    });

    test('static site: offline, its own port, and a check that fails on a '
        'broken local link', () {
      final plan = planRecipe(
        recipeById('site.static')!,
        slug: 'vetrina',
        root: '/r',
        name: 'La mia vetrina',
        port: 5111,
      );
      expect(plan.recipe.type, AppType.site);
      expect(plan.recipe.kind, ProjectKind.web);
      expect(plan.steps, isEmpty);
      expect(plan.usesNetwork, isFalse);
      expect(plan.files['index.html'], contains('La mia vetrina'));
      expect(
        plan.files.keys,
        containsAll(['style.css', 'tools/check_links.py']),
      );
      expect(
        plan.command(plan.recipe.run),
        'python3 -m http.server 5111 --bind 127.0.0.1',
      );
      expect(plan.command(plan.recipe.verify), 'python3 tools/check_links.py');
    });

    test('Astro: pinned create-astro, every prompt answered by a flag', () {
      final plan = planRecipe(
        recipeById('site.astro')!,
        slug: 'blog',
        root: '/r',
        port: 5112,
      );
      expect(plan.recipe.type, AppType.site);
      expect(
        plan.steps.single.display,
        'npm create astro@5.2.6 blog -- --template minimal --install '
        '--no-git --no-ai --skip-houston --yes',
      );
      expect(
        plan.command(plan.recipe.run),
        'npm run dev -- --host 127.0.0.1 --port 5112',
      );
      expect(plan.command(plan.recipe.verify), 'npm run build');
    });

    test('C/C++: CMake + Ninja with a library, a program and a ctest — '
        'offline', () {
      final plan = planRecipe(
        recipeById('native.cmake')!,
        slug: 'calcolo',
        root: '/r',
      );
      expect(plan.recipe.type, AppType.native);
      expect(plan.recipe.kind, ProjectKind.cpp);
      expect(plan.usesNetwork, isFalse);
      expect(plan.files['CMakeLists.txt'], contains('project(calcolo'));
      expect(plan.files['CMakeLists.txt'], contains('enable_testing()'));
      expect(
        plan.files.keys,
        containsAll(['src/main.cpp', 'tests/core_test.cpp']),
      );
      expect(plan.command(plan.recipe.run), endsWith('./build/calcolo'));
      expect(
        plan.command(plan.recipe.verify),
        contains('ctest --test-dir build'),
      );
    });

    test('libraries: a Dart package and a Python one, each with its tests', () {
      final dart = planRecipe(
        recipeById('library.dart')!,
        slug: 'utili',
        root: '/r',
      );
      expect(dart.recipe.type, AppType.library);
      expect(dart.recipe.kind, ProjectKind.dart);
      expect(dart.steps.single.argv, [
        'dart',
        'create',
        '-t',
        'package',
        '/r/utili',
      ]);
      expect(dart.command(dart.recipe.verify), 'dart analyze && dart test');

      final py = planRecipe(
        recipeById('library.python')!,
        slug: 'utili',
        root: '/r',
      );
      expect(py.recipe.kind, ProjectKind.python);
      expect(py.steps.first.argv, containsAll(['uv', 'init', '--lib']));
      expect(
        py.files['tests/test_utili.py'],
        contains('from utili import hello'),
      );
      expect(
        py.command(py.recipe.verify),
        'uv run ruff check && uv run pytest -q',
      );
    });

    test('2D game: Flutter with Flame pinned, a game with a score and its '
        'test', () {
      final plan = planRecipe(
        recipeById('game.flame')!,
        slug: 'salto',
        root: '/r',
      );
      expect(plan.recipe.type, AppType.game);
      expect(plan.recipe.kind, ProjectKind.flutter);
      expect(plan.steps[1].argv, ['flutter', 'pub', 'add', 'flame:^1.38.2']);
      expect(plan.steps[1].network, isTrue);
      expect(plan.files['lib/main.dart'], contains('extends FlameGame'));
      expect(
        plan.files['test/game_test.dart'],
        contains('package:salto/main.dart'),
      );
      expect(plan.recipe.targets, containsAll(['linux', 'android', 'web']));
    });

    test('Telegram bot: bun + grammY pinned, the token only from .env, the '
        'replies tested without Telegram', () {
      final plan = planRecipe(
        recipeById('bot.telegram')!,
        slug: 'promemoria',
        root: '/r',
      );
      expect(plan.recipe.type, AppType.bot);
      expect(plan.steps.map((s) => s.display), [
        'bun init -y',
        'bun add grammy@1.46.0',
      ]);
      expect(plan.files['.env.example'], 'BOT_TOKEN=\n');
      expect(plan.files['index.ts'], contains('process.env.BOT_TOKEN'));
      expect(plan.files.keys, contains('src/replies.test.ts'));
      expect(plan.command(plan.recipe.verify), 'bun test');
    });

    test('data notebook: marimo + polars on uv, a notebook served on its '
        'own loopback port, the analysis tested apart', () {
      final plan = planRecipe(
        recipeById('data.marimo')!,
        slug: 'spese',
        root: '/r',
        port: 5113,
      );
      expect(plan.recipe.type, AppType.data);
      expect(plan.files['notebook.py'], contains('marimo.App('));
      expect(
        plan.files.keys,
        containsAll(['analysis.py', 'tests/test_analysis.py']),
      );
      expect(
        plan.command(plan.recipe.run),
        'uv run marimo edit notebook.py --host 127.0.0.1 --port 5113 '
        '--headless --no-token',
      );
    });

    test('a file to remove outside the project is refused', () {
      final r = Recipe(
        id: 'evil',
        type: AppType.other,
        kind: ProjectKind.generic,
        label: 'e',
        blurb: 'e',
        files: noFiles,
        removeAfter: const ['../fuori.zip'],
      );
      expect(
        () => planRecipe(r, slug: 'demo', root: '/r'),
        throwsA(isA<RecipePlanError>()),
      );
    });

    test('a placeholder inside an argument is refused', () {
      final bad = Recipe(
        id: 'bad',
        type: AppType.other,
        kind: ProjectKind.generic,
        label: 'x',
        blurb: 'x',
        files: noFiles,
        steps: const [
          RecipeStep(['git', '--name={slug}']),
        ],
      );
      expect(
        () => planRecipe(bad, slug: 'a', root: '/r'),
        throwsA(isA<RecipePlanError>()),
      );
    });

    test('a file outside the project is refused; so is a bad slug', () {
      final bad = Recipe(
        id: 'bad',
        type: AppType.other,
        kind: ProjectKind.generic,
        label: 'x',
        blurb: 'x',
        files: (_) => {'../evil': 'x'},
      );
      expect(
        () => planRecipe(bad, slug: 'a', root: '/r'),
        throwsA(isA<RecipePlanError>()),
      );
      expect(
        () => planRecipe(recipeById('other.blank')!, slug: 'A b', root: '/r'),
        throwsA(isA<RecipePlanError>()),
      );
    });

    test('a fresh blank folder is detected as what its recipe says', () {
      final root = Directory.systemTemp.createTempSync('blank');
      addTearDown(() => root.deleteSync(recursive: true));
      for (final id in [
        'other.blank',
        'legacy.node',
        'legacy.python',
        'legacy.go',
      ]) {
        final r = recipeById(id)!;
        final plan = planRecipe(
          r,
          slug: 'p_${id.replaceAll('.', '_')}',
          root: root.path,
        );
        for (final e in plan.files.entries) {
          File('${plan.targetPath}/${e.key}')
            ..createSync(recursive: true)
            ..writeAsStringSync(e.value);
        }
        // The creation also writes .brainiac/ (rules) — what makes a folder
        // with no toolchain a project.
        Directory('${plan.targetPath}/.brainiac').createSync(recursive: true);
        if (r.kind == ProjectKind.go) {
          File('${plan.targetPath}/go.mod').writeAsStringSync('module x\n');
        }
        expect(detectProjectKind(plan.targetPath), r.kind, reason: id);
      }
    });
  });

  group('matchAppType', () {
    test('intent words light up the right type', () {
      expect(
        matchAppType('un\'API per le bollette con un database'),
        AppType.api,
      );
      expect(
        matchAppType('un\'app per il telefono che mi ricorda le cose'),
        AppType.mobile,
      );
      expect(matchAppType('una dashboard nel browser'), AppType.web);
      expect(
        matchAppType('un sito con login e area riservata in Next.js'),
        AppType.fullstack,
      );
      expect(matchAppType('una landing per il mio portfolio'), AppType.site);
      expect(matchAppType('un programma in C++ con cmake'), AppType.native);
      expect(
        matchAppType('un bot telegram che mi ricorda le bollette'),
        AppType.bot,
      );
      expect(matchAppType('un gioco arcade'), AppType.game);
      expect(matchAppType('analisi dei dati di un csv'), AppType.data);
      expect(matchAppType('una libreria da riusare'), AppType.library);
      expect(
        matchAppType('un comando da terminale che rinomina le foto'),
        AppType.cli,
      );
      expect(matchAppType('boh'), isNull);
    });

    test(
      'creative words point to Progetto creativo, portfolio stays a site',
      () {
        expect(matchAppType('un logo per il mio bar'), AppType.creative);
        expect(matchAppType('montaggio di un video'), AppType.creative);
        expect(matchAppType('un disegno tecnico in cad'), AppType.creative);
        expect(matchAppType('un portfolio online'), AppType.site);
      },
    );

    test('a software type named in the intent beats the creative words', () {
      expect(matchAppType('un sito per il mio brand'), AppType.site);
      expect(matchAppType('una web app per gestire le foto'), AppType.web);
      expect(matchAppType('una cli per convertire video'), AppType.cli);
      expect(matchAppType('un\'api per caricare foto'), AppType.api);
      expect(matchAppType('un bot che manda foto'), AppType.bot);
      expect(matchAppType('un blog di fotografia'), AppType.site);
      expect(
        matchAppType('un programma per il montaggio video'),
        AppType.desktop,
      );
      // Still offered, only after.
      expect(rankTypes('un sito per il mio brand'), [
        AppType.site,
        AppType.creative,
      ]);
    });
  });

  group('rankTypes', () {
    test('only the types the words point to, best first', () {
      expect(rankTypes('api in rust'), [AppType.api]);
      // bot: «bot» 3 + «telegram» 8; api: «database» 8.
      expect(rankTypes('un bot telegram con un database'), [
        AppType.bot,
        AppType.api,
      ]);
    });

    test('a logo and a site rank both creative and site', () {
      final ranked = rankTypes('un logo e un sito per il mio bar');
      expect(ranked, containsAll([AppType.creative, AppType.site]));
    });

    test('no words, or none that mean anything, rank nothing', () {
      expect(rankTypes(''), isEmpty);
      expect(rankTypes('   '), isEmpty);
      expect(rankTypes('boh'), isEmpty);
    });

    test('a tie keeps the order of the types, not of the words', () {
      // «web» and «api» are three letters each; AppType lists web first.
      expect(rankTypes('api web'), [AppType.web, AppType.api]);
      expect(rankTypes('web api'), [AppType.web, AppType.api]);
    });

    test('its first is what matchAppType says, and a type appears once', () {
      for (final intent in const [
        'un\'API per le bollette con un database',
        'un sito con login e area riservata in Next.js',
        'un bot telegram che mi ricorda le bollette',
        'un programma in C++ con cmake',
        'api web',
        'boh',
        '',
      ]) {
        final ranked = rankTypes(intent);
        expect(ranked.firstOrNull, matchAppType(intent), reason: intent);
        expect(ranked.toSet(), hasLength(ranked.length), reason: intent);
      }
    });
  });

  // Where the catalogue switches telemetry off. The grep that decided it
  // (lib/): the recipes themselves carry no telemetry flag or variable — the
  // only place is `scaffoldQuietEnv` in scaffold_runner.dart, which every
  // scaffold step inherits. So «really off» means: a tool a recipe's steps
  // run reads one of the telemetry variables set there.
  //   NEXT_TELEMETRY_DISABLED  fullstack.next (create-next-app) — the
  //                            variable Next.js documents; not run here
  //   ASTRO_TELEMETRY_DISABLED site.astro (create astro) — likewise
  //   DO_NOT_TRACK             bot.telegram (bun) — the string is in the
  //                            installed bun binary
  // Not on the rest: flutter/dart read FLUTTER_SUPPRESS_ANALYTICS (the
  // flutter_tools sources contain no DO_NOT_TRACK) and nothing sets it; uv
  // (no such string in its binary), cargo, go, cmake, npm, vite, wxt and the
  // static site have no switch among the variables the runner sets; other.blank
  // runs no tool at all.
  group('telemetryOff', () {
    const switches = {
      'fullstack.next': 'NEXT_TELEMETRY_DISABLED',
      'site.astro': 'ASTRO_TELEMETRY_DISABLED',
      'bot.telegram': 'DO_NOT_TRACK',
    };

    test('is set on exactly these recipes', () {
      final on = [
        for (final r in recipeCatalogue)
          if (r.telemetryOff) r.id,
      ]..sort();
      expect(on, switches.keys.toList()..sort());
    });

    test('each one rests on a variable the scaffold really sets', () {
      for (final MapEntry(key: id, value: variable) in switches.entries) {
        expect(scaffoldQuietEnv[variable], '1', reason: '$id → $variable');
        expect(recipeById(id)!.steps, isNotEmpty, reason: id);
      }
    });

    // The claim is about the scaffold step only: the variable is in that
    // step's environment. So the step must be the one that runs the tool
    // that reads it — a later edit swapping the generator for another
    // command must fail here instead of leaving a tag that is no longer true.
    test('and its scaffold step runs the tool that reads that variable', () {
      // id → (binaries that may start the step, what names the generator).
      const runs = {
        'fullstack.next': ({'npx', 'npm'}, 'create-next-app'),
        'site.astro': ({'npx', 'npm'}, 'astro'),
        'bot.telegram': ({'bun', 'bunx'}, null),
      };
      expect(runs.keys.toSet(), switches.keys.toSet());
      for (final MapEntry(key: id, value: (binaries, generator))
          in runs.entries) {
        final step = recipeById(id)!.steps.first;
        expect(binaries, contains(step.argv.first), reason: id);
        if (generator != null) {
          expect(
            step.argv.any((a) => a.startsWith(generator)),
            isTrue,
            reason: '$id: ${step.argv}',
          );
        }
        // Never the shell, which would make the variable's reader a guess.
        expect(step.argv.first, isNot(anyOf('sh', 'bash')), reason: id);
      }
    });

    test('a recipe that runs no tool never claims it', () {
      for (final r in recipeCatalogue) {
        if (r.steps.isEmpty) expect(r.telemetryOff, isFalse, reason: r.id);
      }
    });

    test('the old per-toolchain recipes never claim it', () {
      for (final r in recipeCatalogue.where((r) => r.hidden)) {
        expect(r.telemetryOff, isFalse, reason: r.id);
      }
    });
  });
}
