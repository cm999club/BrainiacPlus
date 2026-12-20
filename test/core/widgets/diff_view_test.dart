import 'package:brainiac_plus/core/widgets/diff_view.dart';
import 'package:brainiac_plus/core/utils/line_diff.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

List<DiffLine> same(int n, [String prefix = 'riga']) => [
  for (var i = 0; i < n; i++) DiffLine(DiffOp.same, '$prefix $i'),
];

Future<void> show(WidgetTester t, List<DiffLine> lines) => t.pumpWidget(
  MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: DiffView(lines))),
  ),
);

void main() {
  group('DiffView', () {
    testWidgets('folds a run of more than three unchanged lines', (t) async {
      await show(t, [...same(10), const DiffLine(DiffOp.added, 'ultima')]);

      expect(find.text('… 10 righe invariate'), findsOneWidget);
      expect(find.text('riga 3'), findsNothing);
      expect(find.text('ultima'), findsOneWidget);
    });

    testWidgets('three unchanged lines or fewer stay visible', (t) async {
      await show(t, [...same(3), const DiffLine(DiffOp.removed, 'tolta')]);

      expect(find.textContaining('invariate'), findsNothing);
      expect(find.text('riga 0'), findsOneWidget);
      expect(find.text('riga 2'), findsOneWidget);
    });

    testWidgets('four is already a fold', (t) async {
      await show(t, [...same(4), const DiffLine(DiffOp.added, 'x')]);

      expect(find.text('… 4 righe invariate'), findsOneWidget);
    });

    testWidgets('each run folds on its own, between the changes', (t) async {
      await show(t, [
        ...same(5, 'a'),
        const DiffLine(DiffOp.removed, 'vecchia'),
        const DiffLine(DiffOp.added, 'nuova'),
        ...same(7, 'b'),
      ]);

      expect(find.text('… 5 righe invariate'), findsOneWidget);
      expect(find.text('… 7 righe invariate'), findsOneWidget);
      expect(find.text('vecchia'), findsOneWidget);
      expect(find.text('nuova'), findsOneWidget);
    });

    testWidgets('tapping a fold shows its lines, and only its lines', (
      t,
    ) async {
      await show(t, [
        ...same(5, 'a'),
        const DiffLine(DiffOp.added, 'nuova'),
        ...same(6, 'b'),
      ]);

      await t.tap(find.text('… 5 righe invariate'));
      await t.pump();

      expect(find.text('… 5 righe invariate'), findsNothing);
      expect(find.text('a 0'), findsOneWidget);
      expect(find.text('a 4'), findsOneWidget);
      expect(find.text('… 6 righe invariate'), findsOneWidget);
      expect(find.text('b 0'), findsNothing);
    });

    testWidgets('a fold is a real tap target: tall enough, and the whole '
        'row answers', (t) async {
      await show(t, [...same(5), const DiffLine(DiffOp.added, 'x')]);

      final fold = find.byKey(const ValueKey('diff-fold-0'));
      expect(t.getSize(fold).height, greaterThanOrEqualTo(32));

      // Far from the words, at the right edge of the row.
      final edge = t.getTopRight(fold) + const Offset(-6, 16);
      await t.tapAt(edge);
      await t.pump();
      expect(find.text('… 5 righe invariate'), findsNothing);
      expect(find.text('riga 0'), findsOneWidget);
    });

    testWidgets('added and removed rows keep the keys the proposal tests '
        'look for', (t) async {
      await show(t, [
        const DiffLine(DiffOp.removed, 'a'),
        const DiffLine(DiffOp.removed, 'b'),
        const DiffLine(DiffOp.added, 'c'),
      ]);

      expect(find.byKey(const Key('diff-removed')), findsNWidgets(2));
      expect(find.byKey(const Key('diff-added')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('diff-added')),
          matching: find.text('c'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a different diff starts folded again', (t) async {
      await show(t, [...same(5), const DiffLine(DiffOp.added, 'x')]);
      await t.tap(find.text('… 5 righe invariate'));
      await t.pump();
      expect(find.text('riga 0'), findsOneWidget);

      await show(t, [...same(6), const DiffLine(DiffOp.added, 'y')]);

      expect(find.text('… 6 righe invariate'), findsOneWidget);
      expect(find.text('riga 0'), findsNothing);
    });

    testWidgets('nothing to show is an empty box, not an error', (t) async {
      await show(t, const []);

      expect(find.byType(DiffView), findsOneWidget);
      expect(find.textContaining('invariate'), findsNothing);
    });
  });

  group('textDiff', () {
    List<String> ops(List<DiffLine> d) => [
      for (final l in d) '${l.op.name}:${l.text}',
    ];

    test('an empty side is all added or all removed, never a phantom blank '
        'line', () {
      expect(ops(textDiff('', 'a\nb\n')), ['added:a', 'added:b']);
      expect(ops(textDiff('a\nb\n', '')), ['removed:a', 'removed:b']);
      expect(textDiff('', ''), isEmpty);
      expect(textDiff('  \n', ' \n'), isEmpty);
    });

    test('trailing newlines are not compared', () {
      expect(ops(textDiff('a\nb', 'a\nb\n\n')), ['same:a', 'same:b']);
    });

    test('otherwise the line diff', () {
      expect(ops(textDiff('a\nb\nc', 'a\nx\nc')), [
        'same:a',
        'removed:b',
        'added:x',
        'same:c',
      ]);
    });
  });
}
