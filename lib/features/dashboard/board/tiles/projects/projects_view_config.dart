// Le scelte del widget «Progetti» (spec 2026-10-26-dashboard-board §6.2):
// griglia o lista, l'ordine e la densità, salvate nella `config` del widget;
// e come si ordinano e si cercano i progetti. Dart puro.

import '../../../../../core/services/project_kind.dart';
import '../../../services/workspace_scanner.dart';

/// Griglia di schede o lista di righe; l'id è il nome (`grid`, `list`).
enum ProjectsLayout {
  grid('Griglia'),
  list('Lista');

  const ProjectsLayout(this.label);

  final String label;
}

/// L'ordine dei progetti; l'id è il nome.
enum ProjectsSort {
  recent('Recenti'),
  name('Nome'),
  kind('Tipo'),
  size('Dimensione'),
  changes('Modifiche');

  const ProjectsSort(this.label);

  final String label;
}

/// Quanto è alta una scheda o una riga; l'id è il nome.
enum ProjectsDensity {
  compact('Compatta'),
  comfortable('Comoda');

  const ProjectsDensity(this.label);

  final String label;
}

/// Le scelte del widget «Progetti». La ricerca non ne fa parte: è del
/// momento, e non si salva.
class ProjectsViewConfig {
  const ProjectsViewConfig({
    this.layout = ProjectsLayout.grid,
    this.sort = ProjectsSort.recent,
    this.density = ProjectsDensity.comfortable,
  });

  /// Quelle della finestra staccata, che non salva nulla.
  static const defaults = ProjectsViewConfig();

  final ProjectsLayout layout;
  final ProjectsSort sort;
  final ProjectsDensity density;

  /// Tollerante campo per campo: un valore sconosciuto (o non una stringa)
  /// vale il suo default, e gli altri restano.
  factory ProjectsViewConfig.fromConfig(Map<String, Object?> config) =>
      ProjectsViewConfig(
        layout: _byName(ProjectsLayout.values, config['view'], defaults.layout),
        sort: _byName(ProjectsSort.values, config['sort'], defaults.sort),
        density: _byName(
          ProjectsDensity.values,
          config['density'],
          defaults.density,
        ),
      );

  Map<String, Object?> toConfig() => {
    'view': layout.name,
    'sort': sort.name,
    'density': density.name,
  };

  ProjectsViewConfig copyWith({
    ProjectsLayout? layout,
    ProjectsSort? sort,
    ProjectsDensity? density,
  }) => ProjectsViewConfig(
    layout: layout ?? this.layout,
    sort: sort ?? this.sort,
    density: density ?? this.density,
  );

  @override
  bool operator ==(Object other) =>
      other is ProjectsViewConfig &&
      other.layout == layout &&
      other.sort == sort &&
      other.density == density;

  @override
  int get hashCode => Object.hash(layout, sort, density);

  static T _byName<T extends Enum>(List<T> values, Object? name, T fallback) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return fallback;
  }
}

/// Whether [p] answers [query]: the query, trimmed, inside its name, its
/// description or the name of its stack, ignoring case. A blank query
/// matches every project. [what]: what the project is, in words.
bool matchesQuery(
  WorkspaceProject p,
  String query, {
  String Function(WorkspaceProject p) what = _stackOf,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return [
    p.title,
    p.name,
    p.description ?? '',
    p.kind.displayName,
    what(p),
  ].any((field) => field.toLowerCase().contains(q));
}

String _stackOf(WorkspaceProject p) => p.kind.displayName;

/// [projects] that match [query] ([matchesQuery]), in the order of [sort].
///
/// - `recent`: the latest [activity] first, then the projects without
///   activity by name;
/// - `name`: A to Z, ignoring case;
/// - `kind`: by [what] it is (the name of the stack), then by name;
/// - `size` and `changes`: the largest of [sizes] or [changes] first, the
///   unknown ones (null or absent) last, by name.
///
/// Ties always fall back to the name, then to the path, so the order is the
/// same on every build.
List<WorkspaceProject> arrangeProjects(
  List<WorkspaceProject> projects, {
  required ProjectsSort sort,
  required String query,
  required Map<String, DateTime> activity,
  required Map<String, int?> sizes,
  required Map<String, int?> changes,
  String Function(WorkspaceProject p) what = _stackOf,
}) {
  int byName(WorkspaceProject a, WorkspaceProject b) {
    final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    if (c != 0) return c;
    final exact = a.name.compareTo(b.name);
    return exact != 0 ? exact : a.path.compareTo(b.path);
  }

  /// Known values first, in [order]; two unknown ones tie.
  int knownFirst<T>(T? x, T? y, int Function(T x, T y) order) {
    if (x != null && y != null) return order(x, y);
    if (x != null) return -1;
    if (y != null) return 1;
    return 0;
  }

  int compare(WorkspaceProject a, WorkspaceProject b) {
    final c = switch (sort) {
      ProjectsSort.recent => knownFirst(
        activity[a.path],
        activity[b.path],
        (x, y) => y.compareTo(x),
      ),
      ProjectsSort.name => 0,
      ProjectsSort.kind => what(
        a,
      ).toLowerCase().compareTo(what(b).toLowerCase()),
      ProjectsSort.size => knownFirst(
        sizes[a.path],
        sizes[b.path],
        (x, y) => y.compareTo(x),
      ),
      ProjectsSort.changes => knownFirst(
        changes[a.path],
        changes[b.path],
        (x, y) => y.compareTo(x),
      ),
    };
    return c != 0 ? c : byName(a, b);
  }

  return [
    for (final p in projects)
      if (matchesQuery(p, query, what: what)) p,
  ]..sort(compare);
}
