import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/panel_chrome.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> host(WidgetTester t, Widget child, {double width = 480}) =>
      t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(width: width, child: child),
            ),
          ),
        ),
      );

  final saveKey = find.byKey(const ValueKey('panel-save'));
  bool canSave(WidgetTester t) =>
      t.widget<FilledButton>(saveKey).onPressed != null;

  group('ProjectPanelHeader', () {
    testWidgets('shows the icon, the title, the hint and the trailing widget', (
      t,
    ) async {
      await host(
        t,
        const ProjectPanelHeader(
          icon: AppIcons.fileText,
          title: 'Descrizione del progetto',
          hint: 'Salvata in .brainiac/description.md.',
          trailing: Text('da pubspec.yaml'),
        ),
      );

      final header = find.byKey(const ValueKey('panel-header'));
      expect(header, findsOneWidget);
      expect(
        find.descendant(of: header, matching: find.byIcon(AppIcons.fileText)),
        findsOneWidget,
      );
      expect(
        t.widget<Icon>(find.byIcon(AppIcons.fileText)).size,
        18,
        reason: 'the Lucide icon is 18 px',
      );
      expect(find.text('Descrizione del progetto'), findsOneWidget);
      expect(find.text('Salvata in .brainiac/description.md.'), findsOneWidget);
      expect(find.text('da pubspec.yaml'), findsOneWidget);
    });

    testWidgets('without a hint or a trailing widget it is icon and title', (
      t,
    ) async {
      await host(
        t,
        const ProjectPanelHeader(
          icon: AppIcons.brain,
          title: 'Memoria del progetto',
        ),
      );

      expect(find.byIcon(AppIcons.brain), findsOneWidget);
      expect(find.text('Memoria del progetto'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('panel-header')),
          matching: find.byType(Text),
        ),
        findsOneWidget,
        reason: 'no hint line',
      );
    });

    testWidgets('the title is a heading of level 2; the hint and the trailing '
        'widget are not', (t) async {
      final semantics = t.ensureSemantics();
      await host(
        t,
        const ProjectPanelHeader(
          icon: AppIcons.fileText,
          title: 'Descrizione del progetto',
          hint: 'Salvata in .brainiac/description.md.',
          trailing: Text('da pubspec.yaml'),
        ),
      );

      final title = t
          .getSemantics(find.text('Descrizione del progetto'))
          .getSemanticsData();
      expect(title.label, 'Descrizione del progetto');
      // Linux (Orca) reads only the flag, Android only the level: both.
      expect(title.flagsCollection.isHeader, isTrue);
      expect(title.headingLevel, 2);

      for (final other in [
        'Salvata in .brainiac/description.md.',
        'da pubspec.yaml',
      ]) {
        final data = t.getSemantics(find.text(other)).getSemanticsData();
        expect(data.label, other);
        expect(data.flagsCollection.isHeader, isFalse, reason: other);
        expect(data.headingLevel, 0, reason: other);
      }
      semantics.dispose();
    });

    testWidgets('a long trailing widget is capped: the title keeps its room '
        'and nothing overflows at 320 px', (t) async {
      await host(
        t,
        const ProjectPanelHeader(
          icon: AppIcons.fileText,
          title: 'Regole',
          trailing: Text(
            'adottate da un file con un nome molto molto lungo',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        width: 320,
      );

      expect(t.takeException(), isNull);
      expect(
        t.getSize(find.text('Regole')).width,
        greaterThan(0),
        reason: 'the title is not squeezed out',
      );
      expect(
        t.getSize(find.textContaining('adottate')).width,
        lessThanOrEqualTo(320 * 0.6),
      );
    });

    testWidgets('a long title is cut, not an overflow, beside the trailing '
        'widget', (t) async {
      await host(
        t,
        const ProjectPanelHeader(
          icon: AppIcons.settings,
          title:
              'Un titolo molto molto lungo che non sta nella riga del '
              'pannello',
          trailing: Text('badge'),
        ),
        width: 260,
      );

      expect(t.takeException(), isNull);
    });
  });

  group('ProjectPanelSaveBar', () {
    testWidgets('dirty: «Salva» is enabled and calls onSave', (t) async {
      var saved = 0;
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: true,
          justSaved: false,
          failedFile: null,
          onSave: () => saved++,
        ),
      );

      expect(find.text('Salva'), findsOneWidget);
      expect(find.text('Salvato'), findsNothing);
      expect(find.textContaining('Non sono riuscito'), findsNothing);
      expect(canSave(t), isTrue);
      await t.tap(saveKey);
      expect(saved, 1);
    });

    testWidgets('nothing to save and nothing to say: «Salva» is off', (
      t,
    ) async {
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: false,
          justSaved: false,
          failedFile: null,
          onSave: () {},
        ),
      );

      expect(canSave(t), isFalse);
      expect(find.text('Salvato'), findsNothing);
      expect(find.textContaining('Non sono riuscito'), findsNothing);
    });

    testWidgets('just saved and clean: «Salvato» with a check, «Salva» off', (
      t,
    ) async {
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: false,
          justSaved: true,
          failedFile: null,
          onSave: () {},
        ),
      );

      expect(find.text('Salvato'), findsOneWidget);
      expect(
        t.widget<Text>(find.text('Salvato')).style?.color,
        AppColors.systemGreen,
      );
      expect(find.byIcon(AppIcons.checkCircle), findsOneWidget);
      expect(canSave(t), isFalse);
    });

    testWidgets('edited after a save: no «Salvato», «Salva» on again', (
      t,
    ) async {
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: true,
          justSaved: true,
          failedFile: null,
          onSave: () {},
        ),
      );

      expect(find.text('Salvato'), findsNothing);
      expect(canSave(t), isTrue);
    });

    testWidgets('a failed write names the file in the error colour and keeps '
        '«Salva» on', (t) async {
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: true,
          justSaved: false,
          failedFile: '.brainiac/rules.md',
          onSave: () {},
        ),
      );

      final message = find.text(
        'Non sono riuscito a scrivere .brainiac/rules.md',
      );
      expect(message, findsOneWidget);
      expect(t.widget<Text>(message).style?.color, AppColors.systemRed);
      expect(find.byIcon(AppIcons.error), findsOneWidget);
      expect(find.text('Salvato'), findsNothing);
      expect(canSave(t), isTrue);
    });

    testWidgets('a failure outranks «Salvato»', (t) async {
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: true,
          justSaved: true,
          failedFile: 'project.json',
          onSave: () {},
        ),
      );

      expect(
        find.text('Non sono riuscito a scrivere project.json'),
        findsOneWidget,
      );
      expect(find.text('Salvato'), findsNothing);
    });

    testWidgets('a draft the panel cannot save stays off after a failed '
        'write: the panel\'s own check wins', (t) async {
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: false,
          justSaved: false,
          failedFile: 'identity.json',
          onSave: () {},
        ),
      );

      expect(
        find.text('Non sono riuscito a scrivere identity.json'),
        findsOneWidget,
      );
      expect(canSave(t), isFalse);
    });

    testWidgets('canSave overrides the gate: unsaved but unsavable stays off '
        'and says nothing; savable without edits is on', (t) async {
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: true,
          canSave: false,
          justSaved: true,
          failedFile: null,
          onSave: () {},
        ),
      );
      expect(canSave(t), isFalse);
      expect(find.text('Salvato'), findsNothing, reason: 'there are edits');

      await host(
        t,
        ProjectPanelSaveBar(
          dirty: false,
          canSave: true,
          justSaved: false,
          failedFile: null,
          onSave: () {},
        ),
      );
      expect(canSave(t), isTrue);
    });

    testWidgets('the leading widget sits before «Salva»', (t) async {
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: true,
          justSaved: false,
          failedFile: null,
          onSave: () {},
          leading: OutlinedButton(
            key: const Key('lead'),
            onPressed: () {},
            child: const Text('Applica al progetto ▸'),
          ),
        ),
      );

      expect(
        t.getTopLeft(find.byKey(const Key('lead'))).dx,
        lessThan(t.getTopLeft(saveKey).dx),
      );
    });

    testWidgets('a narrow panel wraps the buttons instead of overflowing', (
      t,
    ) async {
      await host(
        t,
        ProjectPanelSaveBar(
          dirty: true,
          justSaved: false,
          failedFile: 'project.json',
          onSave: () {},
          leading: OutlinedButton(
            onPressed: () {},
            child: const Text('Ripristina dalla ricetta'),
          ),
        ),
        width: 230,
      );

      expect(t.takeException(), isNull);
      expect(saveKey, findsOneWidget);
    });
  });

  group('ProjectPanelSaveShortcut (Ctrl+S)', () {
    Future<void> ctrlS(WidgetTester t) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyS);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
    }

    Widget body({required bool dirty, required VoidCallback onSave}) =>
        ProjectPanelSaveShortcut(
          enabled: dirty,
          onSave: onSave,
          child: const TextField(autofocus: true),
        );

    testWidgets('saves from a field of the panel when there is something to '
        'save', (t) async {
      var saved = 0;
      await host(t, body(dirty: true, onSave: () => saved++));
      await t.pump();

      await ctrlS(t);
      expect(saved, 1);
    });

    testWidgets('does nothing when «Salva» is disabled', (t) async {
      var saved = 0;
      await host(t, body(dirty: false, onSave: () => saved++));
      await t.pump();

      await ctrlS(t);
      expect(saved, 0);
    });

    testWidgets('holding the keys down saves once, not on every repeat', (
      t,
    ) async {
      var saved = 0;
      await host(t, body(dirty: true, onSave: () => saved++));
      await t.pump();

      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyDownEvent(LogicalKeyboardKey.keyS);
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.keyS);
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.keyS);
      await t.sendKeyUpEvent(LogicalKeyboardKey.keyS);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(saved, 1);
    });

    testWidgets('a clean panel lets the key go up to an ancestor', (t) async {
      var saved = 0;
      var above = 0;
      await host(
        t,
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
                above++,
          },
          child: body(dirty: false, onSave: () => saved++),
        ),
      );
      await t.pump();

      await ctrlS(t);
      expect(saved, 0);
      expect(above, 1);
    });

    testWidgets('a plain S types, only Ctrl+S saves', (t) async {
      var saved = 0;
      await host(t, body(dirty: true, onSave: () => saved++));
      await t.pump();

      await t.enterText(find.byType(TextField), 's');
      await t.sendKeyEvent(LogicalKeyboardKey.keyS);
      await t.pump();
      expect(saved, 0);
    });

    testWidgets('follows dirty as it changes', (t) async {
      var saved = 0;
      await host(t, body(dirty: false, onSave: () => saved++));
      await t.pump();
      await ctrlS(t);
      expect(saved, 0);

      await host(t, body(dirty: true, onSave: () => saved++));
      await t.pump();
      await ctrlS(t);
      expect(saved, 1);
    });
  });
}
