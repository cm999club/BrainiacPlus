import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_info_bar.dart';
import 'package:brainiac_plus/core/widgets/hud_tap_target.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tab_reach.dart';

import '../../../support/find_tooltip.dart';

void main() {
  final ran = <String>[];
  var closed = 0;

  final actions = <GraphNodeAction<String>>[
    GraphNodeAction(
      id: 'local',
      label: 'Vicinato',
      icon: AppIcons.info,
      appliesTo: (node) => node != 'lonely',
      run: (node) => ran.add('local $node'),
    ),
    GraphNodeAction(
      id: 'open',
      label: 'Apri',
      icon: AppIcons.open,
      primary: true,
      appliesTo: (_) => true,
      run: (node) => ran.add('open $node'),
    ),
  ];

  Future<void> pump(WidgetTester tester, double width, String node) async {
    ran.clear();
    closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: GraphInfoBar<String>(
                node: node,
                icon: AppIcons.file,
                colour: Colors.white,
                kind: 'COMPITO',
                title: 'build app with a rather long name that will not fit',
                details: const ['fallita', '08/10/2026', '3 collegamenti'],
                actions: actions,
                onClose: () => closed++,
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('wide: the actions that apply are named buttons, the primary '
      'first; ✕ deselects', (tester) async {
    await pump(tester, 900, 'a');
    expect(tester.getSize(find.byType(GraphInfoBar<String>)).height, 48);
    expect(find.text('fallita · 08/10/2026 · 3 collegamenti'), findsOne);
    final open = tester.getCenter(find.text('Apri'));
    final local = tester.getCenter(find.text('Vicinato'));
    expect(open.dx, lessThan(local.dx));

    await tester.tap(find.text('Vicinato'));
    await tester.tap(find.text('Apri'));
    await tester.tap(findTooltip('Deseleziona (Esc)'));
    expect(ran, ['local a', 'open a']);
    expect(closed, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow: the actions become icons named by their tooltips, and '
      'nothing overflows', (tester) async {
    await pump(tester, 360, 'a');
    expect(find.text('Apri'), findsNothing);
    expect(findTooltip('Apri'), findsOne);
    expect(findTooltip('Vicinato'), findsOne);
    await tester.tap(findTooltip('Apri'));
    expect(ran, ['open a']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide, but with more named actions than fit beside the name: '
      'icons, and nothing overflows', (tester) async {
    final many = [
      for (final label in [
        'Apri nell\'editor',
        'In una finestra',
        'Vicinato',
        'Mostra i simboli',
        'Chiudi la cartella',
      ])
        GraphNodeAction<String>(
          id: label,
          label: label,
          icon: AppIcons.open,
          appliesTo: (_) => true,
          run: (_) {},
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 768,
              child: GraphInfoBar<String>(
                node: 'a',
                icon: AppIcons.file,
                colour: Colors.white,
                kind: 'FILE',
                title: 'source_graph_scanner.dart',
                details: const ['lib/core/graph'],
                actions: many,
                onClose: () {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Vicinato'), findsNothing);
    expect(findTooltip('Vicinato'), findsOne);
    // Il nome resta leggibile accanto alle icone.
    expect(
      tester.getSize(find.text('source_graph_scanner.dart')).width,
      greaterThan(0),
    );
  });

  testWidgets('an action that does not apply has no button', (tester) async {
    await pump(tester, 900, 'lonely');
    expect(find.text('Vicinato'), findsNothing);
    expect(find.text('Apri'), findsOne);
  });

  group('the pill of a run (F4 spec §5.1)', () {
    var taps = 0;
    Future<void> pill(WidgetTester tester, double width, {String? lead}) async {
      taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: GraphInfoBar<String>(
                  node: 'a',
                  icon: AppIcons.file,
                  colour: Colors.white,
                  kind: 'FILE',
                  title:
                      'a_file_with_a_rather_long_name_that_will_give_way.dart',
                  details: const ['lib/game'],
                  pill: GraphInfoPill(
                    key: const ValueKey('pill'),
                    icon: AppIcons.unplug,
                    colour: Colors.grey,
                    text: 'fallita · ieri',
                    lead: lead,
                    tooltip: '2 esecuzioni hanno scritto questo file',
                    onTap: () => taps++,
                  ),
                  actions: actions,
                  onClose: () {},
                ),
              ),
            ),
          ),
        ),
      );
    }

    bool whole(WidgetTester tester, Finder text) {
      final paragraph = tester.renderObject<RenderParagraph>(text);
      return !paragraph.didExceedMaxLines &&
          paragraph.size.width + 0.5 >=
              paragraph.getMaxIntrinsicWidth(double.infinity);
    }

    testWidgets('after the kind, before the name, whole: the name gives '
        'way; a tap runs it', (tester) async {
      await pill(tester, 800);
      final pillRect = tester.getRect(find.byKey(const ValueKey('pill')));
      expect(
        pillRect.left,
        greaterThan(tester.getRect(find.text('FILE')).right),
      );
      final name = find.text(
        'a_file_with_a_rather_long_name_that_will_give_way.dart',
      );
      expect(pillRect.right, lessThan(tester.getRect(name).left));
      expect(whole(tester, find.text('fallita · ieri')), isTrue);
      expect(
        tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
        isTrue,
      );
      // Il testo è bianco: il tono sta sul glifo e sul bordo.
      expect(
        tester.widget<Text>(find.text('fallita · ieri')).style?.color,
        Colors.white,
      );
      expect(
        tester.widget<Text>(find.text('fallita · ieri')).style?.fontSize,
        greaterThanOrEqualTo(11),
      );
      await tester.tap(find.byKey(const ValueKey('pill')));
      expect(taps, 1);
      expect(findTooltip('2 esecuzioni hanno scritto questo file'), findsOne);
      expect(tester.takeException(), isNull);
    });

    // F4-ADV-UXP-03: the only way to a file's runs in the code graph was
    // out of the Tab order, and its semantics swallowed the file's
    // description: the whole info text was announced as a button.
    testWidgets('its own node, a button that acts; Tab reaches it and Enter '
        'runs it', (tester) async {
      await pill(tester, 800);
      final pillNode = find.ancestor(
        of: find.byKey(const ValueKey('pill')),
        matching: find.byType(HudTapTarget),
      );
      expect(
        tester.getSemantics(pillNode),
        matchesSemantics(
          label: 'fallita · ieri',
          isButton: true,
          hasTapAction: true,
          isFocusable: true,
        ),
      );
      // The file's name and details are not in the pill's node.
      expect(
        find.bySemanticsLabel(
          RegExp('fallita · ieri.*a_file_with', dotAll: true),
        ),
        findsNothing,
      );

      expect(await tabTo(tester, pillNode), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(taps, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(taps, 2);
    });

    testWidgets('a lead («5 file · ultima») goes before the glyph, after a '
        'ring', (tester) async {
      await pill(tester, 900, lead: '5 file · ultima');
      final lead = tester.getRect(find.text('5 file · ultima'));
      final glyph = tester.getRect(find.byIcon(AppIcons.unplug));
      expect(lead.right, lessThanOrEqualTo(glyph.left));
      expect(
        tester.getRect(find.byIcon(AppIcons.radioOff)).right,
        lessThanOrEqualTo(lead.left),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('too narrow for its words: only its glyph, named for a '
        'screen reader, and nothing overflows', (tester) async {
      await pill(tester, 330);
      expect(find.text('fallita · ieri'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pill')),
          matching: find.byIcon(AppIcons.unplug),
        ),
        findsOne,
      );
      expect(find.bySemanticsLabel(RegExp('fallita · ieri')), findsOne);
      await tester.tap(find.byKey(const ValueKey('pill')));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });
  });
}
