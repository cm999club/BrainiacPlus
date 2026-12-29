import 'dart:io';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/glass/glass_kit.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTasksInFlightProvider;

import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show composerPrefillProvider;
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_skills_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/features/ai_assistant/providers/skill_catalog_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'research_panel_harness.dart';

import '../../support/find_tooltip.dart';

void main() {
  late Directory project;
  setUp(() => project = Directory.systemTemp.createTempSync('skills_panel'));
  tearDown(() => project.deleteSync(recursive: true));

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    List<Override> overrides = const [],
  }) async {
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(body: ProjectSkillsPanel(projectPath: project.path)),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('new skill via the inline editor creates the slugged file', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Nuova skill'));
    await tester.pump();

    await tester.enterText(find.byType(TextField).first, 'Deploy Fly');
    await tester.enterText(find.byType(TextField).last, 'flyctl deploy');
    await tester.tap(find.text('Salva'));
    await tester.pump();

    final file = File('${project.path}/.brainiac/skills/deploy-fly.md');
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), 'flyctl deploy');
    // Back on the list, showing the new skill.
    expect(find.text('deploy-fly'), findsOneWidget);
  });

  testWidgets('invalid name is refused with an error, no file written', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Nuova skill'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '###');
    await tester.pump();
    await tester.tap(find.text('Salva'));
    await tester.pump();

    expect(find.textContaining('Nome non valido'), findsOneWidget);
    expect(Directory('${project.path}/.brainiac/skills').existsSync(), isFalse);
  });

  testWidgets('«Usa» hands the skill to the composer as a chip', (
    tester,
  ) async {
    File('${project.path}/.brainiac/skills/deploy.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('Rilascia su fly.io\n1. flyctl deploy');
    final container = await pump(tester);

    await tester.tap(find.text('Usa'));
    await tester.pump();
    final handed = container.read(composerSkillProvider);
    expect(handed?.name, 'deploy');
    expect(handed?.skill?.body, 'Rilascia su fly.io\n1. flyctl deploy');
    expect(container.read(composerPrefillProvider), isNull);
  });

  testWidgets('delete removes the skill from disk and list', (tester) async {
    File('${project.path}/.brainiac/skills/deploy.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    await pump(tester);
    await tester.tap(findTooltip('Elimina'));
    await tester.pump();

    expect(
      File('${project.path}/.brainiac/skills/deploy.md').existsSync(),
      isFalse,
    );
    expect(find.text('deploy'), findsNothing);
  });

  testWidgets('wears the shared chrome: the header over the list and over '
      'the editor, «Salva» only in the editor', (tester) async {
    await pump(tester);

    final header = find.byKey(const ValueKey('panel-header'));
    expect(
      find.descendant(of: header, matching: find.byIcon(AppIcons.automation)),
      findsOneWidget,
    );
    expect(find.text('Skill del progetto'), findsOneWidget);
    expect(find.byKey(const ValueKey('panel-save')), findsNothing);

    await tester.tap(find.text('Nuova skill'));
    await tester.pump();
    expect(header, findsOneWidget);
    expect(
      find.descendant(of: header, matching: find.byIcon(AppIcons.automation)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('panel-save')), findsOneWidget);
    expect(find.text('Annulla'), findsOneWidget);
  });

  testWidgets('a write that fails names the file in the bar and leaves the '
      'name alone', (tester) async {
    // A FILE where the .brainiac directory should be: the write fails.
    File('${project.path}/.brainiac').writeAsStringSync('in the way');
    await pump(tester);
    await tester.tap(find.text('Nuova skill'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'Deploy Fly');
    await tester.enterText(find.byType(TextField).last, 'flyctl deploy');
    await tester.tap(find.text('Salva'));
    await tester.pump();

    expect(
      find.text('Non sono riuscito a scrivere .brainiac/skills/deploy-fly.md'),
      findsOneWidget,
    );
    expect(find.textContaining('Nome non valido'), findsNothing);
    // Still the editor, still savable.
    expect(find.byKey(const ValueKey('panel-save')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('panel-save')))
          .onPressed,
      isNotNull,
    );
  });

  group('«Salva» in the editor follows the text', () {
    bool canSave(WidgetTester tester) =>
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('panel-save')))
            .onPressed !=
        null;

    Future<void> ctrlS(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('a new skill nobody typed in is clean: Salva off, Ctrl+S '
        'inert; a name turns it on; deleting it again turns it off', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.text('Nuova skill'));
      await tester.pump();
      expect(canSave(tester), isFalse);

      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      expect(canSave(tester), isFalse, reason: 'focus is not an edit');
      await ctrlS(tester);
      expect(
        Directory('${project.path}/.brainiac/skills').existsSync(),
        isFalse,
      );

      await tester.enterText(find.byType(TextField).first, 'Deploy Fly');
      await tester.pump();
      expect(canSave(tester), isTrue);
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();
      expect(canSave(tester), isFalse);

      await tester.enterText(find.byType(TextField).last, 'flyctl deploy');
      await tester.pump();
      expect(canSave(tester), isTrue, reason: 'the body counts too');
    });

    testWidgets('an existing skill opened for editing is clean until its '
        'name or body changes', (tester) async {
      File('${project.path}/.brainiac/skills/deploy.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('flyctl deploy');
      await pump(tester);
      await tester.tap(findTooltip('Modifica'));
      await tester.pump();
      expect(canSave(tester), isFalse);

      await tester.enterText(find.byType(TextField).last, 'flyctl deploy -a x');
      await tester.pump();
      expect(canSave(tester), isTrue);
      await tester.enterText(find.byType(TextField).last, 'flyctl deploy');
      await tester.pump();
      expect(canSave(tester), isFalse, reason: 'typed and put back');

      await tester.enterText(find.byType(TextField).first, 'deploy-fly');
      await tester.pump();
      expect(canSave(tester), isTrue, reason: 'a rename is an edit');
    });

    testWidgets('Annulla and the research button wrap in a narrow panel '
        'instead of overflowing', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pump(tester);
      await tester.tap(find.text('Nuova skill'));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Annulla'), findsOneWidget);
    });
  });

  testWidgets('Ctrl+S saves the skill from the editor', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Nuova skill'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'Deploy Fly');
    await tester.enterText(find.byType(TextField).last, 'flyctl deploy');
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(
      File('${project.path}/.brainiac/skills/deploy-fly.md').readAsStringSync(),
      'flyctl deploy',
    );
    // Back on the list.
    expect(find.text('Nuova skill'), findsOneWidget);
    expect(find.text('deploy-fly'), findsOneWidget);
  });

  group('onSaved', () {
    late int saved;
    setUp(() => saved = 0);

    Future<void> pumpPanel(WidgetTester tester) => tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ProjectSkillsPanel(
              projectPath: project.path,
              onSaved: () => saved++,
            ),
          ),
        ),
      ),
    );

    testWidgets('is called by a skill saved, and not by a name refused', (
      tester,
    ) async {
      await pumpPanel(tester);
      await tester.tap(find.text('Nuova skill'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '###');
      await tester.pump();
      await tester.tap(find.text('Salva'));
      await tester.pump();
      expect(find.textContaining('Nome non valido'), findsOneWidget);
      expect(saved, 0);

      await tester.enterText(find.byType(TextField).first, 'Deploy Fly');
      await tester.enterText(find.byType(TextField).last, 'flyctl deploy');
      await tester.tap(find.text('Salva'));
      await tester.pump();
      expect(saved, 1);
    });

    testWidgets('is called by a skill deleted', (tester) async {
      File('${project.path}/.brainiac/skills/deploy.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      await pumpPanel(tester);
      await tester.tap(findTooltip('Elimina'));
      await tester.pump();
      expect(saved, 1);
    });

    testWidgets('is called when a proposed skill is accepted', (tester) async {
      const ProjectProposalsService().save(
        project.path,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.skill,
          skill: 'Release Notes',
          origin: ProposalOrigin.research,
          createdAt: DateTime(2026, 10, 3),
          baseContent: '',
          content: 'Scrivi le note',
          rationale: 'Perché sì',
          sourceIds: const [],
        ),
      );
      await pumpPanel(tester);
      await tester.pump();
      expect(saved, 0);
      await tester.tap(find.byKey(const Key('proposal-review')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal-accept')));
      await tester.pumpAndSettle();
      expect(saved, 1);
    });
  });

  group('proposals', () {
    void propose(String skill, String content, {String id = 'prop-1'}) {
      const ProjectProposalsService().save(
        project.path,
        ContextProposal(
          id: id,
          field: ContextField.skill,
          skill: skill,
          origin: ProposalOrigin.research,
          createdAt: DateTime(2026, 10, 3),
          baseContent: '',
          content: content,
          rationale: 'Perché sì',
          sourceIds: const [],
        ),
      );
    }

    File skillFile(String name) =>
        File('${project.path}/.brainiac/skills/$name.md');

    void seedSkill(String name, String content) => skillFile(name)
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    testWidgets('a skill with a proposal wears a ✦ that opens the review', (
      tester,
    ) async {
      seedSkill('deploy', 'flyctl deploy');
      seedSkill('lint', 'dart analyze');
      propose('deploy', 'flyctl deploy --remote-only');
      await pump(tester);

      expect(find.byKey(const Key('skill-proposal-deploy')), findsOneWidget);
      expect(find.byKey(const Key('skill-proposal-lint')), findsNothing);
      expect(find.textContaining('Nuova skill proposta'), findsNothing);

      await tester.tap(find.byKey(const Key('skill-proposal-deploy')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal-accept')));
      await tester.pumpAndSettle();

      expect(
        skillFile('deploy').readAsStringSync(),
        'flyctl deploy --remote-only',
      );
      expect(find.byKey(const Key('skill-proposal-deploy')), findsNothing);
      expect(find.text('deploy'), findsOneWidget);
    });

    testWidgets('a proposal for a skill that does not exist yet is a banner '
        'on top; accepting creates it', (tester) async {
      seedSkill('lint', 'dart analyze');
      propose('Release Notes', 'Scrivi le note');
      await pump(tester);

      expect(
        find.textContaining('Nuova skill proposta: Release Notes'),
        findsOneWidget,
      );
      expect(find.byIcon(AppIcons.propose), findsOneWidget);
      expect(find.text('release-notes'), findsNothing);

      await tester.tap(find.byKey(const Key('proposal-review')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal-accept')));
      await tester.pumpAndSettle();

      expect(skillFile('release-notes').readAsStringSync(), 'Scrivi le note');
      expect(find.text('release-notes'), findsOneWidget);
      expect(find.textContaining('Nuova skill proposta'), findsNothing);
    });

    testWidgets('proposals the agent files during a chat run show when the '
        'run ends: the banner of a new skill and the ✦ of an existing one', (
      tester,
    ) async {
      seedSkill('deploy', 'flyctl deploy');
      final container = await pump(tester);
      container.read(chatTasksInFlightProvider.notifier).state = 1;
      await tester.pump();
      propose('Release Notes', 'Scrivi le note', id: 'prop-1');
      propose('deploy', 'flyctl deploy --remote-only', id: 'prop-2');
      await tester.pump();
      expect(find.textContaining('Nuova skill proposta'), findsNothing);
      expect(find.byKey(const Key('skill-proposal-deploy')), findsNothing);

      container.read(chatTasksInFlightProvider.notifier).state = 0;
      await tester.pump();

      expect(
        find.textContaining('Nuova skill proposta: Release Notes'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('skill-proposal-deploy')), findsOneWidget);
    });

    testWidgets('discarding a new skill proposal removes the banner and '
        'writes nothing', (tester) async {
      propose('Release Notes', 'Scrivi le note');
      await pump(tester);

      await tester.tap(find.byKey(const Key('proposal-review')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal-discard')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Nuova skill proposta'), findsNothing);
      expect(skillFile('release-notes').existsSync(), isFalse);
      expect(find.textContaining('Nessuna skill ancora'), findsOneWidget);
    });

    testWidgets('one banner per new skill, however many proposals it has', (
      tester,
    ) async {
      propose('uno', 'a', id: 'prop-1');
      propose('uno', 'b', id: 'prop-2');
      propose('due', 'c', id: 'prop-3');
      await pump(tester);

      expect(find.textContaining('Nuova skill proposta: uno'), findsOneWidget);
      expect(find.textContaining('Nuova skill proposta: due'), findsOneWidget);
      expect(find.textContaining('+1 altre'), findsOneWidget);
    });
  });

  group('research', () {
    File skillFile(String name) =>
        File('${project.path}/.brainiac/skills/$name.md');

    void seedSkill(String name, String content) => skillFile(name)
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    testWidgets('every skill has its own «Approfondisci»', (tester) async {
      seedSkill('deploy', 'flyctl deploy');
      seedSkill('lint', 'dart analyze');
      await pump(tester, overrides: [fakeResearch()]);
      expect(find.byKey(const Key('research-skill-deploy')), findsOneWidget);
      expect(find.byKey(const Key('research-skill-lint')), findsOneWidget);
      expect(findTooltip('Approfondisci'), findsNWidgets(2));
    });

    testWidgets('a research on a skill ends with a ✦ on that skill', (
      tester,
    ) async {
      seedSkill('deploy', 'flyctl deploy');
      seedSkill('lint', 'dart analyze');
      await pump(
        tester,
        overrides: [fakeResearch(content: 'flyctl deploy -a')],
      );
      expect(find.byKey(const Key('skill-proposal-deploy')), findsNothing);

      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('research-skill-deploy')),
          matching: find.byType(IconButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Approfondisci Skill · deploy'), findsOneWidget);
      await tester.tap(find.byKey(const Key('research-start')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(find.text('Proposta pronta: 1 fonte'), findsOneWidget);
      expect(find.byKey(const Key('skill-proposal-deploy')), findsOneWidget);
      expect(find.byKey(const Key('skill-proposal-lint')), findsNothing);
      expect(skillFile('deploy').readAsStringSync(), 'flyctl deploy');

      await tester.tap(find.byKey(const Key('research-dismiss')));
      await tester.pump();
      expect(find.text('Proposta pronta: 1 fonte'), findsNothing);
    });

    testWidgets('the editor asks for a name before it can research', (
      tester,
    ) async {
      await pump(tester, overrides: [fakeResearch()]);
      await tester.tap(find.text('Nuova skill'));
      await tester.pump();

      GlassButton button() =>
          tester.widget<GlassButton>(find.byKey(const Key('research-open')));
      expect(button().onPressed, isNull);
      expect(
        findTooltip('Dai un nome alla skill per approfondirla'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField).first, '###');
      await tester.pump();
      expect(button().onPressed, isNull, reason: 'no letters or numbers');

      await tester.enterText(find.byType(TextField).first, 'Release Notes');
      await tester.pump();
      expect(button().onPressed, isNotNull);
    });

    testWidgets('researching a skill that does not exist yet ends with a '
        'banner for it', (tester) async {
      seedSkill('lint', 'dart analyze');
      await pump(tester, overrides: [fakeResearch(content: 'Scrivi le note')]);
      await tester.tap(find.text('Nuova skill'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'Release Notes');
      await tester.pump();

      await tester.tap(find.byKey(const Key('research-open')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('research-focus')),
        'changelog',
      );
      await tester.tap(find.byKey(const Key('research-start')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      // The editor is still open: the line is on top of it.
      expect(find.text('Proposta pronta: 1 fonte'), findsOneWidget);
      expect(find.textContaining('Nuova skill proposta'), findsNothing);

      await tester.tap(find.text('Annulla'));
      await tester.pump();
      expect(
        find.textContaining('Nuova skill proposta: Release Notes'),
        findsOneWidget,
      );
      expect(skillFile('release-notes').existsSync(), isFalse);
    });

    testWidgets('while a skill is researched the line has a stop, and the '
        'skills cannot start another', (tester) async {
      seedSkill('deploy', 'flyctl deploy');
      seedSkill('lint', 'dart analyze');
      final container = await pump(tester, overrides: [stuckResearch()]);
      container
          .read(researchControllerProvider.notifier)
          .start(
            ResearchRequest(
              projectPath: project.path,
              field: ContextField.skill,
              skill: 'deploy',
            ),
          );
      await tester.pump();

      expect(find.text('Domande'), findsOneWidget);
      for (final name in ['deploy', 'lint']) {
        expect(
          tester
              .widget<IconButton>(
                find.descendant(
                  of: find.byKey(Key('research-skill-$name')),
                  matching: find.byType(IconButton),
                ),
              )
              .onPressed,
          isNull,
        );
      }

      await tester.tap(find.byKey(const Key('research-cancel')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Ricerca annullata'), findsOneWidget);
    });
  });

  group('the dirty notifier, for the screen', () {
    late ValueNotifier<bool> dirty;
    late List<bool> seen;
    setUp(() {
      dirty = ValueNotifier(false);
      seen = [];
      dirty.addListener(() => seen.add(dirty.value));
    });
    tearDown(() => dirty.dispose());

    Future<void> mount(WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ProjectSkillsPanel(projectPath: project.path, dirty: dirty),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('a list has nothing unsaved; a blank editor opened and left '
        'alone has nothing either', (tester) async {
      await mount(tester);
      expect(dirty.value, isFalse);
      await tester.tap(find.text('Nuova skill'));
      await tester.pump();
      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      expect(dirty.value, isFalse);
      expect(seen, isEmpty);
    });

    testWidgets('typing in the editor flips it once; saving flips it back', (
      tester,
    ) async {
      await mount(tester);
      await tester.tap(find.text('Nuova skill'));
      await tester.pump();

      await tester.enterText(find.byType(TextField).first, 'De');
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'Deploy Fly');
      await tester.pump();
      expect(seen, [true], reason: 'told once, not on every keystroke');

      await tester.enterText(find.byType(TextField).last, 'flyctl deploy');
      await tester.pump();
      await tester.tap(find.text('Salva'));
      await tester.pump();
      expect(seen, [true, false]);
      expect(
        File('${project.path}/.brainiac/skills/deploy-fly.md').existsSync(),
        isTrue,
      );
    });

    testWidgets('«Annulla» out of an edited editor is clean again', (
      tester,
    ) async {
      await mount(tester);
      await tester.tap(find.text('Nuova skill'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'x');
      await tester.pump();
      expect(dirty.value, isTrue);

      await tester.tap(find.text('Annulla'));
      await tester.pump();
      expect(dirty.value, isFalse);
    });

    testWidgets('is told in the keystroke itself, and opening a skill that '
        'exists does not flicker it', (tester) async {
      File('${project.path}/.brainiac/skills/deploy.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('flyctl deploy');
      await mount(tester);

      await tester.tap(findTooltip('Modifica'));
      await tester.pump();
      expect(seen, isEmpty, reason: 'the editor opened on what is saved');

      await tester.enterText(find.byType(TextField).first, 'deploy2');
      expect(dirty.value, isTrue, reason: 'no pump between');

      await tester.pump();
      await tester.tap(find.text('Salva'));
      expect(dirty.value, isFalse, reason: 'the save closes the editor');
      expect(seen, [true, false]);
    });
  });
}
