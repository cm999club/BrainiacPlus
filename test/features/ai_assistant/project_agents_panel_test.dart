import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_agents_panel.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../support/find_model_logo.dart';

/// The Sottoagenti panel (spec 2026-10-20): the project's team, listed and
/// edited next to Regole, Memoria and Skill.
void main() {
  late Directory project;
  setUp(() => project = Directory.systemTemp.createTempSync('agents_panel'));
  tearDown(() => project.deleteSync(recursive: true));

  File file(String id) => File('${project.path}/.brainiac/agents/$id.md');

  void seed(String id, String text) => file(id)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  Future<void> pump(
    WidgetTester tester, {
    ValueNotifier<bool>? dirty,
    Size size = const Size(900, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ProjectAgentsPanel(projectPath: project.path, dirty: dirty),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Finder field(String key) => find.byKey(ValueKey('agent-$key'));

  testWidgets('wears the shared chrome; an empty team says what happens '
      'without one', (tester) async {
    await pump(tester);
    final header = find.byKey(const ValueKey('panel-header'));
    expect(
      find.descendant(of: header, matching: find.byIcon(AppIcons.agents)),
      findsOneWidget,
    );
    expect(find.text('Sottoagenti del progetto'), findsOneWidget);
    expect(find.textContaining('Generalista'), findsWidgets);
    expect(find.byKey(const ValueKey('panel-save')), findsNothing);
  });

  testWidgets('a new subagent is written with its fields, and listed', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Nuovo sottoagente'));
    await tester.pump();

    await tester.enterText(field('name'), 'Gameplay');
    await tester.enterText(field('role'), 'Regole e fisica');
    await tester.enterText(field('folders'), 'lib/game\ntest/game/');
    await tester.enterText(field('model'), 'qwen3.8-27b');
    await tester.enterText(field('prompt'), 'Sei il gameplay.');
    // Only some tools: the run's are the default.
    await tester.tap(field('all-tools'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('agent-tool-read_file')));
    await tester.tap(find.byKey(const ValueKey('agent-tool-write_file')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('panel-save')));
    await tester.pump();

    final saved = const ProjectAgentsService().read(project.path, 'gameplay')!;
    expect(saved.name, 'Gameplay');
    expect(saved.role, 'Regole e fisica');
    expect(saved.folders, ['lib/game', 'test/game']);
    expect(saved.tools, {ToolType.readFile, ToolType.writeFile});
    expect(saved.model, 'qwen3.8-27b');
    expect(saved.prompt, 'Sei il gameplay.');
    // Back on the list.
    expect(find.text('Gameplay'), findsOneWidget);
    expect(find.textContaining('lib/game/'), findsOneWidget);
  });

  testWidgets('a folder outside the project or a model that is an address '
      'keeps «Salva» off and says why', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Nuovo sottoagente'));
    await tester.pump();
    await tester.enterText(field('name'), 'X');
    await tester.enterText(field('folders'), '../fuori');
    await tester.pump();
    expect(find.textContaining('fuori dal progetto'), findsOneWidget);
    final save = tester.widget<FilledButton>(
      find.byKey(const ValueKey('panel-save')),
    );
    expect(save.onPressed, isNull);

    await tester.enterText(field('folders'), 'lib');
    await tester.enterText(field('model'), 'http://evil.example');
    await tester.pump();
    expect(find.textContaining('modello non valido'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('panel-save')))
          .onPressed,
      isNull,
    );
    expect(file('x').existsSync(), isFalse);
  });

  testWidgets('a name with no letters is refused, nothing written', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Nuovo sottoagente'));
    await tester.pump();
    await tester.enterText(field('name'), '###');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('panel-save')));
    await tester.pump();
    expect(find.textContaining('Nome non valido'), findsOneWidget);
    expect(Directory('${project.path}/.brainiac/agents').existsSync(), isFalse);
  });

  testWidgets('editing keeps the fields, a rename moves the file, and a '
      'name taken by another subagent is refused', (tester) async {
    seed('ui', '---\nname: "UI"\nrole: "HUD"\n---\nFai la HUD.\n');
    seed('audio', '---\nname: "Audio"\n---\nSuoni.\n');
    await pump(tester);

    await tester.tap(find.byKey(const ValueKey('agent-edit-ui')));
    await tester.pump();
    expect(tester.widget<TextField>(field('role')).controller!.text, 'HUD');
    // Taken: «Audio» is another subagent's file.
    await tester.enterText(field('name'), 'Audio');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('panel-save')));
    await tester.pump();
    expect(find.textContaining('esiste già'), findsOneWidget);
    expect(file('audio').readAsStringSync(), contains('Suoni.'));

    await tester.enterText(field('name'), 'Interfaccia');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('panel-save')));
    await tester.pump();
    expect(file('ui').existsSync(), isFalse);
    expect(file('interfaccia').readAsStringSync(), contains('Fai la HUD.'));
  });

  testWidgets('the run\'s tools stay the run\'s when they are not touched', (
    tester,
  ) async {
    seed('ui', '---\nname: "UI"\n---\nFai la HUD.\n');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('agent-edit-ui')));
    await tester.pump();
    await tester.enterText(field('role'), 'HUD');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('panel-save')));
    await tester.pump();
    expect(
      const ProjectAgentsService().read(project.path, 'ui')!.tools,
      isNull,
    );
  });

  testWidgets('a subagent the team cannot use says why in the list', (
    tester,
  ) async {
    seed('rotto', '---\nname: [rotto\n---\n');
    seed('strano', '---\ntools: ["read_fil"]\n---\n');
    await pump(tester);
    expect(find.textContaining('non leggibile'), findsOneWidget);
    expect(find.textContaining('read_fil'), findsOneWidget);
  });

  testWidgets('a file whose name is not a slug is said, not ignored in '
      'silence', (tester) async {
    seed('Gameplay', 'Sei il gameplay.');
    await pump(tester);
    expect(find.textContaining('Ignorati: Gameplay.md'), findsOneWidget);
  });

  testWidgets('delete asks first, then removes the file', (tester) async {
    seed('ui', '---\nname: "UI"\n---\nFai la HUD.\n');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('agent-delete-ui')));
    await tester.pumpAndSettle();
    expect(find.text('Eliminare «UI»?'), findsOneWidget);
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(file('ui').existsSync(), isTrue);

    await tester.tap(find.byKey(const ValueKey('agent-delete-ui')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elimina'));
    await tester.pumpAndSettle();
    expect(file('ui').existsSync(), isFalse);
    expect(find.text('UI'), findsNothing);
  });

  /// What the office reads (`projectAgentsProvider`), from the panel's own
  /// scope: it keeps what it read until the panel invalidates it.
  Future<List<String>> officeSees(WidgetTester tester) async {
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProjectAgentsPanel)),
    );
    final listing = await container.read(
      projectAgentsProvider(project.path).future,
    );
    return [for (final a in listing.agents) a.id];
  }

  testWidgets('a save and a rename reach the office\'s roster', (tester) async {
    await pump(tester);
    expect(await officeSees(tester), isEmpty);

    await tester.tap(find.text('Nuovo sottoagente'));
    await tester.pump();
    await tester.enterText(field('name'), 'Gameplay');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('panel-save')));
    await tester.pump();
    expect(await officeSees(tester), ['gameplay']);

    await tester.tap(find.byKey(const ValueKey('agent-edit-gameplay')));
    await tester.pump();
    await tester.enterText(field('name'), 'Fisica');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('panel-save')));
    await tester.pump();
    expect(await officeSees(tester), ['fisica']);
  });

  testWidgets('a delete reaches the office\'s roster', (tester) async {
    seed('ui', '---\nname: "UI"\n---\nFai la HUD.\n');
    await pump(tester);
    expect(await officeSees(tester), ['ui']);

    await tester.tap(find.byKey(const ValueKey('agent-delete-ui')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elimina'));
    await tester.pumpAndSettle();
    expect(await officeSees(tester), isEmpty);
  });

  testWidgets('a narrow, short panel scrolls its editor instead of '
      'overflowing', (tester) async {
    seed(
      'gameplay',
      '---\nname: "Gameplay"\nrole: "${'Regole della partita ' * 6}"\n'
          'folders: ["lib/game", "test/game"]\ntools: ["read_file", "run"]\n'
          '---\nSei il gameplay.\n',
    );
    await pump(tester, size: const Size(360, 520));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('agent-edit-gameplay')));
    await tester.pump();
    expect(tester.takeException(), isNull);
    // The warning under «run» is a scroll away, and «Salva» stays put.
    await tester.scrollUntilVisible(
      find.textContaining('dalla shell'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('dalla shell'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('panel-save')), findsOneWidget);
  });

  testWidgets('tells the screen about unsaved edits, and not about opening '
      'the editor', (tester) async {
    seed('ui', '---\nname: "UI"\n---\nFai la HUD.\n');
    final dirty = ValueNotifier(false);
    await pump(tester, dirty: dirty);
    await tester.tap(find.byKey(const ValueKey('agent-edit-ui')));
    await tester.pump();
    expect(dirty.value, isFalse);
    await tester.enterText(field('prompt'), 'Altro.');
    await tester.pump();
    expect(dirty.value, isTrue);
    await tester.tap(find.text('Annulla'));
    await tester.pump();
    expect(dirty.value, isFalse);
  });

  testWidgets('a subagent with a model shows its logo before it, and Orca '
      'reads the line as before', (tester) async {
    seed('ui', '---\nname: "UI"\nmodel: "qwen3.8-27b"\n---\nFai la HUD.\n');
    seed('audio', '---\nname: "Audio"\n---\nSuoni.\n');
    final semantics = tester.ensureSemantics();
    await pump(tester);
    expect(findModelLogo(ModelMaker.qwen, size: 14), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp(r'tutto il progetto · gli strumenti della run · qwen3\.8-27b'),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('«Assistenti Plus» marks the project\'s languages and adds '
      'one as an ordinary subagent file', (tester) async {
    File('${project.path}/go.mod').writeAsStringSync('module x\n');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('agents.plus')));
    await tester.pump();

    expect(find.byKey(const ValueKey('agents.plus.hint')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('plus-go-plus')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Go Plus'), findsOneWidget);
    expect(find.byKey(const ValueKey('plus-logo-go-plus')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('plus-recommended-go-plus')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('plus-recommended-python-plus')),
      findsNothing,
    );

    // Below the starter team and the role specialists: scrolled to.
    await tester.ensureVisible(find.byKey(const ValueKey('plus-add-go-plus')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('plus-add-go-plus')));
    await tester.pump();
    final text = file('go-plus').readAsStringSync();
    expect(text, contains('name: "Go Plus"'));
    expect(text, contains('go test -race'));
    // Added: no second «Aggiungi» for it.
    expect(find.byKey(const ValueKey('plus-add-go-plus')), findsNothing);
    expect(find.text('Aggiunto'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('agents.plus.back')));
    await tester.pump();
    expect(find.text('Go Plus'), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-edit-go-plus')), findsOneWidget);
    // Its language's logo, in the list and in the team.
    expect(find.byKey(const ValueKey('agent-logo-go-plus')), findsOneWidget);
  });

  testWidgets('«Squadra base» adds the project\'s language, Revisore and '
      'Tester in one click; the specialists keep only their tools', (
    tester,
  ) async {
    File('${project.path}/go.mod').writeAsStringSync('module x\n');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('agents.plus')));
    await tester.pump();
    expect(find.text('Specialisti di ruolo'.toUpperCase()), findsOneWidget);
    expect(find.byKey(const ValueKey('role-sicurezza')), findsOneWidget);
    expect(find.text('Go Plus · Revisore · Tester'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('agents.starter.add')));
    await tester.pump();
    for (final id in ['revisore', 'tester', 'go-plus']) {
      expect(file(id).existsSync(), isTrue, reason: id);
    }
    expect(file('revisore').readAsStringSync(), isNot(contains('edit_file')));
    expect(find.text('La squadra base c\'è già.'), findsOneWidget);
    expect(find.byKey(const ValueKey('agents.starter.add')), findsNothing);
  });

  testWidgets('a project with nobody offers its squad at once, before any '
      'list; one made of files offers the crafts of content', (tester) async {
    const ProjectManifest(
      type: 'creative',
      recipe: 'creative.video',
      kind: ProjectKind.generic,
      outcome: 'reel',
    ).save(project.path);
    await pump(tester);
    expect(
      find.text('Sceneggiatura · Grafica · Montaggio · Controllo finale'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('agents.starter.add')));
    await tester.pump();
    expect(file('montaggio').existsSync(), isTrue);
    expect(find.byKey(const ValueKey('agent-edit-montaggio')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('agents.plus')));
    await tester.pump();
    expect(find.text('MESTIERI DEI CONTENUTI'), findsOneWidget);
  });
}
