import 'dart:io';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTasksInFlightProvider;
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_description_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/research_button.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_description_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'research_panel_harness.dart';

void main() {
  late Directory proj;
  setUp(() => proj = Directory.systemTemp.createTempSync('descpanel'));
  tearDown(() => proj.deleteSync(recursive: true));

  Widget host({List<Override> overrides = const []}) => ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      home: Scaffold(
        body: ProjectDescriptionPanel(
          initialView: DescriptionView.text,
          projectPath: proj.path,
        ),
      ),
    ),
  );

  testWidgets('a manifest description shows the badge and its text', (t) async {
    File(
      '${proj.path}/pubspec.yaml',
    ).writeAsStringSync('name: app\ndescription: A rainbow demo\n');
    await t.pumpWidget(host());

    expect(find.text('Descrizione del progetto'), findsOneWidget);
    expect(find.text('da pubspec.yaml / package.json'), findsOneWidget);
    expect(find.text('A rainbow demo'), findsOneWidget);
  });

  group('the research button in a narrow window', () {
    Future<void> pumpAt(
      WidgetTester t,
      double width, {
      double textScale = 1,
    }) async {
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  height: 600,
                  child: ProjectDescriptionPanel(
                    initialView: DescriptionView.text,
                    projectPath: proj.path,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    /// The header's width inside its margins.
    double rowWidth(double panel) => panel - 32;

    testWidgets('at 240 px it has a line of its own under the title, label '
        'and all, and the badge still has some room beside it', (t) async {
      File(
        '${proj.path}/pubspec.yaml',
      ).writeAsStringSync('name: app\ndescription: A rainbow demo\n');
      await pumpAt(t, 240);
      expect(t.takeException(), isNull);
      final button = find.byType(ResearchButton);
      expect(
        t.getTopLeft(button).dy,
        greaterThan(t.getBottomLeft(find.text('Descrizione del progetto')).dy),
      );
      expect(
        t.getSize(find.text('da pubspec.yaml / package.json')).width,
        greaterThan(0),
      );
    });

    testWidgets('in a wide window it keeps its label', (t) async {
      await pumpAt(t, 480);
      expect(
        find.descendant(
          of: find.byType(ResearchButton),
          matching: find.text('Approfondisci'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('nothing overflows from 240 to 480 px, with and without the '
        'manifest badge', (t) async {
      for (final badge in [false, true]) {
        final pubspec = File('${proj.path}/pubspec.yaml');
        if (badge) {
          pubspec.writeAsStringSync('name: app\ndescription: A rainbow demo\n');
        } else if (pubspec.existsSync()) {
          pubspec.deleteSync();
        }
        for (var width = 240.0; width <= 480; width += 10) {
          await pumpAt(t, width);
          expect(t.takeException(), isNull, reason: 'badge $badge at $width');
          expect(
            t.getSize(find.byType(ResearchButton)).width,
            lessThanOrEqualTo(rowWidth(width)),
            reason: 'badge $badge at $width',
          );
        }
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('with a larger text the label gives way sooner, and still '
        'nothing overflows', (t) async {
      for (var width = 240.0; width <= 480; width += 20) {
        await pumpAt(t, width, textScale: 1.5);
        expect(t.takeException(), isNull, reason: 'at $width');
        expect(
          t.getSize(find.byType(ResearchButton)).width,
          lessThanOrEqualTo(rowWidth(width)),
          reason: 'at $width',
        );
      }
    });
  });

  testWidgets('wears the shared chrome: a Lucide icon in the header, the hint '
      'and the research button beside the title', (t) async {
    await t.pumpWidget(host());

    final header = find.byKey(const ValueKey('panel-header'));
    expect(
      find.descendant(of: header, matching: find.byIcon(AppIcons.fileText)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: header,
        matching: find.text(
          'Entra in ogni chat e run del progetto. '
          'Salvata in .brainiac/description.md.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.byType(ResearchButton)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('panel-save')), findsOneWidget);
  });

  group('«Salva» follows the text, not the caret', () {
    Future<void> ctrlS(WidgetTester t) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyS);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
    }

    bool canSave(WidgetTester t) =>
        t
            .widget<FilledButton>(find.byKey(const ValueKey('panel-save')))
            .onPressed !=
        null;

    testWidgets('tapping into the field leaves Salva off and Ctrl+S inert; '
        'typing turns it on; typing it back turns it off', (t) async {
      await t.pumpWidget(host());
      final file = File('${proj.path}/.brainiac/description.md');

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(canSave(t), isFalse, reason: 'focus and caret are not edits');
      await ctrlS(t);
      expect(file.existsSync(), isFalse);

      await t.enterText(find.byType(TextField), 'Gestionale');
      await t.pump();
      expect(canSave(t), isTrue);

      await t.enterText(find.byType(TextField), '');
      await t.pump();
      expect(canSave(t), isFalse, reason: 'typed and put back: the same text');
    });

    testWidgets('a description from the manifest is clean until it is '
        'edited', (t) async {
      File(
        '${proj.path}/pubspec.yaml',
      ).writeAsStringSync('name: app\ndescription: A rainbow demo\n');
      await t.pumpWidget(host());

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(canSave(t), isFalse);
      expect(find.text('da pubspec.yaml / package.json'), findsOneWidget);
    });

    testWidgets('Ctrl+S saves the edit; afterwards a tap into the field keeps '
        '«Salvato» and the shortcut inert', (t) async {
      await t.pumpWidget(host());
      final file = File('${proj.path}/.brainiac/description.md');

      await t.enterText(find.byType(TextField), 'Gestionale per palestre');
      await t.pump();
      await ctrlS(t);
      expect(file.readAsStringSync(), 'Gestionale per palestre');
      expect(find.text('Salvato'), findsOneWidget);

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(find.text('Salvato'), findsOneWidget);
      expect(canSave(t), isFalse);
      file.deleteSync();
      await ctrlS(t);
      expect(file.existsSync(), isFalse);
    });

    testWidgets('a failed save keeps the edit to save, and a tap does not '
        'undo that', (t) async {
      File('${proj.path}/.brainiac').writeAsStringSync('in the way');
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), 'x');
      await t.pump();
      await ctrlS(t);
      expect(
        find.textContaining('Non sono riuscito a scrivere'),
        findsOneWidget,
      );

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(canSave(t), isTrue);
    });
  });

  testWidgets('a template pubspec description is no description: no badge, '
      'empty field', (t) async {
    File(
      '${proj.path}/pubspec.yaml',
    ).writeAsStringSync('name: app\ndescription: A new Flutter project.\n');
    await t.pumpWidget(host());

    expect(find.text('da pubspec.yaml / package.json'), findsNothing);
    expect(find.text('A new Flutter project.'), findsNothing);
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
  });

  testWidgets('an empty project has no badge and a disabled Salva', (t) async {
    await t.pumpWidget(host());

    expect(find.text('da pubspec.yaml / package.json'), findsNothing);
    final save = t.widget<FilledButton>(find.byType(FilledButton));
    expect(save.onPressed, isNull, reason: 'nothing edited yet');
  });

  testWidgets('editing then Salva writes the file and drops the badge', (
    t,
  ) async {
    File(
      '${proj.path}/pubspec.yaml',
    ).writeAsStringSync('name: app\ndescription: A rainbow demo\n');
    await t.pumpWidget(host());
    expect(find.text('da pubspec.yaml / package.json'), findsOneWidget);

    await t.enterText(find.byType(TextField), 'Gestionale per palestre');
    await t.pump();

    final save = find.widgetWithText(FilledButton, 'Salva');
    expect(t.widget<FilledButton>(save).onPressed, isNotNull);
    await t.tap(save);
    await t.pump();

    expect(
      File('${proj.path}/.brainiac/description.md').readAsStringSync(),
      'Gestionale per palestre',
    );
    expect(find.text('da pubspec.yaml / package.json'), findsNothing);
    expect(find.text('Salvato'), findsOneWidget);
  });

  testWidgets('onSaved fires after a save that reached the disk, not after '
      'a failed one', (t) async {
    var saved = 0;
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ProjectDescriptionPanel(
              initialView: DescriptionView.text,
              projectPath: proj.path,
              onSaved: () => saved++,
            ),
          ),
        ),
      ),
    );
    await t.enterText(find.byType(TextField), 'uno');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Salva'));
    await t.pump();
    expect(saved, 1);

    // Now break the directory and fail the next save.
    Directory('${proj.path}/.brainiac').deleteSync(recursive: true);
    File('${proj.path}/.brainiac').writeAsStringSync('in the way');
    await t.enterText(find.byType(TextField), 'due');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Salva'));
    await t.pump();
    expect(saved, 1);
  });

  testWidgets('the field is capped at the service limit', (t) async {
    await t.pumpWidget(host());
    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.maxLength, 1200);
  });

  testWidgets('a failed write says so and keeps Salva enabled', (t) async {
    // A FILE where the .brainiac directory should be: the write fails.
    File('${proj.path}/.brainiac').writeAsStringSync('in the way');
    await t.pumpWidget(host());

    await t.enterText(find.byType(TextField), 'x');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Salva'));
    await t.pump();

    expect(
      find.text('Non sono riuscito a scrivere .brainiac/description.md'),
      findsOneWidget,
    );
    expect(find.text('Salvato'), findsNothing);
    expect(
      t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets('a proposal the agent files during a chat run shows when the '
      'run ends', (t) async {
    await t.pumpWidget(host());
    final c = ProviderScope.containerOf(
      t.element(find.byType(ProjectDescriptionPanel)),
    );
    c.read(chatTasksInFlightProvider.notifier).state = 1;
    await t.pump();
    const ProjectProposalsService().save(
      proj.path,
      ContextProposal(
        id: 'prop-1',
        field: ContextField.description,
        origin: ProposalOrigin.agent,
        createdAt: DateTime(2026, 10, 18),
        baseContent: '',
        content: 'Gestionale per palestre',
        rationale: 'Emerso dal lavoro',
        sourceIds: const [],
      ),
    );
    await t.pump();

    c.read(chatTasksInFlightProvider.notifier).state = 0;
    await t.pump();

    expect(find.byKey(const Key('proposal-review')), findsOneWidget);
  });

  group('proposals', () {
    void propose({String content = 'Gestionale per palestre'}) {
      const ProjectProposalsService().save(
        proj.path,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.description,
          origin: ProposalOrigin.research,
          createdAt: DateTime(2026, 10, 3),
          baseContent: 'A rainbow demo',
          content: content,
          rationale: 'Dice cosa fa il progetto',
          sourceIds: const [],
        ),
      );
    }

    File proposalFile() => File('${proj.path}/.brainiac/proposals/prop-1.json');

    Future<void> review(WidgetTester t, String button) async {
      await t.tap(find.byKey(const Key('proposal-review')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key(button)));
      await t.pumpAndSettle();
    }

    void manifest() => File(
      '${proj.path}/pubspec.yaml',
    ).writeAsStringSync('name: app\ndescription: A rainbow demo\n');

    testWidgets('accepting shows the description in the editor, drops the '
        'manifest badge and tells onSaved', (t) async {
      manifest();
      propose();
      var saved = 0;
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ProjectDescriptionPanel(
                initialView: DescriptionView.text,
                projectPath: proj.path,
                onSaved: () => saved++,
              ),
            ),
          ),
        ),
      );
      expect(find.textContaining('Proposta'), findsOneWidget);

      await review(t, 'proposal-accept');

      expect(find.text('Gestionale per palestre'), findsOneWidget);
      expect(find.text('da pubspec.yaml / package.json'), findsNothing);
      expect(
        File('${proj.path}/.brainiac/description.md').readAsStringSync(),
        'Gestionale per palestre',
      );
      expect(proposalFile().existsSync(), isFalse);
      expect(saved, 1);
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    });

    testWidgets('discarding changes nothing in the editor and tells nobody', (
      t,
    ) async {
      manifest();
      propose();
      var saved = 0;
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ProjectDescriptionPanel(
                initialView: DescriptionView.text,
                projectPath: proj.path,
                onSaved: () => saved++,
              ),
            ),
          ),
        ),
      );
      await t.enterText(find.byType(TextField), 'La mia bozza');
      await t.pump();

      await review(t, 'proposal-discard');

      expect(proposalFile().existsSync(), isFalse);
      expect(find.text('La mia bozza'), findsOneWidget);
      expect(find.text('da pubspec.yaml / package.json'), findsOneWidget);
      expect(saved, 0);
    });

    const draftKept = Key('proposal-draft-kept');

    Future<int> pumpWithOnSaved(WidgetTester t, List<int> saved) async {
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ProjectDescriptionPanel(
                initialView: DescriptionView.text,
                projectPath: proj.path,
                onSaved: () => saved.add(1),
              ),
            ),
          ),
        ),
      );
      return 0;
    }

    testWidgets('accepting keeps the text the user was typing, says the file '
        'moved on, and tells onSaved', (t) async {
      manifest();
      propose();
      final saved = <int>[];
      await pumpWithOnSaved(t, saved);
      await t.enterText(find.byType(TextField), 'La mia bozza');
      await t.pump();

      await review(t, 'proposal-accept');

      expect(find.text('La mia bozza'), findsOneWidget, reason: 'the draft');
      expect(find.byKey(draftKept), findsOneWidget);
      expect(
        find.text(
          "Il file è stato aggiornato con la proposta: le tue modifiche non "
          "salvate sono ancora nell'editor",
        ),
        findsOneWidget,
      );
      expect(
        File('${proj.path}/.brainiac/description.md').readAsStringSync(),
        'Gestionale per palestre',
      );
      expect(find.text('da pubspec.yaml / package.json'), findsNothing);
      expect(saved, hasLength(1), reason: 'the description changed on disk');
      final save = find.widgetWithText(FilledButton, 'Salva');
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);

      await t.tap(save);
      await t.pump();
      expect(
        File('${proj.path}/.brainiac/description.md').readAsStringSync(),
        'La mia bozza',
      );
      expect(find.byKey(draftKept), findsNothing);
    });

    testWidgets('the kept-draft notice goes once the editor says what the '
        'file says', (t) async {
      manifest();
      propose();
      await pumpWithOnSaved(t, []);
      await t.enterText(find.byType(TextField), 'La mia bozza');
      await t.pump();
      await review(t, 'proposal-accept');
      expect(find.byKey(draftKept), findsOneWidget);

      await t.enterText(find.byType(TextField), 'Gestionale per palestre');
      await t.pump();
      expect(find.byKey(draftKept), findsNothing);
      // A new edit is one against the file as it is: no notice.
      await t.enterText(find.byType(TextField), 'Un\'altra bozza');
      await t.pump();
      expect(find.byKey(draftKept), findsNothing);
    });

    testWidgets('Modifica over unsaved text asks first: Annulla keeps the '
        'draft, Sostituisci replaces it', (t) async {
      propose();
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), 'La mia bozza');
      await t.pump();

      await review(t, 'proposal-edit');
      expect(
        find.text('Sostituire il testo non salvato con la proposta?'),
        findsOneWidget,
      );
      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();
      expect(find.text('La mia bozza'), findsOneWidget);
      expect(find.text('Gestionale per palestre'), findsNothing);

      await review(t, 'proposal-edit');
      await t.tap(find.text('Sostituisci'));
      await t.pumpAndSettle();
      expect(find.text('Gestionale per palestre'), findsOneWidget);
      expect(find.text('La mia bozza'), findsNothing);
    });

    testWidgets('accepting a description over the cap writes it cut; '
        'Modifica puts the cut text in the editor', (t) async {
      final cap = ProjectDescriptionService.maxChars;
      propose(content: 'z' * (cap + 80));
      await t.pumpWidget(host());

      await review(t, 'proposal-edit');
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'z' * cap,
      );

      // And the plain accept, from a fresh proposal.
      File('${proj.path}/.brainiac/proposals/prop-1.json').deleteSync();
      propose(content: 'z' * (cap + 80));
      await t.pumpWidget(Container());
      await t.pumpWidget(host());
      await review(t, 'proposal-accept');
      expect(
        File('${proj.path}/.brainiac/description.md').readAsStringSync(),
        'z' * cap,
      );
    });

    testWidgets('Modifica puts the text in the editor; saving it settles '
        'the proposal', (t) async {
      propose();
      await t.pumpWidget(host());

      await review(t, 'proposal-edit');
      expect(find.text('Gestionale per palestre'), findsOneWidget);
      expect(proposalFile().existsSync(), isTrue);
      final save = find.widgetWithText(FilledButton, 'Salva');
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);

      await t.tap(save);
      await t.pumpAndSettle();

      expect(
        File('${proj.path}/.brainiac/description.md').readAsStringSync(),
        'Gestionale per palestre',
      );
      expect(proposalFile().existsSync(), isFalse);
      expect(find.byKey(const Key('proposal-review')), findsNothing);
    });
  });

  group('research', () {
    File description() => File('${proj.path}/.brainiac/description.md');

    void start(WidgetTester t) => containerOf(t, ProjectDescriptionPanel)
        .read(researchControllerProvider.notifier)
        .start(
          ResearchRequest(
            projectPath: proj.path,
            field: ContextField.description,
          ),
        );

    testWidgets('«Approfondisci» sits in the header', (t) async {
      await t.pumpWidget(host(overrides: [fakeResearch()]));
      expect(find.byKey(const Key('research-open')), findsOneWidget);
      expect(find.text('Approfondisci'), findsOneWidget);
    });

    testWidgets('a research that ends shows its proposal and its outcome', (
      t,
    ) async {
      await t.pumpWidget(
        host(overrides: [fakeResearch(content: 'Gestionale per palestre')]),
      );
      expect(find.byKey(const Key('proposal-review')), findsNothing);

      start(t);
      await t.pump();
      await t.pump();

      expect(find.text('Proposta pronta: 1 fonte'), findsOneWidget);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
      expect(description().existsSync(), isFalse, reason: 'nothing written');

      await t.tap(find.byKey(const Key('research-dismiss')));
      await t.pump();
      expect(find.text('Proposta pronta: 1 fonte'), findsNothing);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('a research ending leaves the unsaved text alone', (t) async {
      await t.pumpWidget(
        host(overrides: [fakeResearch(content: 'Gestionale per palestre')]),
      );
      await t.enterText(find.byType(TextField), 'La mia bozza');
      await t.pump();

      start(t);
      await t.pump();
      await t.pump();

      expect(find.text('La mia bozza'), findsOneWidget);
      expect(find.byKey(const Key('proposal-draft-kept')), findsNothing);
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
        reason: 'the typed text is still unsaved',
      );
    });

    testWidgets('accepting a proposal whose review was open while a research '
        'ended still brings it into the editor', (t) async {
      const ProjectProposalsService().save(
        proj.path,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.description,
          origin: ProposalOrigin.research,
          createdAt: DateTime(2026, 10, 3),
          baseContent: '',
          content: 'Gestionale per palestre',
          rationale: 'Dice cosa fa il progetto',
          sourceIds: const [],
        ),
      );
      await t.pumpWidget(
        host(overrides: [fakeResearch(content: 'Un altro testo')]),
      );
      await t.tap(find.byKey(const Key('proposal-review')));
      await t.pumpAndSettle();

      // The research ends behind the open review.
      start(t);
      await t.pump();
      await t.pump();
      expect(
        containerOf(
          t,
          ProjectDescriptionPanel,
        ).read(researchControllerProvider).generation,
        1,
      );

      await t.tap(find.byKey(const Key('proposal-accept')));
      await t.pumpAndSettle();

      expect(description().readAsStringSync(), 'Gestionale per palestre');
      expect(
        find.text('Gestionale per palestre'),
        findsOneWidget,
        reason: 'the editor',
      );
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
        reason: 'nothing left to save',
      );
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

    Future<void> mount(WidgetTester t) => t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ProjectDescriptionPanel(
              initialView: DescriptionView.text,
              projectPath: proj.path,
              dirty: dirty,
            ),
          ),
        ),
      ),
    );

    testWidgets('flips on the first edit, once per change, and back on the '
        'save; focus alone does not move it', (t) async {
      await mount(t);
      expect(dirty.value, isFalse);

      await t.tap(find.byType(TextField));
      await t.pump();
      expect(seen, isEmpty, reason: 'focus and caret are not edits');

      await t.enterText(find.byType(TextField), 'Ge');
      await t.pump();
      await t.enterText(find.byType(TextField), 'Gestionale');
      await t.pump();
      expect(seen, [true], reason: 'told once, not on every keystroke');

      await t.tap(find.byKey(const ValueKey('panel-save')));
      await t.pump();
      expect(seen, [true, false]);
      expect(
        File('${proj.path}/.brainiac/description.md').existsSync(),
        isTrue,
      );
    });

    testWidgets('typed and put back is clean again', (t) async {
      await mount(t);
      await t.enterText(find.byType(TextField), 'x');
      await t.pump();
      expect(dirty.value, isTrue);
      await t.enterText(find.byType(TextField), '');
      await t.pump();
      expect(dirty.value, isFalse);
    });

    testWidgets('a failed write leaves it on: the edit never reached the '
        'disk', (t) async {
      File('${proj.path}/.brainiac').writeAsStringSync('in the way');
      await mount(t);
      await t.enterText(find.byType(TextField), 'x');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('panel-save')));
      await t.pump();
      expect(
        find.textContaining('Non sono riuscito a scrivere'),
        findsOneWidget,
      );
      expect(dirty.value, isTrue);
      expect(seen, [true]);
    });

    testWidgets('a panel with no notifier works as before', (t) async {
      await t.pumpWidget(host());
      await t.enterText(find.byType(TextField), 'x');
      await t.pump();
      expect(find.byKey(const ValueKey('panel-save')), findsOneWidget);
    });

    testWidgets('is told in the edit itself: no frame between the keystroke '
        'and the close, nor between the save and the next close', (t) async {
      await mount(t);
      await t.enterText(find.byType(TextField), 'x');
      expect(dirty.value, isTrue);

      await t.pump();
      await t.tap(find.byKey(const ValueKey('panel-save')));
      expect(dirty.value, isFalse);
    });
  });
}
