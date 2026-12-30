import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/system_install.dart';
import 'package:brainiac_plus/core/platform/tool_downloads.dart';
import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/blood_files.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/stack_detector.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_frontmatter.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_library.dart';
import 'package:brainiac_plus/features/dashboard/console/project_sdks.dart';
import 'package:brainiac_plus/features/dashboard/console/project_toolbox.dart';
import 'package:flutter_test/flutter_test.dart';

/// Blood 0.0.28 in use, 0.0.27 beside it.
class _Blood implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => ProcessRunResult(
    exitCode: 0,
    stdout: args.first == 'toolchain'
        ? '  0.0.27\n* 0.0.28 (default)\n'
        : 'blood 0.0.28 (#de7e0ab5, store vintage #b6a0044a)\n',
    stderr: '',
  );
}

void main() {
  final recipe = recipeById('cli.blood')!;
  RecipePlan plan(String slug) => planRecipe(recipe, slug: slug, root: '/r');

  group('the recipe', () {
    test('experimental, beside Python and Rust, with a fixed version', () {
      expect(recipe.type, AppType.cli);
      expect(recipe.experimental, isTrue);
      expect(recipe.recommended, isFalse);
      expect(defaultRecipeFor(AppType.cli)!.id, isNot('cli.blood'));
      // The version is asked of the tool when the files are written.
      expect(recipe.pinsTool, 'blood');
      expect(
        plan('note').files['package.blood'],
        contains('toolchain: "$kToolVersionMark"'),
      );
      expect(plan('note').usesNetwork, isFalse);
    });

    test('a name Blood does not take gets a tail', () {
      expect(plan('note').files['main.blood'], startsWith('namespace note\n'));
      for (final word in ['match', 'std', 'cli']) {
        final files = plan(word).files;
        expect(files['main.blood'], startsWith('namespace ${word}_app\n'));
        expect(files['package.blood'], contains('entry: "${word}_app.main"'));
      }
    });
  });

  test('everything in Blood is experimental, and says it is an alpha', () {
    final blood = [
      for (final r in recipeCatalogue)
        if (r.kind == ProjectKind.blood) r,
    ];
    expect(blood.map((r) => r.id), ['api.blood', 'cli.blood', 'cli.blood-mcp']);
    for (final r in blood) {
      expect(r.experimental && r.alpha, isTrue, reason: r.id);
      expect(r.recommended, isFalse, reason: r.id);
      expect(r.pinsTool, 'blood', reason: r.id);
      final files = planRecipe(r, slug: 'http', root: '/r', port: 5199).files;
      expect(files.values.join(), isNot(contains('__NAME__')), reason: r.id);
      expect(files['main.blood'], contains('namespace http_app\n'));
    }
  });

  test('the API keeps its data out of git, and gets the port of the app', () {
    final api = planRecipe(
      recipeById('api.blood')!,
      slug: 'note',
      root: '/r',
      port: 5199,
    );
    expect(api.files['.gitignore'], contains('/api.db\n'));
    expect(recipeById('api.blood')!.run, contains('{port}'));
  });

  test('a project is known by its files, on its own or as a workspace', () {
    for (final marker in ['package.blood', 'workspace.blood']) {
      final dir = Directory.systemTemp.createTempSync('blood-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/$marker').writeAsStringSync('');
      File('${dir.path}/README.md').writeAsStringSync('');
      expect(detectProjectKind(dir.path), ProjectKind.blood);
      expect(detectStack(dir.path)?.kind, ProjectKind.blood);
    }
    expect(
      verifyCommandForKind(ProjectKind.blood, '/p'),
      "cd '/p' && $bloodVerify",
    );
  });

  group('the guide for the agents', () {
    test('a model gets it whole, and is told it is not Rust', () {
      final parsed = parseSkillFile(bloodSkill);
      expect(parsed.body.length, lessThan(AgentToolExecutor.maxSkillChars));
      expect(parsed.meta.description, isNotEmpty);
      expect(parsed.meta.when, isNotEmpty);
      expect(parsed.body, contains('never write Rust'));
      expect(
        File('THIRD_PARTY_NOTICES.md').readAsStringSync(),
        contains('Copyright (c) 2026 Anomaly'),
      );
    });

    test('is written in the project', () {
      final dir = Directory.systemTemp.createTempSync('blood-');
      addTearDown(() => dir.deleteSync(recursive: true));
      expect(installBloodSkill(dir.path), isTrue);
      expect(
        File('${dir.path}/.brainiac/skills/blood.md').readAsStringSync(),
        bloodSkill,
      );
    });
  });

  test('installs by itself on Linux and on a Mac, by hand on Windows', () {
    final version = kToolDownloads['blood']!.version;
    for (final (os, file) in [
      (HostOs.linux, 'linux-x86_64'),
      (HostOs.macos, 'macos-arm64'),
    ]) {
      final r = installRecipeFor('blood', os)!;
      expect(r.via, InstallVia.download);
      expect(r.command, contains('blood-$version-$file'));
      expect(combinedRecipe(['blood'], os)!.command, r.command);
    }
    expect(installRecipeFor('blood', HostOs.windows)!.runnable, isFalse);
    expect(
      toolDownloadFor('blood')!.fileFor(arm: false, mac: true),
      isNull,
      reason: 'no build for an Intel Mac',
    );
  });

  test(
    'the console reads the version of the project, not the one in use',
    () async {
      final home = Directory.systemTemp.createTempSync('blood-');
      addTearDown(() => home.deleteSync(recursive: true));
      final program = File('${home.path}/bin/blood')
        ..createSync(recursive: true);
      Process.runSync('chmod', ['755', program.path]);
      final box = ProjectToolbox(
        os: HostOs.linux,
        probe: ToolchainProbe(env: {'PATH': '${home.path}/bin'}),
        runner: _Blood(),
      );
      Future<SdkStatus> sdk(String pin) async {
        File(
          '${home.path}/package.blood',
        ).writeAsStringSync('Package {\n    toolchain: "$pin"\n}\n');
        return (await box.readSdks(
          home.path,
        )).firstWhere((s) => s.need.id == 'blood');
      }

      final here = await sdk('0.0.27');
      expect(here.version, '0.0.27');
      expect(here.outOfRange, isFalse);
      final other = await sdk('0.0.26');
      expect(other.version, '0.0.28');
      expect(other.outOfRange, isTrue);
      final way = updateWay(other, HostOs.linux, home: '/h');
      expect((way! as SdkCommand).command, 'blood toolchain install 0.0.26');
      expect(
        updateWay(other, HostOs.windows, home: r'C:\h'),
        isNot(isA<SdkCommand>()),
      );
      expect(
        updateWay(SdkStatus(other.need), HostOs.linux, home: '/h'),
        isNot(isA<SdkCommand>()),
        reason: 'nothing to run without Blood',
      );
    },
    testOn: '!windows',
  );
}
