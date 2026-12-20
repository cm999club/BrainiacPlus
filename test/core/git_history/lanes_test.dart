import 'package:brainiac_plus/core/git_history/history_log.dart';
import 'package:brainiac_plus/core/git_history/lanes.dart';
import 'package:flutter_test/flutter_test.dart';

HistoryCommit _c(String sha, [List<String> parents = const []]) =>
    HistoryCommit(
      sha: sha,
      parents: parents,
      authorName: 'a',
      authorEmail: 'a@b',
      when: DateTime(2026),
      subject: sha,
      refs: const [],
    );

List<String> _edges(LaneRow r) => [
  for (final e in r.edges) '${e.from}>${e.to}',
];

void main() {
  test('linear history stays in lane 0, width 1', () {
    final rows = computeLanes([
      _c('C', ['B']),
      _c('B', ['A']),
      _c('A'),
    ]);
    expect(rows.map((r) => r.lane), [0, 0, 0]);
    expect(rows.map((r) => r.width), [1, 1, 1]);
    expect(_edges(rows[0]), ['0>0']);
    expect(_edges(rows[1]), ['0>0']);
    expect(_edges(rows[2]), isEmpty);
    expect(rows.every((r) => r.joins.isEmpty), isTrue);
  });

  test('branch and merge: side lane opens at the merge, joins at the fork', () {
    final rows = computeLanes([
      _c('M', ['B', 'S']),
      _c('S', ['A']),
      _c('B', ['A']),
      _c('A'),
    ]);
    expect(rows.map((r) => r.lane), [0, 1, 0, 0]);
    expect(_edges(rows[0]), ['0>0', '0>1']);
    expect(rows[0].width, 2);
    expect(_edges(rows[1]), ['0>0', '1>1']);
    expect(_edges(rows[2]), ['0>0', '1>1']);
    expect(rows[3].joins, [1]);
    expect(_edges(rows[3]), isEmpty);
    expect(rows[3].width, 2);
  });

  test('two tips on different branches start in lanes 0 and 1', () {
    final rows = computeLanes([
      _c('X', ['A']),
      _c('Y', ['A']),
      _c('A'),
    ]);
    expect(rows.map((r) => r.lane), [0, 1, 0]);
    expect(rows[2].joins, [1]);
  });

  test('a parent outside the page keeps its lane open', () {
    final rows = computeLanes([
      _c('C', ['Z']),
    ]);
    expect(_edges(rows.single), ['0>0']);
  });

  test('colours stay along a lane and differ between lanes', () {
    final rows = computeLanes([
      _c('M', ['B', 'S']),
      _c('S', ['A']),
      _c('B', ['A']),
      _c('A'),
    ]);
    final side = rows[0].edges.firstWhere((e) => e.to == 1).color;
    expect(rows[1].color, side);
    expect(rows[0].color, isNot(side));
    expect(rows[2].color, rows[0].color);
  });

  test('a merge into a lane that passes by keeps that lane going', () {
    final rows = computeLanes([
      _c('X', ['A']),
      _c('M', ['B', 'A']),
      _c('B', ['A']),
      _c('A'),
    ]);
    expect(rows[1].lane, 1);
    expect(_edges(rows[1]), ['0>0', '1>0', '1>1']);
  });

  test('a freed lane is reused by a later branch', () {
    final rows = computeLanes([
      _c('M', ['B', 'S']),
      _c('S', ['A']),
      _c('B', ['A']),
      _c('A', ['R']),
      _c('T', ['R']),
      _c('R'),
    ]);
    expect(rows[4].lane, 1);
  });
}
