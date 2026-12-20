import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_filters_section.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_panel_section.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_query_field.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_settings_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/find_tooltip.dart';

Widget _app(Widget child, {Size size = const Size(400, 600)}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

const _examples = [
  QuerySuggestion('type:compito', 'solo le run'),
  QuerySuggestion('ext:dart', 'file Dart'),
];

void main() {
  group('GraphPanelSection', () {
    testWidgets('announces whether it is open, and opens and closes with a '
        'tap, Enter and Space', (tester) async {
      await tester.pumpWidget(
        _app(
          const GraphPanelSection(
            title: 'FILTRI',
            initiallyExpanded: true,
            child: Text('dentro'),
          ),
        ),
      );
      bool? expanded() => tester
          .getSemantics(find.text('FILTRI'))
          .flagsCollection
          .isExpanded
          .toBoolOrNull();
      expect(expanded(), isTrue);
      expect(find.text('dentro'), findsOne);
      expect(
        tester.getSemantics(find.text('FILTRI')).flagsCollection.isButton,
        isTrue,
      );

      await tester.tap(find.text('FILTRI'));
      await tester.pumpAndSettle();
      expect(expanded(), isFalse);
      expect(find.text('dentro'), findsNothing);

      Focus.of(tester.element(find.text('FILTRI'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(expanded(), isTrue);
      expect(find.text('dentro'), findsOne);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(expanded(), isFalse);
    });

    testWidgets('closed by default', (tester) async {
      await tester.pumpWidget(
        _app(const GraphPanelSection(title: 'GRUPPI', child: Text('dentro'))),
      );
      expect(find.text('dentro'), findsNothing);
    });
  });

  group('GraphPanelHost', () {
    testWidgets('floats the panel over the canvas, top right, without a '
        'scrim: the canvas keeps its size and learns the covered band', (
      tester,
    ) async {
      final insets = <EdgeInsets>[];
      Widget host(bool open) => _app(
        GraphPanelHost(
          open: open,
          panel: GraphSettingsPanel(
            onClose: () {},
            sections: const [Text('sezione')],
          ),
          builder: (context, viewInsets) {
            insets.add(viewInsets);
            return const SizedBox.expand(key: ValueKey('canvas'));
          },
        ),
        size: const Size(800, 500),
      );

      await tester.pumpWidget(host(false));
      // La rotta ha già la sua barriera trasparente: il pannello non ne
      // aggiunge.
      final barriers = find.byType(ModalBarrier).evaluate().length;
      final closedSize = tester.getSize(find.byKey(const ValueKey('canvas')));
      expect(insets.last, EdgeInsets.zero);
      expect(find.byType(GraphSettingsPanel), findsNothing);

      await tester.pumpWidget(host(true));
      expect(tester.getSize(find.byKey(const ValueKey('canvas'))), closedSize);
      expect(find.byType(ModalBarrier), findsNWidgets(barriers));
      final panel = tester.getRect(find.byType(GraphSettingsPanel));
      expect(panel.width, 300);
      expect(panel.right, 800 - GraphPanelHost.margin);
      expect(panel.top, GraphPanelHost.margin);
      expect(insets.last, const EdgeInsets.only(right: 300 + 8.0));
      expect(find.text('IMPOSTAZIONI DEL GRAFO'), findsOne);
    });

    test('the panel is min(300, width − 48) wide', () {
      expect(GraphPanelHost.panelWidthFor(1366), 300);
      expect(GraphPanelHost.panelWidthFor(460), 300);
      expect(GraphPanelHost.panelWidthFor(300), 252);
      expect(GraphPanelHost.panelWidthFor(20), 0);
    });

    testWidgets('✕ closes it', (tester) async {
      var closed = 0;
      await tester.pumpWidget(
        _app(GraphSettingsPanel(onClose: () => closed++, sections: const [])),
      );
      await tester.tap(findTooltip('Chiudi le impostazioni'));
      expect(closed, 1);
    });
  });

  group('GraphQueryField', () {
    Future<TextEditingController> pumpField(
      WidgetTester tester, {
      String text = '',
      bool showError = true,
      ValueChanged<String>? onChanged,
      Widget? trailing,
    }) async {
      final controller = TextEditingController(text: text);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          Column(
            children: [
              GraphQueryField(
                fieldKey: const ValueKey('graph.filter'),
                controller: controller,
                fields: QueryFields.memory,
                hintText: 'Filtra…',
                suggestions: _examples,
                showError: showError,
                onChanged: onChanged,
                trailing: trailing,
              ),
              const TextField(key: ValueKey('other')),
            ],
          ),
        ),
      );
      return controller;
    }

    final field = find.byKey(const ValueKey('graph.filter'));

    testWidgets('a query in error says what is wrong under the field', (
      tester,
    ) async {
      await pumpField(tester);
      await tester.enterText(field, '"aperta');
      await tester.pump();
      expect(find.text('Virgolette non chiuse'), findsOne);
      await tester.enterText(field, 'type:compito');
      await tester.pump();
      expect(find.text('Virgolette non chiuse'), findsNothing);
    });

    testWidgets('showError: false keeps the error to the caller', (
      tester,
    ) async {
      await pumpField(tester, showError: false);
      await tester.enterText(field, 'path:');
      await tester.pump();
      expect(find.textContaining('Manca il valore'), findsNothing);
    });

    testWidgets('on focus an empty field suggests the examples its graph '
        'knows; a tap puts one in the field', (tester) async {
      final changes = <String>[];
      final controller = await pumpField(tester, onChanged: changes.add);
      expect(find.text('type:compito'), findsNothing);

      await tester.tap(field);
      await tester.pump();
      expect(find.text('type:compito'), findsOne);
      expect(find.text('solo le run'), findsOne);
      // ext: è un campo del codice, non della memoria.
      expect(find.text('ext:dart'), findsNothing);

      await tester.tap(find.text('type:compito'));
      await tester.pump();
      expect(controller.text, 'type:compito');
      expect(changes, ['type:compito']);
      // Il campo tiene il focus; con del testo i suggerimenti spariscono.
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(find.text('solo le run'), findsNothing);
    });

    testWidgets('the suggestions go when the field loses focus', (
      tester,
    ) async {
      await pumpField(tester);
      await tester.tap(field);
      await tester.pump();
      expect(find.text('solo le run'), findsOne);
      await tester.tap(find.byKey(const ValueKey('other')));
      await tester.pump();
      expect(find.text('solo le run'), findsNothing);
    });

    testWidgets('a trailing button sits next to the field', (tester) async {
      await pumpField(
        tester,
        trailing: IconButton(
          tooltip: 'Usa come filtro',
          onPressed: () {},
          icon: const Icon(Icons.filter_alt),
        ),
      );
      expect(findTooltip('Usa come filtro'), findsOne);
    });
  });

  group('GraphFiltersSection', () {
    late List<GraphFilters> applied;

    Future<void> pumpSection(
      WidgetTester tester, [
      GraphFilters filters = const GraphFilters(),
    ]) {
      return tester.pumpWidget(
        _app(
          Column(
            children: [
              GraphFiltersSection(
                filters: filters,
                fields: QueryFields.memory,
                onChanged: applied.add,
              ),
              const TextField(key: ValueKey('other')),
            ],
          ),
        ),
      );
    }

    setUp(() => applied = []);
    final filter = find.byKey(const ValueKey('graph.filter'));

    testWidgets('«Filtra» applies on Enter', (tester) async {
      await pumpSection(tester);
      await tester.enterText(filter, 'type:compito');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(applied, [const GraphFilters(query: 'type:compito')]);
      // La pausa che scade dopo non applica di nuovo.
      await tester.pump(const Duration(seconds: 1));
      expect(applied, hasLength(1));
    });

    testWidgets('typing without a pause applies nothing; 500 ms after the '
        'last key it applies once', (tester) async {
      await pumpSection(tester);
      const query = 'path:lib/core/';
      for (var i = 1; i <= query.length; i++) {
        await tester.enterText(filter, query.substring(0, i));
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(applied, isEmpty);
      // 60 + 400 ms dall'ultimo tasto: ancora niente.
      await tester.pump(const Duration(milliseconds: 400));
      expect(applied, isEmpty);
      await tester.pump(const Duration(milliseconds: 60));
      expect(applied, [const GraphFilters(query: 'path:lib/core/')]);
    });

    testWidgets('leaving the field applies it', (tester) async {
      await pumpSection(tester);
      await tester.enterText(filter, 'type:file');
      await tester.tap(find.byKey(const ValueKey('other')));
      await tester.pump();
      expect(applied, [const GraphFilters(query: 'type:file')]);
    });

    testWidgets('a query in error shows its message and keeps the last valid '
        'filter', (tester) async {
      await pumpSection(tester, const GraphFilters(query: 'type:compito'));
      await tester.enterText(filter, 'type:file OR');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(seconds: 1));
      expect(applied, isEmpty);
      expect(find.text('OR senza niente dopo'), findsOne);
    });

    testWidgets('the same query applies nothing', (tester) async {
      await pumpSection(tester, const GraphFilters(query: 'type:compito'));
      await tester.enterText(filter, ' type:compito ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(applied, isEmpty);
    });

    testWidgets('«Orfani» turns the orphans off and on', (tester) async {
      await pumpSection(tester);
      expect(find.text('Orfani'), findsOne);
      await tester.tap(find.byKey(const ValueKey('graph.filter.orphans')));
      await tester.pump();
      expect(applied, [const GraphFilters(orphans: false)]);
    });

    testWidgets('a filter changed from outside (Azzera, ⏷) shows in the '
        'field', (tester) async {
      await pumpSection(tester, const GraphFilters(query: 'type:compito'));
      expect(tester.widget<TextField>(filter).controller!.text, 'type:compito');
      await pumpSection(tester);
      expect(tester.widget<TextField>(filter).controller!.text, isEmpty);
      await pumpSection(tester, const GraphFilters(query: 'main'));
      expect(tester.widget<TextField>(filter).controller!.text, 'main');
    });

    testWidgets('the memory has no «Test», «Documenti» or «Librerie»', (
      tester,
    ) async {
      await pumpSection(tester);
      for (final name in ['tests', 'docs', 'libraries']) {
        expect(find.byKey(ValueKey('graph.filter.$name')), findsNothing);
      }
    });

    testWidgets('«Piattaforme» shows only where there are platform folders, '
        'and turns them on', (tester) async {
      Future<void> pump({required bool platforms}) => tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: GraphFiltersSection(
              filters: const GraphFilters(),
              fields: QueryFields.code,
              code: true,
              platforms: platforms,
              onChanged: applied.add,
            ),
          ),
        ),
      );
      final toggle = find.byKey(const ValueKey('graph.filter.platforms'));
      await pump(platforms: false);
      expect(toggle, findsNothing);
      await pump(platforms: true);
      expect(find.text('Piattaforme'), findsOne);
      await tester.tap(toggle);
      await tester.pump();
      expect(applied, const [GraphFilters(platforms: true)]);
    });

    testWidgets('the code\'s «Test», «Documenti» and «Librerie» turn their '
        'files and libraries on', (tester) async {
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: GraphFiltersSection(
              filters: const GraphFilters(),
              fields: QueryFields.code,
              code: true,
              onChanged: applied.add,
            ),
          ),
        ),
      );
      for (final (name, label) in [
        ('tests', 'Test'),
        ('docs', 'Documenti'),
        ('libraries', 'Librerie'),
      ]) {
        expect(find.text(label), findsOne);
        await tester.tap(find.byKey(ValueKey('graph.filter.$name')));
        await tester.pump();
      }
      expect(applied, const [
        GraphFilters(tests: true),
        GraphFilters(docs: true),
        GraphFilters(libraries: true),
      ]);
    });
  });

  group('active filters', () {
    test('count the filters that differ from the defaults', () {
      expect(activeFilterCount(const GraphFilters()), 0);
      expect(activeFilterCount(const GraphFilters(query: 'type:file')), 1);
      expect(
        activeFilterCount(const GraphFilters(query: 'a', orphans: false)),
        2,
      );
      expect(
        activeFilterCount(
          const GraphFilters(
            tests: true,
            docs: true,
            libraries: true,
            platforms: true,
          ),
        ),
        4,
      );
    });

    testWidgets('the chip says how many, and «Azzera» resets them', (
      tester,
    ) async {
      var reset = 0;
      await tester.pumpWidget(
        _app(GraphFiltersChip(count: 1, onReset: () => reset++)),
      );
      expect(find.text('1 filtro attivo'), findsOne);
      await tester.tap(find.text('Azzera'));
      expect(reset, 1);

      await tester.pumpWidget(
        _app(GraphFiltersChip(count: 2, onReset: () => reset++)),
      );
      expect(find.text('2 filtri attivi'), findsOne);
    });

    testWidgets('the empty state offers «Azzera filtri»', (tester) async {
      var reset = 0;
      await tester.pumpWidget(_app(GraphNoNodesState(onReset: () => reset++)));
      expect(find.text('Nessun nodo con questi filtri'), findsOne);
      await tester.tap(find.text('Azzera filtri'));
      expect(reset, 1);
    });
  });
}
