import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/cinematic_scroll.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_frontmatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final skill = cinematicScrollSkillFiles.entries.firstWhere(
    (e) => e.key.endsWith('.md'),
  );
  final engine = cinematicScrollSkillFiles.entries.firstWhere(
    (e) => e.key.endsWith('.js'),
  );

  RecipePlan plan({String name = 'La mia vetrina', String about = ''}) =>
      planRecipe(
        recipeById('site.scroll')!,
        slug: 'vetrina',
        root: '/r',
        name: name,
        description: about,
        port: 5111,
      );

  group('the skill', () {
    test('a model gets it whole: under what the skill tool returns', () {
      final parsed = parseSkillFile(skill.value);
      expect(parsed.body.length, lessThan(AgentToolExecutor.maxSkillChars));
      expect(parsed.meta.description, isNotEmpty);
      expect(parsed.meta.when, isNotEmpty);
    });

    test('names the engine where it is written, and its source', () {
      expect(skill.value, contains(engine.key));
      expect(skill.value, contains('MotionSites'));
      expect(skill.value, contains('MIT'));
      expect(
        File('THIRD_PARTY_NOTICES.md').readAsStringSync(),
        contains('Copyright (c) 2026 MotionSites'),
      );
    });

    test('for what is made of pages, and nothing else', () {
      expect(AppType.values.where(hasCinematicScroll), [
        AppType.web,
        AppType.fullstack,
        AppType.site,
      ]);
    });
  });

  group('site.scroll', () {
    test('offline: no step, no network, nothing from another site', () {
      final p = plan();
      expect(p.recipe.type, AppType.site);
      expect(p.steps, isEmpty);
      expect(p.usesNetwork, isFalse);
      for (final e in p.files.entries) {
        if (!e.key.endsWith('.html') && !e.key.endsWith('.css')) continue;
        expect(e.value, isNot(contains('http')), reason: e.key);
      }
      // The page and the skill carry the same engine.
      expect(p.files['scroll.js'], engine.value);
      expect(defaultRecipeFor(AppType.site)!.id, 'site.static');
    });

    test('the person\'s words are text, never markup or a placeholder', () {
      final page = plan(
        name: 'Bar <b> & "Co" __ABOUT__',
        about: 'Caffè </p><script>',
      ).files['index.html']!;
      expect(page, contains('Bar &lt;b&gt; &amp; &quot;Co&quot; __ABOUT__'));
      expect(page, contains('Caffè &lt;/p&gt;&lt;script&gt;'));
      expect(page, isNot(contains('__NAME__')));
    });

    test('its card in the gallery', () {
      final o = outcomeById('scroll-site')!;
      expect(o.recipe.id, 'site.scroll');
      expect(rankOutcomes('un sito animato per il bar').first.id, o.id);
      expect(rankOutcomes('un sito per il bar').first.id, 'site');
    });
  });

  group('its check', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('scroll');
      for (final f in plan().files.entries) {
        File('${dir.path}/${f.key}')
          ..createSync(recursive: true)
          ..writeAsStringSync(f.value);
      }
    });
    tearDown(() => dir.deleteSync(recursive: true));

    ProcessResult check() =>
        Process.runSync('python3', ['${dir.path}/tools/check_scroll.py']);

    String said(String from, String to) {
      final page = File('${dir.path}/index.html');
      page.writeAsStringSync(page.readAsStringSync().replaceFirst(from, to));
      final r = check();
      expect(r.exitCode, 1, reason: '${r.stdout}${r.stderr}');
      return '${r.stdout}';
    }

    test('passes on the page as it is created', () {
      final r = check();
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    });

    test('a wrong moment', () {
      expect(said('-1 0 .12 .2', '.4 .2'), contains('data-show'));
    });

    test('a film with pictures missing', () {
      expect(
        said(
          '<div class="sole"',
          '<canvas data-frames="film/{n}.webp" data-count="3"></canvas>'
              '<div class="sole"',
        ),
        contains('mancano 3 immagini'),
      );
    });

    test('something from another site', () {
      expect(
        said('src="scroll.js"', 'src="https://cdn.example.com/scroll.js"'),
        contains('altro sito'),
      );
    });
  }, skip: Platform.isWindows ? 'python3 may be the Store alias' : false);
}
