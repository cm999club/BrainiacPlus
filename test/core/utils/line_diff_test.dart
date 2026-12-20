import 'package:brainiac_plus/core/utils/line_diff.dart';
import 'package:flutter_test/flutter_test.dart';

String show(List<DiffLine> d) => d
    .map(
      (l) =>
          '${switch (l.op) {
            DiffOp.same => ' ',
            DiffOp.added => '+',
            DiffOp.removed => '-',
          }}${l.text}',
    )
    .join('|');

void main() {
  test(
    'identical → all same',
    () => expect(show(lineDiff('a\nb', 'a\nb')), ' a| b'),
  );
  test(
    'one line changed',
    () => expect(show(lineDiff('a\nb\nc', 'a\nB\nc')), ' a|-b|+B| c'),
  );
  test('added at the end', () => expect(show(lineDiff('a', 'a\nb')), ' a|+b'));
  test('from empty', () => expect(show(lineDiff('', 'a')), '-|+a'));
  test('removed in the middle keeps the order of the rest', () {
    expect(show(lineDiff('a\nb\nc\nd', 'a\nd')), ' a|-b|-c| d');
  });
  test('huge inputs fall back to remove-all/add-all', () {
    final a = List.generate(1000, (i) => 'a$i').join('\n');
    final b = List.generate(1000, (i) => 'b$i').join('\n');
    final d = lineDiff(a, b);
    expect(d.where((l) => l.op == DiffOp.removed), hasLength(1000));
    expect(d.where((l) => l.op == DiffOp.added), hasLength(1000));
  });
  test('a long README with a region put on top diffs as the region only', () {
    // 640 × 654 lines is past the cap: the common tail must not count.
    final readme = List.generate(640, (i) => 'line $i').join('\n');
    final region = List.generate(14, (i) => 'brand $i').join('\n');
    final d = lineDiff(readme, '$region\n$readme');
    expect(d.where((l) => l.op == DiffOp.added), hasLength(14));
    expect(d.where((l) => l.op == DiffOp.removed), isEmpty);
    expect(d.where((l) => l.op == DiffOp.same), hasLength(640));
    expect(d.take(14).map((l) => l.text), [
      for (var i = 0; i < 14; i++) 'brand $i',
    ]);
    expect(d.last.text, 'line 639');
  });
  test('a region replaced in the middle of a long text: only it changes', () {
    final top = [for (var i = 0; i < 400; i++) 't$i'];
    final bottom = [for (var i = 0; i < 400; i++) 'b$i'];
    final before = [...top, 'old1', 'old2', ...bottom].join('\n');
    final after = [...top, 'new1', 'new2', 'new3', ...bottom].join('\n');
    final d = lineDiff(before, after);
    expect(d, hasLength(805));
    expect(
      show(d.where((l) => l.op != DiffOp.same).toList()),
      '-old1|-old2|+new1|+new2|+new3',
    );
    expect(d[399].text, 't399');
    expect(d[400].text, 'old1');
    expect(d[405].text, 'b0');
  });
  test('the same line at both ends is not counted twice', () {
    expect(show(lineDiff('x\nx', 'x')), ' x|-x');
    expect(show(lineDiff('x', 'x\nx')), ' x|+x');
    expect(show(lineDiff('a\nb\na', 'a')), ' a|-b|-a');
  });
}
