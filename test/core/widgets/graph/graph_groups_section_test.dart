import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:brainiac_plus/core/graph/graph_groups.dart';
import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_groups_section.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_settings_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/find_tooltip.dart';

int _argb(Color c) => c.toARGB32();

final _red = GraphGroup(query: 'outcome:failed', argb: _argb(HudTheme.danger));
final _amber = GraphGroup(query: 'type:task', argb: _argb(HudTheme.amber));

const _preset = GraphGroupPreset(
  name: 'Per prova',
  groups: [GraphGroup(query: 'type:file', argb: 0xFF4ADE80, name: 'file')],
);

/// The section inside a panel as wide as the real one, keeping the groups
/// it is handed back like the screen does; [changes] records each list.
class _Host extends StatefulWidget {
  const _Host(this.initial, this.changes, {super.key});

  final List<GraphGroup> initial;
  final List<List<GraphGroup>> changes;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late List<GraphGroup> groups = widget.initial;

  /// Rebuilds the section with [next], as the screen does on any change.
  void rebuildWith(List<GraphGroup> next) => setState(() => groups = next);

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: GraphPanelHost.maxPanelWidth,
          height: 700,
          child: GraphSettingsPanel(
            onClose: () {},
            sections: [
              GraphGroupsSection(
                groups: groups,
                fields: QueryFields.memory,
                presets: const [_preset],
                onChanged: (next) {
                  widget.changes.add(next);
                  setState(() => groups = next);
                },
              ),
              const TextField(key: ValueKey('other')),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<List<List<GraphGroup>>> _pump(
  WidgetTester tester,
  List<GraphGroup> groups,
) async {
  final changes = <List<GraphGroup>>[];
  await tester.pumpWidget(_Host(groups, changes, key: UniqueKey()));
  return changes;
}

Finder _field(int i) => find.byKey(ValueKey('graph.group.$i'));

Future<void> _menu(WidgetTester tester, int i, String item) async {
  await tester.tap(findTooltip('Azioni del gruppo').at(i));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

/// The machine's monospace font (what `fontFamily: 'monospace'` is on
/// Linux), registered under that name; null when there is none. `fc-match`
/// is asked with the system's configuration: the test runner points
/// fontconfig at its own, which answers Roboto.
Future<String?> _loadMonospace() async {
  final candidates = [
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono.ttf',
    '/usr/share/fonts/TTF/DejaVuSansMono.ttf',
  ];
  try {
    final r = Process.runSync(
      'fc-match',
      ['--format=%{file}', 'monospace'],
      environment: {'FONTCONFIG_FILE': '/etc/fonts/fonts.conf'},
    );
    final found = (r.stdout as String).trim();
    if (r.exitCode == 0 && found.contains('Mono')) candidates.insert(0, found);
  } on ProcessException {
    // Niente fontconfig: restano i percorsi noti.
  }
  for (final path in candidates) {
    if (!File(path).existsSync()) continue;
    final loader = FontLoader('monospace')
      ..addFont(
        Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
      );
    await loader.load();
    return path;
  }
  return null;
}

void main() {
  test('a group paints when its query is valid and not empty', () {
    expect(isLiveGroup(_red, QueryFields.memory), isTrue);
    expect(
      isLiveGroup(const GraphGroup(query: '', argb: 0), QueryFields.memory),
      isFalse,
    );
    expect(
      isLiveGroup(
        const GraphGroup(query: 'outcome:', argb: 0),
        QueryFields.memory,
      ),
      isFalse,
    );
  });

  test('the legend names a group by its preset name, or by its query cut '
      'to 24 characters', () {
    expect(groupLabel(_red), 'outcome:failed');
    expect(
      groupLabel(const GraphGroup(query: 'x', argb: 0, name: 'fallite')),
      'fallite',
    );
    final long = groupLabel(
      const GraphGroup(query: 'outcome:failed OR outcome:interrupted', argb: 0),
    );
    expect(long, 'outcome:failed OR outco…');
    expect(long.length, 24);
  });

  testWidgets('each group is two rows: the query across the width, then '
      'its colour and ⋯', (tester) async {
    await _pump(tester, [_red, _amber]);
    final field = tester.getRect(_field(0));
    final dot = tester.getRect(
      find.byKey(const ValueKey('graph.group.0.color')),
    );
    final menu = tester.getRect(findTooltip('Azioni del gruppo').first);
    expect(field.width, greaterThanOrEqualTo(260));
    expect(dot.top, greaterThan(field.bottom));
    expect(menu.top, greaterThan(field.bottom));
    expect(tester.getRect(_field(1)).top, greaterThan(dot.bottom));
  });

  testWidgets('a query applies on Enter; editing a preset group drops its '
      'name', (tester) async {
    final changes = await _pump(tester, [_red.copyWith(name: () => 'fallite')]);
    await tester.enterText(_field(0), 'outcome:stopped');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(changes.single.single.query, 'outcome:stopped');
    expect(changes.single.single.name, isNull);
    expect(changes.single.single.argb, _red.argb);
  });

  testWidgets('a query applies after a pause, or on leaving the field', (
    tester,
  ) async {
    final changes = await _pump(tester, [_red, _amber]);
    await tester.enterText(_field(0), 'type:file');
    await tester.pump(const Duration(milliseconds: 100));
    expect(changes, isEmpty);
    await tester.pump(GraphGroupsSection.applyPause);
    expect(changes.last.first.query, 'type:file');

    await tester.enterText(_field(1), 'type:command');
    await tester.tap(find.byKey(const ValueKey('other')));
    await tester.pump();
    expect(changes.last[1].query, 'type:command');
  });

  testWidgets('a query in error says why and changes nothing', (tester) async {
    final changes = await _pump(tester, [_red]);
    await tester.enterText(_field(0), 'outcome:');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Manca il valore dopo «outcome:»'), findsOne);
    expect(changes, isEmpty);
  });

  testWidgets('a query in error stays in its field, with its error, through a '
      'rebuild of the screen that changes no group', (tester) async {
    final changes = await _pump(tester, [_red, _amber]);
    await tester.enterText(_field(0), 'outcome:failed OR');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('OR senza niente dopo'), findsOne);

    // La schermata si ricostruisce per altro (un tap sulla mappa, un
    // cursore): stessi gruppi, in una lista nuova.
    final host = tester.state<_HostState>(find.byType(_Host));
    host.rebuildWith([...host.groups]);
    await tester.pump();
    expect(
      tester.widget<TextField>(_field(0)).controller!.text,
      'outcome:failed OR',
    );
    expect(find.text('OR senza niente dopo'), findsOne);
    expect(changes, isEmpty);

    // Cambiata da fuori, la query del gruppo si mostra.
    host.rebuildWith([_red.copyWith(query: 'type:file'), _amber]);
    await tester.pump();
    expect(tester.widget<TextField>(_field(0)).controller!.text, 'type:file');
    expect(find.text('OR senza niente dopo'), findsNothing);
  });

  testWidgets('⋯ › Su and Giù swap two groups; Elimina removes one', (
    tester,
  ) async {
    final changes = await _pump(tester, [_red, _amber]);
    await _menu(tester, 1, 'Su');
    expect(changes.last, [_amber, _red]);
    expect(tester.widget<TextField>(_field(0)).controller!.text, 'type:task');
    await _menu(tester, 0, 'Giù');
    expect(changes.last, [_red, _amber]);
    await _menu(tester, 0, 'Elimina');
    expect(changes.last, [_amber]);
    expect(_field(1), findsNothing);
  });

  testWidgets('Su is off on the first group, Giù on the last', (tester) async {
    await _pump(tester, [_red, _amber]);
    await tester.tap(findTooltip('Azioni del gruppo').first);
    await tester.pumpAndSettle();
    PopupMenuItem<Object?> item(String text) => tester.widget(
      find.ancestor(
        of: find.text(text),
        matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
      ),
    );
    expect(item('Su').enabled, isFalse);
    expect(item('Giù').enabled, isTrue);
  });

  testWidgets('⋯ › Colore picks one of the six colours', (tester) async {
    final changes = await _pump(tester, [_red]);
    await _menu(tester, 0, 'Colore');
    expect(find.text('Colore del gruppo'), findsOne);
    await tester.tap(find.bySemanticsLabel('viola'));
    await tester.pump();
    await tester.tap(find.text('Applica'));
    await tester.pumpAndSettle();
    expect(changes.last.single.argb, _argb(HudTheme.violetSoft));
  });

  testWidgets('a screen reader opens the picker from the colour dot and picks '
      'a swatch', (tester) async {
    final changes = await _pump(tester, [_red]);
    tester.semantics.tap(find.semantics.byLabel('Colore del gruppo: rosso'));
    await tester.pumpAndSettle();
    expect(find.text('Colore del gruppo'), findsOne);
    tester.semantics.tap(find.semantics.byLabel('verde'));
    await tester.pump();
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('verde'))
          .flagsCollection
          .isSelected,
      Tristate.isTrue,
    );
    await tester.tap(find.text('Applica'));
    await tester.pumpAndSettle();
    expect(changes.last.single.argb, _argb(HudTheme.ok));
  });

  testWidgets('a #RRGGBB colour is taken; under 3:1 the row warns', (
    tester,
  ) async {
    final changes = await _pump(tester, [_red]);
    await tester.tap(find.byKey(const ValueKey('graph.group.0.color')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('graph.group.hex')),
      '#2a2a60',
    );
    await tester.pump();
    expect(find.text('Poco contrasto sullo sfondo'), findsOne);
    await tester.tap(find.text('Applica'));
    await tester.pumpAndSettle();
    expect(changes.last.single.argb, 0xFF2A2A60);
    expect(findTooltip('Poco contrasto sullo sfondo'), findsOne);
  });

  testWidgets('«+ Gruppo» adds an empty group in the next free colour, up '
      'to 12', (tester) async {
    final changes = await _pump(tester, [_red]);
    await tester.tap(find.text('Gruppo'));
    await tester.pump();
    expect(changes.last, hasLength(2));
    expect(changes.last[1].query, isEmpty);
    expect(changes.last[1].argb, _argb(HudTheme.accentGlow));

    final full = await _pump(tester, [
      for (var i = 0; i < GraphGroup.maxCount; i++)
        GraphGroup(query: 'label:$i', argb: _argb(HudTheme.ok)),
    ]);
    final add = find.ancestor(
      of: find.text('Gruppo'),
      matching: find.byType(TextButton),
    );
    expect(tester.widget<TextButton>(add).onPressed, isNull);
    expect(full, isEmpty);
  });

  testWidgets('a preset replaces the groups at once when there are none', (
    tester,
  ) async {
    final changes = await _pump(tester, const []);
    expect(find.textContaining('Nessun gruppo'), findsOne);
    await tester.tap(find.text('Preset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Per prova'));
    await tester.pumpAndSettle();
    expect(changes.single, _preset.groups);
  });

  testWidgets('over existing groups a preset asks first', (tester) async {
    final changes = await _pump(tester, [_red]);
    Future<void> choose() async {
      await tester.tap(find.text('Preset'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Per prova'));
      await tester.pumpAndSettle();
      expect(find.text('Sostituire i gruppi?'), findsOne);
    }

    await choose();
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);

    await choose();
    await tester.tap(find.text('Sostituisci'));
    await tester.pumpAndSettle();
    expect(changes.single, _preset.groups);
    expect(tester.widget<TextField>(_field(0)).controller!.text, 'type:file');
  });

  testWidgets('the longest preset query fits the field of the 300 px panel '
      'without clipping', (tester) async {
    final font = await _loadMonospace();
    // Da Flutter 3.50 caricare un font avvisa del cambio dei font di sistema e
    // chiede un frame (in modo asincrono): lo si lascia arrivare e passare, o
    // resta appeso alla fine del test.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    if (font == null) {
      markTestSkipped('no monospace font on this machine');
      return;
    }
    final presets = KnowledgeGraphScreen.groupPresets;
    final longest = [
      for (final p in presets) ...p.groups.map((g) => g.query),
    ].reduce((a, b) => a.length >= b.length ? a : b);
    expect(longest, 'outcome:failed OR outcome:interrupted');

    await _pump(tester, [
      GraphGroup(query: longest, argb: _argb(HudTheme.danger)),
    ]);
    final editable = tester.widget<EditableText>(
      find.descendant(of: _field(0), matching: find.byType(EditableText)),
    );
    final box = tester.getSize(
      find.descendant(of: _field(0), matching: find.byType(EditableText)),
    );
    final text = TextPainter(
      text: TextSpan(text: longest, style: editable.style),
      textDirection: TextDirection.ltr,
    )..layout();
    // Il cursore occupa la sua larghezza più un pixel in fondo al testo.
    expect(
      text.width + editable.cursorWidth + 1,
      lessThanOrEqualTo(box.width),
      reason: 'with $font',
    );
    text.dispose();
  });

  test('the six colours have Italian names for the picker', () {
    expect(GraphNodeStyle.groupColorNames, [
      'rosso',
      'arancio',
      'ambra',
      'verde',
      'indaco',
      'viola',
    ]);
  });

  testWidgets('Esc in the colour picker cancels', (tester) async {
    final changes = await _pump(tester, [_red]);
    await _menu(tester, 0, 'Colore');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Colore del gruppo'), findsNothing);
    expect(changes, isEmpty);
  });
}
