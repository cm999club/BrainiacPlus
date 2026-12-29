import 'dart:io';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_memory_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;
  setUp(() => project = Directory.systemTemp.createTempSync('memory_panel'));
  tearDown(() => project.deleteSync(recursive: true));

  testWidgets('typing and Salva writes .brainiac/memory.md', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectMemoryPanel(
            initialView: MemoryView.text,
            projectPath: project.path,
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'il DB è sqlite');
    await tester.pump();
    await tester.tap(find.text('Salva'));
    await tester.pump();

    final file = File('${project.path}/.brainiac/memory.md');
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), 'il DB è sqlite');
    expect(find.text('Salvato'), findsOneWidget);
  });

  testWidgets('existing memory is loaded into the editor', (tester) async {
    File('${project.path}/.brainiac/memory.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('- [2026-08-25] nota esistente');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectMemoryPanel(
            initialView: MemoryView.text,
            projectPath: project.path,
          ),
        ),
      ),
    );
    expect(find.textContaining('nota esistente'), findsOneWidget);
  });

  Widget host(String path) => MaterialApp(
    home: Scaffold(
      body: ProjectMemoryPanel(initialView: MemoryView.text, projectPath: path),
    ),
  );

  testWidgets('wears the shared chrome: a Lucide icon and the hint in the '
      'header, «Salva» off until something is typed', (tester) async {
    await tester.pumpWidget(host(project.path));

    final header = find.byKey(const ValueKey('panel-header'));
    expect(
      find.descendant(of: header, matching: find.byIcon(AppIcons.brain)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: header,
        matching: find.textContaining('Salvata in .brainiac/memory.md.'),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('panel-save')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('a failed write names the file and keeps Salva enabled', (
    tester,
  ) async {
    // A FILE where the .brainiac directory should be: the write fails.
    File('${project.path}/.brainiac').writeAsStringSync('in the way');
    await tester.pumpWidget(host(project.path));

    await tester.enterText(find.byType(TextField), 'x');
    await tester.pump();
    await tester.tap(find.text('Salva'));
    await tester.pump();

    expect(
      find.text('Non sono riuscito a scrivere .brainiac/memory.md'),
      findsOneWidget,
    );
    expect(find.text('Salvato'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('panel-save')))
          .onPressed,
      isNotNull,
    );
  });

  group('«Salva» follows the text, not the caret', () {
    Future<void> ctrlS(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    bool canSave(WidgetTester tester) =>
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('panel-save')))
            .onPressed !=
        null;

    testWidgets('tapping into the field leaves Salva off and Ctrl+S inert; '
        'typing turns it on; typing it back turns it off', (tester) async {
      await tester.pumpWidget(host(project.path));
      final file = File('${project.path}/.brainiac/memory.md');

      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(canSave(tester), isFalse, reason: 'focus and caret are not edits');
      await ctrlS(tester);
      expect(file.existsSync(), isFalse);

      await tester.enterText(find.byType(TextField), 'il DB è sqlite');
      await tester.pump();
      expect(canSave(tester), isTrue);

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      expect(
        canSave(tester),
        isFalse,
        reason: 'typed and put back: the same text',
      );
    });

    testWidgets('an existing memory is clean until it is edited', (
      tester,
    ) async {
      File('${project.path}/.brainiac/memory.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('- [2026-08-25] nota esistente');
      await tester.pumpWidget(host(project.path));

      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(canSave(tester), isFalse);
    });

    testWidgets('Ctrl+S saves the edit; afterwards a tap into the field keeps '
        '«Salvato» and the shortcut inert', (tester) async {
      await tester.pumpWidget(host(project.path));
      final file = File('${project.path}/.brainiac/memory.md');

      await tester.enterText(find.byType(TextField), 'il DB è sqlite');
      await tester.pump();
      await ctrlS(tester);
      expect(file.readAsStringSync(), 'il DB è sqlite');
      expect(find.text('Salvato'), findsOneWidget);

      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(find.text('Salvato'), findsOneWidget);
      expect(canSave(tester), isFalse);
      file.deleteSync();
      await ctrlS(tester);
      expect(file.existsSync(), isFalse);
    });

    testWidgets('a failed save keeps the edit to save, and a tap does not '
        'undo that', (tester) async {
      File('${project.path}/.brainiac').writeAsStringSync('in the way');
      await tester.pumpWidget(host(project.path));
      await tester.enterText(find.byType(TextField), 'x');
      await tester.pump();
      await ctrlS(tester);
      expect(
        find.textContaining('Non sono riuscito a scrivere'),
        findsOneWidget,
      );

      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(canSave(tester), isTrue);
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

    Future<void> mount(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectMemoryPanel(
            initialView: MemoryView.text,
            projectPath: project.path,
            dirty: dirty,
          ),
        ),
      ),
    );

    testWidgets('flips on the first edit, once per change, and back on the '
        'save; focus alone does not move it', (tester) async {
      await mount(tester);
      expect(dirty.value, isFalse);

      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(seen, isEmpty, reason: 'focus and caret are not edits');

      await tester.enterText(find.byType(TextField), 'il');
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'il DB è sqlite');
      await tester.pump();
      expect(seen, [true], reason: 'told once, not on every keystroke');

      await tester.tap(find.byKey(const ValueKey('panel-save')));
      await tester.pump();
      expect(seen, [true, false]);
    });

    testWidgets('a failed write leaves it on', (tester) async {
      File('${project.path}/.brainiac').writeAsStringSync('in the way');
      await mount(tester);
      await tester.enterText(find.byType(TextField), 'x');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('panel-save')));
      await tester.pump();
      expect(dirty.value, isTrue);
      expect(seen, [true]);
    });

    testWidgets('is told in the edit itself: no frame between the keystroke '
        'and the close, nor between the save and the next close', (
      tester,
    ) async {
      await mount(tester);
      await tester.enterText(find.byType(TextField), 'x');
      expect(dirty.value, isTrue);

      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('panel-save')));
      expect(dirty.value, isFalse);
    });
  });

  group('tidying the memory', () {
    testWidgets('the tidy button shows only when someone can run it', (
      tester,
    ) async {
      await tester.pumpWidget(host(project.path));
      expect(find.text('Riordina con un agente'), findsNothing);

      var asked = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProjectMemoryPanel(
              initialView: MemoryView.text,
              projectPath: project.path,
              onTidy: () async => asked++,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Riordina con un agente'));
      await tester.pump();
      expect(asked, 1);
      expect(find.textContaining('rilegge la memoria'), findsOneWidget);
    });

    testWidgets('an accepted memory proposal rewrites memory.md', (
      tester,
    ) async {
      File('${project.path}/.brainiac/memory.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('- a\n- a');
      const ProjectProposalsService().save(
        project.path,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.memory,
          origin: ProposalOrigin.agent,
          createdAt: DateTime(2026, 12, 3),
          baseContent: '- a\n- a',
          content: '- a',
          rationale: 'Doppione',
          sourceIds: const [],
        ),
      );
      await tester.pumpWidget(host(project.path));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal-review')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal-accept')));
      await tester.pumpAndSettle();
      expect(
        File('${project.path}/.brainiac/memory.md').readAsStringSync(),
        '- a',
      );
    });
  });
}
