import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/services/project_runner.dart';
import 'package:brainiac_plus/features/terminal/services/command_guard.dart';
import 'package:flutter_test/flutter_test.dart';

/// The check every Rust project is held to (recipes and detected stacks).
const expectedVerify =
    'cargo fmt --check && cargo clippy --all-targets --quiet -- -D warnings '
    '&& cargo test --quiet';

const rustIds = ['api.axum', 'cli.rust', 'library.rust'];

/// The cargo each recipe asks for: the crates of the API and the CLI need
/// Rust 1.85 (hyper-util, clap, edition 2024); the library has none.
const minCargo = {
  'api.axum': '1.85',
  'cli.rust': '1.85',
  'library.rust': '1.80',
};

RecipePlan planOf(String id, {String slug = 'notes', int? port}) {
  final recipe = recipeById(id)!;
  return planRecipe(
    recipe,
    slug: slug,
    root: '/r',
    port: recipe.needsPort ? (port ?? 5123) : null,
  );
}

void main() {
  group('every Rust recipe', () {
    for (final id in rustIds) {
      group(id, () {
        final recipe = recipeById(id);

        test('is in the gallery, on cargo, with the Rust check', () {
          expect(recipe, isNotNull);
          expect(recipe!.kind, ProjectKind.rust);
          expect(recipe.hidden, isFalse);
          expect(recipe.requires.length, 1);
          expect(recipe.requires.single.tool, 'cargo');
          expect(recipe.requires.single.min, minCargo[id]);
          expect(recipe.verify, expectedVerify);
          expect(recipe.verify, rustVerify);
          expect(recipe.test, isNotNull);
          expect(recipe.agentNotes, isNotEmpty);
          expect(recipe.suggestions.length, greaterThanOrEqualTo(2));
          expect(recipe.suggestions.every((s) => s.trim().isNotEmpty), isTrue);
        });

        test('only runs binaries the recipe declares, and the network ones '
            'say so', () {
          final plan = planOf(id);
          for (final s in plan.steps) {
            expect(stepBinaries[s.argv.first], 'cargo', reason: s.display);
          }
          for (final s in plan.steps.where((s) => s.argv[1] == 'fetch')) {
            expect(s.network, isTrue);
            expect(s.cwd, '/r/notes');
          }
        });

        test('writes a .gitignore that keeps target/ out of the first '
            'commit', () {
          expect(planOf(id).files['.gitignore'], contains('/target'));
        });

        test('plans with a slug cargo would refuse as a package name', () {
          final plan = planOf(id, slug: 'test');
          expect(plan.targetPath, '/r/test');
          expect(plan.files['Cargo.toml'], contains('name = "app_test"'));
        });
      });
    }
  });

  group('rustCrateName', () {
    test('keeps a slug cargo accepts', () {
      expect(rustCrateName('notes'), 'notes');
      expect(rustCrateName('my_tool_2'), 'my_tool_2');
      expect(rustCrateName('testing'), 'testing');
    });

    test('prefixes the names cargo refuses: built-in crates and keywords', () {
      expect(rustCrateName('test'), 'app_test');
      expect(rustCrateName('self'), 'app_self');
      for (final reserved in [
        'core',
        'std',
        'alloc',
        'proc_macro',
        'crate',
        'super',
        'async',
        'await',
        'fn',
        'type',
        'struct',
        'mod',
        'match',
        'loop',
        'impl',
        'trait',
        'enum',
        'use',
        'mut',
        'ref',
        'where',
        'move',
        'pub',
        'let',
        'if',
        'else',
        'for',
        'while',
        'in',
        'as',
        'box',
        'dyn',
        'yield',
        'const',
        'static',
        'unsafe',
        'extern',
        'return',
        'break',
        'continue',
        'true',
        'false',
        'macro',
        'final',
        'override',
        'priv',
        'typeof',
        'unsized',
        'virtual',
        'become',
        'abstract',
        'do',
        'try',
        'gen',
        // A package cannot share its name with a crate it depends on.
        'clap',
        'axum',
        'tokio',
        'tower',
        // The directories cargo keeps in target/.
        'build',
        'deps',
        'examples',
        'incremental',
      ]) {
        expect(rustCrateName(reserved), 'app_$reserved', reason: reserved);
      }
    });
  });

  group('api.axum', () {
    final recipe = recipeById('api.axum');

    test('is a server on its own port, opened on /health, next to the '
        'recommended FastAPI', () {
      expect(recipe, isNotNull);
      expect(recipe!.type, AppType.api);
      expect(recipe.shape, RunShape.server);
      expect(recipe.needsPort, isTrue);
      expect(recipe.openPath, '/health');
      expect(recipe.recommended, isFalse);
      expect(recipesFor(AppType.api).first.id, 'api.fastapi');
      expect(recipesFor(AppType.api).map((r) => r.id), contains('api.axum'));
    });

    test('starts through env: only the port is passed, loopback is in the '
        'code', () {
      final plan = planOf('api.axum', port: 5123);
      expect(plan.command(recipe!.run), 'env PORT=5123 cargo run --quiet');
      expect(plan.command(recipe.test), 'cargo test --quiet');
      expect(plan.command(recipe.build), 'cargo build');
      expect(plan.command(recipe.clean), 'cargo clean');
    });

    test('«Avvia» can run it: the guard lets it through, and `exec` gets a '
        'program, not an assignment', () {
      final run = planOf('api.axum', port: 5123).command(recipe!.run)!;
      expect(CommandGuard().assess(run).isDangerous, isFalse);
      expect(
        ProjectRunner.manifestCommand('/r/notes', run),
        "cd '/r/notes' && exec env PORT=5123 cargo run --quiet",
      );
    });

    test('pins axum 0.8, tokio 1 and tower 0.5 in Cargo.toml', () {
      final toml = planOf('api.axum').files['Cargo.toml']!;
      expect(toml, contains('name = "notes"'));
      expect(toml, contains('axum = "0.8"'));
      expect(
        toml,
        contains(
          'tokio = { version = "1", '
          'features = ["macros", "rt-multi-thread", "net"] }',
        ),
      );
      expect(toml, contains('[dev-dependencies]'));
      expect(
        toml.split('[dev-dependencies]').last,
        contains('tower = { version = "0.5", features = ["util"] }'),
      );
    });

    test('fetches the crates after the files are there', () {
      final plan = planOf('api.axum');
      expect(plan.steps.map((s) => s.argv), [
        ['cargo', 'fetch'],
      ]);
      expect(plan.steps.single.network, isTrue);
      expect(plan.usesNetwork, isTrue);
      // `cargo fetch` reads the Cargo.toml the recipe writes.
      expect(recipe!.filesFirst, isTrue);
    });

    test('main.rs: PORT parsed without unwrap, loopback fixed in code, '
        '/health, and a test through tower oneshot', () {
      final plan = planOf('api.axum', port: 5123);
      final main = plan.files['src/main.rs']!;
      expect(main, contains('env::var("PORT")'));
      expect(main, contains('parse::<u16>()'));
      expect(main, contains('.unwrap_or(5123)'));
      expect(main, contains('TcpListener::bind(("127.0.0.1", port))'));
      expect(main, isNot(contains('HOST')));
      expect(main, isNot(contains('0.0.0.0')));
      expect(main, contains('"/health"'));
      expect(main, contains('fn app() -> Router'));
      expect(main, contains('#[cfg(test)]'));
      expect(main, contains('tower::ServiceExt'));
      expect(main, contains('.oneshot('));
      // No unwrap outside the test module.
      expect(main.split('#[cfg(test)]').first, isNot(contains('unwrap()')));
      expect(main.split('#[cfg(test)]').first, isNot(contains('expect(')));
    });

    test('the crate name follows rustCrateName, the folder keeps the slug', () {
      final plan = planOf('api.axum', slug: 'self');
      expect(plan.targetPath, '/r/self');
      expect(plan.files['Cargo.toml'], contains('name = "app_self"'));
    });
  });

  group('cli.rust', () {
    final recipe = recipeById('cli.rust');

    test('is a one-shot command next to the recommended Python one', () {
      expect(recipe, isNotNull);
      expect(recipe!.type, AppType.cli);
      expect(recipe.shape, RunShape.oneShot);
      expect(recipe.needsPort, isFalse);
      expect(recipe.recommended, isFalse);
      expect(recipesFor(AppType.cli).first.id, 'cli.python');
      expect(recipesFor(AppType.cli).map((r) => r.id), contains('cli.rust'));
      expect(
        planOf('cli.rust').command(recipe.run),
        'cargo run --quiet -- greet',
      );
    });

    test('pins clap 4 with derive, and fetches it after the files', () {
      final plan = planOf('cli.rust');
      final toml = plan.files['Cargo.toml']!;
      expect(toml, contains('name = "notes"'));
      expect(toml, contains('clap = { version = "4", features = ["derive"] }'));
      expect(plan.steps.map((s) => s.argv), [
        ['cargo', 'fetch'],
      ]);
      expect(plan.steps.single.network, isTrue);
      expect(recipe!.filesFirst, isTrue);
    });

    test('logic and tests in src/lib.rs, a thin src/main.rs', () {
      final plan = planOf('cli.rust');
      expect(plan.files.keys, containsAll(['src/lib.rs', 'src/main.rs']));
      final lib = plan.files['src/lib.rs']!;
      expect(lib, contains('use clap::'));
      expect(lib, contains('Subcommand'));
      expect(lib, contains('#[cfg(test)]'));
      expect(lib, contains('#[test]'));
      final main = plan.files['src/main.rs']!;
      expect(main, contains('use notes::'));
      expect(main, isNot(contains('#[test]')));
    });

    test('main.rs names the crate cargo is given, not the folder', () {
      final plan = planOf('cli.rust', slug: 'test');
      expect(plan.files['Cargo.toml'], contains('name = "app_test"'));
      expect(plan.files['src/main.rs'], contains('use app_test::'));
    });
  });

  group('library.rust', () {
    final recipe = recipeById('library.rust');

    test('is a library with nothing to download', () {
      final plan = planOf('library.rust');
      expect(recipe, isNotNull);
      expect(recipe!.type, AppType.library);
      expect(recipe.shape, RunShape.oneShot);
      expect(recipe.recommended, isFalse);
      expect(recipesFor(AppType.library).first.id, 'library.dart');
      expect(
        recipesFor(AppType.library).map((r) => r.id),
        contains('library.rust'),
      );
      expect(plan.steps, isEmpty);
      expect(plan.usesNetwork, isFalse);
    });

    test('"run" of a library is its tests: there is no binary to start', () {
      final plan = planOf('library.rust');
      expect(plan.command(recipe!.run), 'cargo test --quiet');
    });

    test('src/lib.rs has a unit test and a doc-test on the crate name', () {
      final plan = planOf('library.rust');
      expect(plan.files.keys, containsAll(['Cargo.toml', 'src/lib.rs']));
      expect(plan.files.keys, isNot(contains('src/main.rs')));
      final toml = plan.files['Cargo.toml']!;
      expect(toml, contains('name = "notes"'));
      expect(toml.split('[dependencies]').last.trim(), isEmpty);
      final lib = plan.files['src/lib.rs']!;
      expect(lib, contains('#[cfg(test)]'));
      expect(lib, contains('#[test]'));
      expect(lib, contains('/// ```'));
      expect(lib, contains('notes::'));
    });

    test('the doc-test uses the crate name for a refused slug', () {
      final plan = planOf('library.rust', slug: 'core');
      expect(plan.files['Cargo.toml'], contains('name = "app_core"'));
      expect(plan.files['src/lib.rs'], contains('app_core::'));
    });
  });

  group('the files rustfmt would leave alone', () {
    final cargo = _hasRustfmt();

    // The project name reaches the Rust sources: a long one must not change
    // how rustfmt wraps a line, or the first check would fail by name.
    for (final id in rustIds) {
      for (final slug in ['notes', 'a${'b' * 63}']) {
        test('$id as «$slug» is already formatted', () {
          final dir = Directory.systemTemp.createTempSync('rust_recipe_fmt');
          addTearDown(() => dir.deleteSync(recursive: true));
          for (final e in planOf(id, slug: slug).files.entries) {
            File('${dir.path}/${e.key}')
              ..createSync(recursive: true)
              ..writeAsStringSync(e.value);
          }
          final r = Process.runSync('cargo', [
            'fmt',
            '--check',
          ], workingDirectory: dir.path);
          expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
        }, skip: cargo ? null : 'rustfmt is not installed');
      }
    }
  });
}

bool _hasRustfmt() {
  try {
    return Process.runSync('cargo', ['fmt', '--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}
