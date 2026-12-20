import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/features/dashboard/providers/recent_projects.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A clock that reads [times] in order, one per stamp.
DateTime Function() _script(List<DateTime> times) {
  var i = 0;
  return () => times[i++];
}

List<String> _paths(List<RecentProject> entries) => [
  for (final e in entries) e.path,
];

Future<List<Object?>> _stored() async {
  final raw = (await SharedPreferences.getInstance()).getString(
    RecentProjectsController.storageKey,
  );
  return jsonDecode(raw!) as List<Object?>;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('stamp moves a path to the front, once', () async {
    final recents = RecentProjectsController(
      now: _script([
        DateTime(2026, 10, 26, 9),
        DateTime(2026, 10, 26, 9, 10),
        DateTime(2026, 10, 26, 9, 20),
      ]),
    );
    addTearDown(recents.dispose);
    await recents.ready;

    await recents.stamp('/a');
    await recents.stamp('/b');
    await recents.stamp('/a');

    expect(_paths(recents.state), ['/a', '/b']);
    expect(recents.state.first.at, DateTime(2026, 10, 26, 9, 20));
  });

  test('keeps at most 20', () async {
    final start = DateTime(2026, 10, 26, 9);
    final recents = RecentProjectsController(
      now: _script([
        for (var i = 0; i <= 20; i++) start.add(Duration(minutes: i)),
      ]),
    );
    addTearDown(recents.dispose);
    await recents.ready;

    for (var i = 0; i <= 20; i++) {
      await recents.stamp('/p$i');
    }

    expect(recents.state, hasLength(RecentProjectsController.maxEntries));
    expect(recents.state.first.path, '/p20');
    expect(recents.state.last.path, '/p1');
  });

  test('round-trips through prefs', () async {
    final first = RecentProjectsController(
      now: () => DateTime(2026, 10, 26, 9, 30),
    );
    addTearDown(first.dispose);
    await first.ready;
    await first.stamp('/a', why: RecentWhy.picked);

    final second = RecentProjectsController();
    addTearDown(second.dispose);
    await second.ready;

    expect(second.state, hasLength(1));
    final only = second.state.single;
    expect(only.path, '/a');
    expect(only.at, DateTime(2026, 10, 26, 9, 30));
    expect(only.why, RecentWhy.picked);
  });

  test('a corrupt value starts empty', () async {
    SharedPreferences.setMockInitialValues({
      RecentProjectsController.storageKey: '[{',
    });
    final recents = RecentProjectsController();
    addTearDown(recents.dispose);

    await recents.ready;

    expect(recents.state, isEmpty);
  });

  test('a stamp before the load is merged with what was saved', () async {
    SharedPreferences.setMockInitialValues({
      RecentProjectsController.storageKey: jsonEncode([
        {'path': '/b', 'at': '2026-10-25T09:00:00.000', 'why': 'opened'},
      ]),
    });
    final recents = RecentProjectsController(
      now: () => DateTime(2026, 10, 26, 10),
    );
    addTearDown(recents.dispose);

    unawaited(recents.stamp('/a'));
    await recents.ready;

    expect(_paths(recents.state), ['/a', '/b']);
    expect(
      [for (final e in await _stored()) (e! as Map)['path']],
      ['/a', '/b'],
    );
  });

  test(
    'the load keeps one entry per path, the newer at, early stamp wins',
    () async {
      SharedPreferences.setMockInitialValues({
        RecentProjectsController.storageKey: jsonEncode([
          {'path': '/a', 'at': '2026-10-25T09:00:00.000', 'why': 'opened'},
          {'path': '/b', 'at': '2026-10-25T08:00:00.000', 'why': 'opened'},
        ]),
      });
      final recents = RecentProjectsController(
        now: () => DateTime(2026, 10, 26, 10),
      );
      addTearDown(recents.dispose);

      unawaited(recents.stamp('/a', why: RecentWhy.picked));
      await recents.ready;

      expect(_paths(recents.state), ['/a', '/b']);
      expect(recents.state.first.at, DateTime(2026, 10, 26, 10));
      expect(recents.state.first.why, RecentWhy.picked);
      final stored = [for (final e in await _stored()) e! as Map];
      expect([for (final e in stored) e['path']], ['/a', '/b']);
      expect(stored.first['at'], '2026-10-26T10:00:00.000');
      expect(stored.first['why'], 'picked');
    },
  );

  test('the load keeps one entry per path, the newer at, saved wins', () async {
    SharedPreferences.setMockInitialValues({
      RecentProjectsController.storageKey: jsonEncode([
        {'path': '/a', 'at': '2026-10-27T09:00:00.000', 'why': 'opened'},
        {'path': '/b', 'at': '2026-10-25T08:00:00.000', 'why': 'opened'},
      ]),
    });
    // A clock behind what was saved (set back, or another machine's).
    final recents = RecentProjectsController(
      now: () => DateTime(2026, 10, 26, 10),
    );
    addTearDown(recents.dispose);

    unawaited(recents.stamp('/a', why: RecentWhy.picked));
    await recents.ready;

    expect(_paths(recents.state), ['/a', '/b']);
    expect(recents.state.first.at, DateTime(2026, 10, 27, 9));
    expect(recents.state.first.why, RecentWhy.opened);
  });

  test('the merged list is capped at 20, the oldest saved ones go', () async {
    final saved = DateTime(2026, 10, 1, 9);
    SharedPreferences.setMockInitialValues({
      RecentProjectsController.storageKey: jsonEncode([
        for (var i = 0; i < RecentProjectsController.maxEntries; i++)
          {
            'path': '/s$i',
            'at': saved.add(Duration(hours: i)).toIso8601String(),
            'why': 'opened',
          },
      ]),
    });
    final recents = RecentProjectsController(
      now: _script([DateTime(2026, 10, 26, 9), DateTime(2026, 10, 26, 9, 5)]),
    );
    addTearDown(recents.dispose);

    unawaited(recents.stamp('/n1'));
    unawaited(recents.stamp('/n2'));
    await recents.ready;

    expect(recents.state, hasLength(RecentProjectsController.maxEntries));
    expect(recents.state.first.path, '/n2');
    expect(recents.state[1].path, '/n1');
    expect(recents.state.last.path, '/s2');
    expect(
      _paths(recents.state),
      isNot(anyOf(contains('/s0'), contains('/s1'))),
    );
    expect(await _stored(), hasLength(RecentProjectsController.maxEntries));
  });

  test(
    'unknown why reads as opened; an entry without a path is dropped',
    () async {
      SharedPreferences.setMockInitialValues({
        RecentProjectsController.storageKey: jsonEncode([
          {'path': '/a', 'at': '2026-10-26T09:00:00.000', 'why': 'teleported'},
          {'at': '2026-10-26T08:00:00.000', 'why': 'opened'},
        ]),
      });
      final recents = RecentProjectsController();
      addTearDown(recents.dispose);

      await recents.ready;

      expect(recents.state, hasLength(1));
      expect(recents.state.single.path, '/a');
      expect(recents.state.single.why, RecentWhy.opened);
    },
  );
}
