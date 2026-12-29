// The Regole panel as a list, the agent's view and the pack gallery.
//
// With RULES_PNG=/abs/folder it also draws rules-<scene>.png to look at.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_rules_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_png.dart' show loadDashboardPngFonts;

const _rules = '''# Regole

## Come risponde
- Rispondi breve, in italiano. <!-- obbligatoria · chat, agente -->
- Mostra il diff prima di salvare.

## Codice
- Niente dipendenze nuove senza chiedere. <!-- spenta -->
''';

void main() {
  late Directory proj;
  final png = Platform.environment['RULES_PNG'];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    proj = Directory.systemTemp.createTempSync('rulesv2');
    Directory('${proj.path}/.brainiac').createSync();
  });
  tearDown(() => proj.deleteSync(recursive: true));

  File rulesFile() => File('${proj.path}/.brainiac/rules.md');

  Future<void> pump(WidgetTester t, {Size size = const Size(760, 720)}) async {
    if (png != null) await t.runAsync(loadDashboardPngFonts);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          // The boundary holds the dialogs too, and the panel's dark ground.
          builder: (context, child) => RepaintBoundary(
            key: const ValueKey('rules.png'),
            child: ColoredBox(color: HudTheme.background, child: child),
          ),
          home: Scaffold(
            backgroundColor: Colors.transparent,
            body: ProjectRulesPanel(projectPath: proj.path),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> shoot(WidgetTester t, String name) async {
    if (png == null) return;
    await t.runAsync(() async {
      final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('rules.png')),
      );
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '$png/rules-$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> showTile(WidgetTester t, String id) => t.dragUntilVisible(
    find.byKey(ValueKey('packs.tile.$id')),
    find.byKey(const ValueKey('packs.list')),
    const Offset(0, -200),
  );

  Future<void> save(WidgetTester t) async {
    await t.tap(find.text('Salva'));
    await t.pumpAndSettle();
  }

  testWidgets('the list shows groups, strengths and the rule switched off', (
    t,
  ) async {
    rulesFile().writeAsStringSync(_rules);
    await pump(t, size: const Size(1100, 720));
    expect(find.text('Come risponde'), findsOneWidget);
    expect(find.text('Codice'), findsOneWidget);
    expect(find.text('Rispondi breve, in italiano.'), findsOneWidget);
    expect(find.text('Obbligatoria'), findsOneWidget);
    expect(find.text('Chat · Agente'), findsOneWidget);
    expect(find.text('2 attive · 1 spente'), findsOneWidget);
    // Wide: the agent's view sits beside the list.
    expect(find.byKey(const ValueKey('rules.agent')), findsOneWidget);
    await shoot(t, 'elenco');
  });

  testWidgets('switching a rule off writes its marker and saves', (t) async {
    rulesFile().writeAsStringSync(_rules);
    await pump(t);
    await t.tap(find.byKey(const ValueKey('rules.toggle.1')));
    await t.pumpAndSettle();
    expect(find.text('1 attive · 2 spente'), findsOneWidget);
    await save(t);
    expect(
      rulesFile().readAsStringSync(),
      contains('- Mostra il diff prima di salvare. <!-- spenta -->'),
    );
  });

  testWidgets('editing makes a rule obbligatoria for the agent only', (
    t,
  ) async {
    rulesFile().writeAsStringSync(_rules);
    await pump(t);
    await t.tap(find.byKey(const ValueKey('rules.edit.1')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('rules.editor.done')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('rules.editor.strength.must')));
    await t.tap(find.byKey(const ValueKey('rules.editor.scope.agent')));
    await t.pumpAndSettle();
    await shoot(t, 'modifica');
    await t.tap(find.byKey(const ValueKey('rules.editor.done')));
    await t.pumpAndSettle();
    await save(t);
    expect(
      rulesFile().readAsStringSync(),
      contains(
        '- Mostra il diff prima di salvare. <!-- obbligatoria · agente -->',
      ),
    );
  });

  testWidgets('a rule typed in the field goes in the chosen group', (t) async {
    rulesFile().writeAsStringSync(_rules);
    await pump(t);
    await t.enterText(
      find.byKey(const ValueKey('rules.add.field')),
      'Usa Riverpod per lo stato.',
    );
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('Usa Riverpod per lo stato.'), findsOneWidget);
    // With no group chosen it lands before the first heading: rule 0.
    await t.tap(find.byKey(const ValueKey('rules.delete.1')));
    await t.pumpAndSettle();
    await save(t);
    final text = rulesFile().readAsStringSync();
    expect(text, contains('- Usa Riverpod per lo stato.'));
    expect(text, isNot(contains('Rispondi breve')));
  });

  testWidgets('the agent view leaves out rules switched off', (t) async {
    rulesFile().writeAsStringSync(_rules);
    await pump(t);
    await t.tap(find.byKey(const ValueKey('rules.view.agent')));
    await t.pumpAndSettle();
    expect(
      find.textContaining('(obbligatoria; solo in: chat, agente)'),
      findsOneWidget,
    );
    expect(find.textContaining('Niente dipendenze'), findsNothing);
    await shoot(t, 'per-agente');
  });

  testWidgets('empty rules invite to the packs; a pack adds only its new '
      'rules', (t) async {
    await pump(t, size: const Size(1280, 800));
    expect(find.byKey(const ValueKey('rules.empty')), findsOneWidget);
    await shoot(t, 'vuoto');
    await t.tap(find.byKey(const ValueKey('rules.empty.packs')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('packs.filter.all')));
    await t.pumpAndSettle();
    await showTile(t, 'security');
    expect(find.byKey(const ValueKey('packs.tile.security')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('packs.tile.security')));
    await t.pumpAndSettle();
    await shoot(t, 'pacchetti');
    // Untick the first rule, then add.
    await t.tap(find.byKey(const ValueKey('packs.rule.security.0')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('packs.add')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('rules.notice')), findsOneWidget);
    await save(t);
    final text = rulesFile().readAsStringSync();
    expect(text, contains('## Sicurezza'));
    // Added twice, nothing new.
    await t.tap(find.byKey(const ValueKey('rules.packs')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('packs.filter.all')));
    await t.pumpAndSettle();
    await showTile(t, 'security');
    await t.tap(find.byKey(const ValueKey('packs.tile.security')));
    await t.pumpAndSettle();
    expect(find.text('già presente', findRichText: true), findsNothing);
    expect(find.textContaining('già presente'), findsWidgets);
  });
}
