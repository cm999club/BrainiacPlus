import 'package:brainiac_plus/features/dashboard/board/tile_frame.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pump(WidgetTester tester, {required bool lit}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                height: 200,
                child: TileFrame(
                  title: 'Ultimo progetto',
                  lit: lit,
                  trailing: IconButton(
                    onPressed: () {},
                    tooltip: 'Apri',
                    icon: const Icon(Icons.open_in_new),
                  ),
                  child: const Text('rete7'),
                ),
              ),
            ),
          ),
        ),
      );

  SemanticsData title(WidgetTester tester) =>
      tester.getSemantics(find.byKey(TileFrame.titleKey)).getSemanticsData();

  testWidgets('the title of a widget is a heading of level 2', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, lit: false);

    expect(title(tester).label, 'Ultimo progetto');
    // Linux (Orca) reads only the flag, Android only the level: both.
    expect(title(tester).flagsCollection.isHeader, isTrue);
    expect(title(tester).headingLevel, 2);
    expect(title(tester).hint, isEmpty);
    expect(title(tester).flagsCollection.isLiveRegion, isFalse);

    // One heading in the widget, and it is the title alone: neither the
    // body nor the action in the head is part of it.
    final headings = find.semantics
        .byPredicate(
          (node) => node.flagsCollection.isHeader || node.headingLevel > 0,
        )
        .evaluate();
    expect(headings.map((n) => n.label), ['Ultimo progetto']);
    semantics.dispose();
  });

  testWidgets('lit, the heading node keeps the hint «Novità da guardare» in '
      'the semantics tree (not a proof for Orca)', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, lit: true);

    // The same node carries the role and the hint: becoming a heading must
    // not take the hint out of the tree, which is what TalkBack reads.
    //
    // This is the framework's tree, not what a screen reader gets. On Linux
    // the GTK embedder forwards neither `hint` nor the live region
    // (fl_view_accessible.cc: label, value, flags, actions), so to Orca a
    // lit widget and an unlit one are the same «Ultimo progetto,
    // intestazione»: there the light is still colour alone (WCAG 1.4.1).
    // The label below is all Orca hears.
    expect(title(tester).label, 'Ultimo progetto');
    expect(title(tester).flagsCollection.isHeader, isTrue);
    expect(title(tester).headingLevel, 2);
    expect(title(tester).hint, 'Novità da guardare');
    expect(title(tester).flagsCollection.isLiveRegion, isTrue);

    // Off again: the same node, without the hint.
    final id = tester.getSemantics(find.byKey(TileFrame.titleKey)).id;
    await pump(tester, lit: false);
    expect(tester.getSemantics(find.byKey(TileFrame.titleKey)).id, id);
    expect(title(tester).hint, isEmpty);
    expect(title(tester).flagsCollection.isHeader, isTrue);
    semantics.dispose();
  });
}
