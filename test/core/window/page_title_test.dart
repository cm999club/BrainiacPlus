import 'package:brainiac_plus/core/window/app_title_bar.dart';
import 'package:brainiac_plus/core/window/page_title.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  /// Every node a screen reader can jump to as a heading.
  List<SemanticsData> headings() => [
    for (final node
        in find.semantics
            .byPredicate(
              (node) => node.flagsCollection.isHeader || node.headingLevel > 0,
            )
            .evaluate())
      node.getSemanticsData(),
  ];

  testWidgets('the title of a page is a heading of level 1', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppTitleBar(
            child: Row(
              children: [
                IconButton(
                  onPressed: () {},
                  tooltip: 'Indietro',
                  icon: const Icon(Icons.arrow_back),
                ),
                const Expanded(child: PageTitle(child: Text('CONNESSIONI'))),
                const Text('3'),
              ],
            ),
          ),
        ),
      ),
    );

    final title = tester
        .getSemantics(find.text('CONNESSIONI'))
        .getSemanticsData();
    expect(title.label, 'CONNESSIONI');
    expect(title.flagsCollection.isHeader, isTrue);
    expect(title.headingLevel, 1);
    // Only the title: not the row, not what sits beside it.
    expect(headings().map((h) => h.label), ['CONNESSIONI']);
    semantics.dispose();
  });

  testWidgets('a name and the line under it are one heading, read once', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              PageTitle(
                child: Column(
                  children: [
                    Text('IMPOSTAZIONI'),
                    Text('Come ragiona, come parla, come si comporta'),
                  ],
                ),
              ),
              Text('Schede'),
            ],
          ),
        ),
      ),
    );

    final all = headings();
    expect(all, hasLength(1));
    expect(
      all.single.label,
      'IMPOSTAZIONI\nCome ragiona, come parla, come si comporta',
    );
    expect(all.single.flagsCollection.isHeader, isTrue);
    expect(all.single.headingLevel, 1);
    semantics.dispose();
  });

  testWidgets('in an AppBar, which flags its own title, still one heading', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            title: const PageTitle.inAppBar(child: Text('Terminale')),
          ),
          body: const Text('corpo'),
        ),
      ),
    );

    final all = headings();
    expect(all, hasLength(1), reason: 'a title read twice');
    expect(all.single.label, 'Terminale');
    expect(all.single.flagsCollection.isHeader, isTrue);
    expect(all.single.headingLevel, 1);
    // What the bar says of its title is still there.
    expect(all.single.flagsCollection.namesRoute, isTrue);
    semantics.dispose();
  });

  testWidgets('why inAppBar: two header flags do not merge', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const PageTitle(child: Text('Terminale'))),
        ),
      ),
    );

    // The bar's own node, an empty heading, around the title's. If this
    // ever becomes one node, PageTitle.inAppBar can go.
    expect(headings().map((h) => h.label), ['', 'Terminale']);
    semantics.dispose();
  });
}
