import 'package:brainiac_plus/core/widgets/heading_semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a heading says its text, that it is a heading, and its level', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            HeadingSemantics(level: 2, child: Text('Attive')),
            Text('3 automazioni'),
          ],
        ),
      ),
    );

    final heading = tester.getSemantics(find.text('Attive')).getSemanticsData();
    expect(heading.label, 'Attive');
    // Linux (Orca) reads only the flag, Android only the level: both.
    expect(heading.flagsCollection.isHeader, isTrue);
    expect(heading.headingLevel, 2);

    // The line beside it is not swallowed by the heading.
    final beside = tester
        .getSemantics(find.text('3 automazioni'))
        .getSemanticsData();
    expect(beside.label, '3 automazioni');
    expect(beside.flagsCollection.isHeader, isFalse);
    expect(beside.headingLevel, 0);
    semantics.dispose();
  });

  testWidgets('a node of its own: under a Focus that gathers the texts of the '
      'page, the line beside the title is not part of the heading', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Focus(
          child: Column(
            children: [
              HeadingSemantics(level: 1, child: Text('Pagina non trovata')),
              Text('Il collegamento non porta da nessuna parte.'),
            ],
          ),
        ),
      ),
    );

    final headings = find.semantics
        .byPredicate(
          (node) => node.flagsCollection.isHeader || node.headingLevel > 0,
        )
        .evaluate();
    expect(headings.map((n) => n.label), ['Pagina non trovata']);
    final beside = tester
        .getSemantics(find.text('Il collegamento non porta da nessuna parte.'))
        .getSemanticsData();
    expect(beside.label, 'Il collegamento non porta da nessuna parte.');
    expect(beside.flagsCollection.isHeader, isFalse);
    expect(beside.headingLevel, 0);
    semantics.dispose();
  });

  testWidgets('a hint and a live region are said by the heading itself', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: HeadingSemantics(
          level: 2,
          hint: 'Novità da guardare',
          liveRegion: true,
          child: Text('Ultimo progetto'),
        ),
      ),
    );

    final data = tester
        .getSemantics(find.text('Ultimo progetto'))
        .getSemanticsData();
    expect(data.label, 'Ultimo progetto');
    expect(data.hint, 'Novità da guardare');
    expect(data.flagsCollection.isLiveRegion, isTrue);
    expect(data.flagsCollection.isHeader, isTrue);
    expect(data.headingLevel, 2);
    semantics.dispose();
  });

  testWidgets('under something that already flags the header, levelOnly adds '
      'the level to that one node', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Semantics(
          header: true,
          child: const HeadingSemantics.levelOnly(
            level: 1,
            child: Text('Terminale'),
          ),
        ),
      ),
    );

    final headings = find.semantics
        .byPredicate(
          (node) => node.flagsCollection.isHeader || node.headingLevel > 0,
        )
        .evaluate();
    expect(headings, hasLength(1));
    final data = headings.single.getSemanticsData();
    expect(data.label, 'Terminale');
    expect(data.flagsCollection.isHeader, isTrue);
    expect(data.headingLevel, 1);
    semantics.dispose();
  });

  test('a level is 1 to 6', () {
    expect(
      () => HeadingSemantics(level: 0, child: const SizedBox()),
      throwsAssertionError,
    );
    expect(
      () => HeadingSemantics(level: 7, child: const SizedBox()),
      throwsAssertionError,
    );
    expect(
      () => HeadingSemantics.levelOnly(level: 0, child: const SizedBox()),
      throwsAssertionError,
    );
  });
}
