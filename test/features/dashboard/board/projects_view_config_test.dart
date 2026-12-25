// The «Progetti» widget's choices (spec 2026-10-26-dashboard-board §6.2):
// what its config keeps, and how the projects are ordered and searched.
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/projects/projects_view_config.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:flutter_test/flutter_test.dart';

const _beta = WorkspaceProject(
  name: 'beta',
  path: '/ws/beta',
  description: 'Gioco 2D',
  hasLib: true,
  kind: ProjectKind.flutter,
);
const _alpha = WorkspaceProject(
  name: 'Alpha',
  path: '/ws/alpha',
  hasLib: false,
  kind: ProjectKind.python,
);
const _gamma = WorkspaceProject(
  name: 'gamma',
  path: '/ws/gamma',
  hasLib: true,
  kind: ProjectKind.flutter,
);
const _delta = WorkspaceProject(
  name: 'delta',
  path: '/ws/delta',
  hasLib: false,
  kind: ProjectKind.node,
);

const _all = [_beta, _alpha, _gamma, _delta];

/// The names of [_all] in the order [arrangeProjects] gives them.
List<String> _arranged({
  required ProjectsSort sort,
  String query = '',
  Map<String, DateTime> activity = const {},
  Map<String, int?> sizes = const {},
  Map<String, int?> changes = const {},
}) => [
  for (final p in arrangeProjects(
    _all,
    sort: sort,
    query: query,
    activity: activity,
    sizes: sizes,
    changes: changes,
  ))
    p.name,
];

void main() {
  test('config round-trips; unknown values fall back field by field', () {
    final config = ProjectsViewConfig.fromConfig({
      'view': 'list',
      'sort': 'bogus',
    });
    expect(config.layout, ProjectsLayout.list);
    expect(config.sort, ProjectsSort.recent);
    expect(config.density, ProjectsDensity.comfortable);
    expect(config.toConfig(), {
      'view': 'list',
      'sort': 'recent',
      'density': 'comfortable',
    });
    expect(ProjectsViewConfig.fromConfig(config.toConfig()), config);
  });

  test('name sorts A→Z ignoring case', () {
    expect(_arranged(sort: ProjectsSort.name), [
      'Alpha',
      'beta',
      'delta',
      'gamma',
    ]);
  });

  test('kind then name', () {
    expect(_arranged(sort: ProjectsSort.kind), [
      'beta',
      'gamma',
      'delta',
      'Alpha',
    ]);
  });

  test('size: biggest first, unknown last by name', () {
    expect(
      _arranged(
        sort: ProjectsSort.size,
        sizes: {'/ws/beta': 300, '/ws/alpha': null, '/ws/gamma': 900},
      ),
      ['gamma', 'beta', 'Alpha', 'delta'],
    );
  });

  test('changes: most first, unknown last', () {
    expect(
      _arranged(
        sort: ProjectsSort.changes,
        changes: {
          '/ws/beta': 2,
          '/ws/gamma': 0,
          '/ws/alpha': 5,
          '/ws/delta': null,
        },
      ),
      ['Alpha', 'beta', 'gamma', 'delta'],
    );
  });

  test('recent: activity first, then name', () {
    expect(
      _arranged(
        sort: ProjectsSort.recent,
        activity: {
          '/ws/beta': DateTime(2026, 10, 26, 9),
          '/ws/delta': DateTime(2026, 10, 26, 8),
        },
      ),
      ['beta', 'delta', 'Alpha', 'gamma'],
    );
  });

  test('search matches name, description and kind, ignoring case', () {
    expect(_arranged(sort: ProjectsSort.name, query: 'GIOCO'), ['beta']);
    expect(_arranged(sort: ProjectsSort.name, query: 'python'), ['Alpha']);
    expect(_arranged(sort: ProjectsSort.name, query: '  '), hasLength(4));
    expect(_arranged(sort: ProjectsSort.name, query: 'zzz'), isEmpty);

    expect(matchesQuery(_beta, 'BETA'), isTrue);
    expect(matchesQuery(_beta, ''), isTrue);
  });

  test('what a project makes is searched and sorted by, when it is given', () {
    const reel = WorkspaceProject(name: 'a', path: '/a', hasLib: false);
    const app = WorkspaceProject(name: 'b', path: '/b', hasLib: true);
    String what(WorkspaceProject p) =>
        p.path == '/a' ? 'Reel o storia' : 'Dart';

    expect(matchesQuery(reel, 'storia', what: what), isTrue);
    expect(matchesQuery(reel, 'storia'), isFalse);
    expect(
      [
        for (final p in arrangeProjects(
          const [reel, app],
          sort: ProjectsSort.kind,
          query: '',
          activity: const {},
          sizes: const {},
          changes: const {},
          what: what,
        ))
          p.name,
      ],
      ['b', 'a'],
    );
  });
}
