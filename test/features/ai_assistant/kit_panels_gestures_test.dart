// What the Kit's panels let one do without opening a file: change one fact,
// flip a rule, take something back, find one thing among many, try a command.

import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/widgets/glass/glass_kit.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_description_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_memory_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_rules_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_settings_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_skills_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project_plan_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory root;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('kit_gestures_');
  });
  tearDown(() => root.deleteSync(recursive: true));

  File file(String name) => File('${root.path}/.brainiac/$name');
  void write(String name, String text) => file(name)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  Future<void> pump(WidgetTester t, Widget panel) async {
    t.view.physicalSize = const Size(620, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('it'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: panel),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.first);
    await t.pumpAndSettle();
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('Descrizione: filling a part writes its heading', (t) async {
    write('description.md', 'Un gestionale.');
    await pump(t, ProjectDescriptionPanel(projectPath: root.path));
    await t.enterText(find.byType(TextField).at(1), 'La reception.');
    await t.pump();
    await tap(t, key('panel-save'));
    expect(
      file('description.md').readAsStringSync().trim(),
      'Un gestionale.\n\n## Per chi è\nLa reception.',
    );
  });

  testWidgets('Memoria: one fact changes, one goes and comes back', (t) async {
    write('memory.md', '- [2026-11-03] SQLite.\n- [2026-11-20] Tablet.\n');
    await pump(t, ProjectMemoryPanel(projectPath: root.path));
    await tap(t, key('memory.edit.0'));
    await t.enterText(key('memory.editor.text'), 'Postgres.');
    await tap(t, key('memory.editor.done'));
    await tap(t, key('memory.delete.1'));
    expect(key('memory.note.1'), findsNothing);
    await tap(t, find.text('Ripristina'));
    expect(key('memory.note.1'), findsOneWidget);
    await tap(t, key('panel-save'));
    expect(
      file('memory.md').readAsStringSync(),
      '- [2026-11-03] Postgres.\n- [2026-11-20] Tablet.\n',
    );
  });

  testWidgets('Regole: a tap makes a rule mandatory, and a removed one comes '
      'back', (t) async {
    write('rules.md', '# Regole\n\n- Rispondi breve.\n- Usa le prove.\n');
    await pump(t, ProjectRulesPanel(projectPath: root.path));
    await tap(t, key('rules.strength.0'));
    await tap(t, key('rules.delete.1'));
    expect(find.text('Usa le prove.'), findsNothing);
    await tap(t, find.text('Ripristina'));
    await tap(t, key('panel-save'));
    final saved = file('rules.md').readAsStringSync();
    expect(saved, contains('Rispondi breve. <!-- obbligatoria -->'));
    expect(saved, contains('- Usa le prove.'));
  });

  testWidgets('Regole: with many, the search leaves the ones asked for', (
    t,
  ) async {
    write('rules.md', [for (var i = 0; i < 9; i++) '- Regola $i'].join('\n'));
    await pump(t, ProjectRulesPanel(projectPath: root.path));
    await t.enterText(
      find.descendant(
        of: find.byType(GlassSearch),
        matching: find.byType(TextField),
      ),
      'regola 7',
    );
    await t.pumpAndSettle();
    expect(find.text('Regola 7'), findsOneWidget);
    expect(find.text('Regola 3'), findsNothing);
  });

  testWidgets('Skill: «Quando usarla» goes to the file\'s head', (t) async {
    write('skills/cassa.md', 'Conta gli incassi.\n');
    await pump(t, ProjectSkillsPanel(projectPath: root.path));
    await tap(t, key('skill-cassa'));
    await t.enterText(key('skill-when'), 'a fine giornata');
    await t.pump();
    await tap(t, key('panel-save'));
    expect(
      file('skills/cassa.md').readAsStringSync(),
      startsWith('---\nwhen: a fine giornata\n---\nConta gli incassi.'),
    );
  });

  testWidgets('Piano: «Adesso» runs the first open step, and ticks it', (
    t,
  ) async {
    write('plan.md', '# Piano\n\n- [x] uno\n- [ ] due\n- [ ] tre\n');
    final ran = <int>[];
    await pump(
      t,
      ProjectPlanPanel(
        projectPath: root.path,
        onRunStep: ran.add,
        onRunNext: () {},
      ),
    );
    await tap(t, find.byKey(const Key('plan-run-now')));
    expect(ran, [1]);
    await tap(t, find.byKey(const Key('plan-done-now')));
    expect(file('plan.md').readAsStringSync(), contains('- [x] due'));
  });

  testWidgets('Avvio: «Prova» asks for the command by name', (t) async {
    ProjectManifest.fromPlan(
      planRecipe(
        recipeById('api.go')!,
        slug: 'prova',
        root: root.path,
        port: 5123,
      ),
    ).save(root.path);
    final tried = <String>[];
    await pump(
      t,
      ProjectSettingsPanel(projectPath: root.path, onTry: tried.add),
    );
    await tap(t, find.byKey(const Key('settings-test-try')));
    expect(tried, ['test']);
    // The port in use is looked up with a time limit of its own.
    await t.pump(const Duration(seconds: 4));
  });
}
