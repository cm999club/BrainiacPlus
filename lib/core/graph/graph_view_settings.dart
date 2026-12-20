/// What the user sets on a graph view and keeps across openings (spec F3
/// §6.6): the panel's filters, colour groups, display and forces, the
/// Vicinato's options and the code map's depth. Pure values with JSON,
/// read tolerantly: a missing or unreadable section takes its defaults,
/// numbers are clamped to the panel's ranges, a version other than 1
/// starts over.
///
/// Not here, on purpose: the search on top and the exploration state (the
/// code graph keeps those for the session only).
library;

import 'package:path/path.dart' as p;

import 'graph_query.dart';

/// A closed range of a setting, as the panel's sliders show it.
typedef SettingRange<T extends num> = ({T min, T max});

double _double(Object? v, double fallback, SettingRange<double> range) =>
    v is num && v.isFinite
    ? v.toDouble().clamp(range.min, range.max).toDouble()
    : fallback;

int _int(Object? v, int fallback, SettingRange<int> range) =>
    v is num && v.isFinite ? v.round().clamp(range.min, range.max) : fallback;

bool _bool(Object? v, bool fallback) => v is bool ? v : fallback;

Map<String, Object?>? _section(Object? v) =>
    v is Map ? v.cast<String, Object?>() : null;

bool _listEquals<T>(List<T>? a, List<T>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Which graph some settings belong to: the assistant's memory (one, in
/// the app's preferences) or the code of one project (in
/// `<project>/.brainiac/graph.json`, so a filter written on one project
/// does not follow the user to the others, like Obsidian's per-vault
/// `.obsidian/graph.json`).
class GraphSettingsScope {
  const GraphSettingsScope.memory() : projectPath = null;

  /// [projectPath] is normalised: `/a/b/` and `/a/b` are one scope.
  GraphSettingsScope.code(String projectPath)
    : projectPath = p.normalize(projectPath);

  /// Null for the memory.
  final String? projectPath;

  bool get isMemory => projectPath == null;

  /// The fields a query of this graph knows: a filter is valid or not by
  /// these.
  Set<String> get queryFields =>
      isMemory ? QueryFields.memory : QueryFields.code;

  @override
  bool operator ==(Object other) =>
      other is GraphSettingsScope && other.projectPath == projectPath;

  @override
  int get hashCode => projectPath.hashCode;

  @override
  String toString() => isMemory
      ? 'GraphSettingsScope.memory()'
      : 'GraphSettingsScope.code($projectPath)';
}

/// The panel's «Filtri»: they take nodes out, before the scope.
class GraphFilters {
  const GraphFilters({
    this.query = '',
    this.orphans = true,
    this.tests = false,
    this.docs = false,
    this.libraries = false,
    this.platforms = false,
  });

  /// «Filtra»: only the nodes it takes stay; empty = all. Always a valid
  /// query (an invalid one is never kept nor saved).
  final String query;

  /// «Orfani»: off takes out the nodes without edges to nodes that stay.
  final bool orphans;

  /// Code only: «Test», «Documenti», «Librerie».
  final bool tests;
  final bool docs;
  final bool libraries;

  /// Code only, «Piattaforme»: a Flutter project's platform folders.
  final bool platforms;

  GraphFilters copyWith({
    String? query,
    bool? orphans,
    bool? tests,
    bool? docs,
    bool? libraries,
    bool? platforms,
  }) => GraphFilters(
    query: query ?? this.query,
    orphans: orphans ?? this.orphans,
    tests: tests ?? this.tests,
    docs: docs ?? this.docs,
    libraries: libraries ?? this.libraries,
    platforms: platforms ?? this.platforms,
  );

  Map<String, Object?> toJson() => {
    'query': query,
    'orphans': orphans,
    'tests': tests,
    'docs': docs,
    'libraries': libraries,
    'platforms': platforms,
  };

  static GraphFilters _fromJson(Object? json, GraphSettingsScope scope) {
    final m = _section(json);
    if (m == null) return const GraphFilters();
    const d = GraphFilters();
    final raw = m['query'];
    final query =
        raw is String &&
            GraphQuery.parse(raw, fields: scope.queryFields).isValid
        ? raw
        : d.query;
    final orphans = _bool(m['orphans'], d.orphans);
    // La memoria non ha test, documenti, librerie né piattaforme.
    if (scope.isMemory) return GraphFilters(query: query, orphans: orphans);
    return GraphFilters(
      query: query,
      orphans: orphans,
      tests: _bool(m['tests'], d.tests),
      docs: _bool(m['docs'], d.docs),
      libraries: _bool(m['libraries'], d.libraries),
      platforms: _bool(m['platforms'], d.platforms),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GraphFilters &&
      other.query == query &&
      other.orphans == orphans &&
      other.tests == tests &&
      other.docs == docs &&
      other.libraries == libraries &&
      other.platforms == platforms;

  @override
  int get hashCode =>
      Object.hash(query, orphans, tests, docs, libraries, platforms);
}

/// A colour group: the nodes [query] takes are painted [argb]. The first
/// group that takes a node wins.
class GraphGroup {
  const GraphGroup({
    required this.query,
    required this.argb,
    this.enabled = true,
    this.name,
  });

  /// At most this many groups (spec §6.4); more are cut when read.
  static const maxCount = 12;

  final String query;

  /// Opaque: the alpha byte is not saved.
  final int argb;

  /// Off (a tap on the legend) keeps the group without painting it.
  final bool enabled;

  /// The preset's name for the legend («fallite»); null for a group the
  /// user wrote, which the legend shows by its query.
  final String? name;

  static final _hex = RegExp(r'^#([0-9a-fA-F]{6})$');

  /// `#RRGGBB` (any case) as an opaque ARGB, or null.
  static int? parseColor(Object? v) {
    final m = v is String ? _hex.firstMatch(v) : null;
    return m == null ? null : 0xFF000000 | int.parse(m.group(1)!, radix: 16);
  }

  /// [argb] as `#RRGGBB`, upper case, without alpha.
  static String formatColor(int argb) =>
      '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  GraphGroup copyWith({
    String? query,
    int? argb,
    bool? enabled,
    String? Function()? name,
  }) => GraphGroup(
    query: query ?? this.query,
    argb: argb ?? this.argb,
    enabled: enabled ?? this.enabled,
    name: name == null ? this.name : name(),
  );

  Map<String, Object?> toJson() => {
    'query': query,
    'color': formatColor(argb),
    'enabled': enabled,
    if (name != null) 'name': name,
  };

  /// Null when the entry is no map, has no query or no readable colour.
  static GraphGroup? _fromJson(Object? json) {
    final m = _section(json);
    final query = m?['query'];
    final argb = parseColor(m?['color']);
    if (query is! String || argb == null) return null;
    final name = m!['name'];
    return GraphGroup(
      query: query,
      argb: argb,
      enabled: _bool(m['enabled'], true),
      name: name is String ? name : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GraphGroup &&
      other.query == query &&
      other.argb == argb &&
      other.enabled == enabled &&
      other.name == name;

  @override
  int get hashCode => Object.hash(query, argb, enabled, name);
}

/// The panel's «Display»: paint only, the layout never restarts for it.
class GraphDisplay {
  const GraphDisplay({
    this.arrows = true,
    this.textFade = 0,
    this.nodeSize = 1,
    this.linkThickness = 1,
    this.runs = true,
  });

  static const SettingRange<double> textFadeRange = (min: -2.0, max: 2.0);
  static const SettingRange<double> nodeSizeRange = (min: 0.5, max: 2.0);
  static const SettingRange<double> linkThicknessRange = (min: 0.5, max: 3.0);

  /// «Frecce».
  final bool arrows;

  /// «Soglia del testo»: the label fade threshold moves by `2^textFade`.
  final double textFade;

  /// «Dimensione dei nodi», a radius multiplier.
  final double nodeSize;

  /// «Spessore dei collegamenti», an edge width multiplier.
  final double linkThickness;

  /// «Esecuzioni sui file» (code only, F4 spec §5.1): the ring and the
  /// badge on the files agents' runs wrote. On when not saved: the `v`
  /// stays 1.
  final bool runs;

  GraphDisplay copyWith({
    bool? arrows,
    double? textFade,
    double? nodeSize,
    double? linkThickness,
    bool? runs,
  }) => GraphDisplay(
    arrows: arrows ?? this.arrows,
    textFade: textFade ?? this.textFade,
    nodeSize: nodeSize ?? this.nodeSize,
    linkThickness: linkThickness ?? this.linkThickness,
    runs: runs ?? this.runs,
  );

  Map<String, Object?> toJson() => {
    'arrows': arrows,
    'textFade': textFade,
    'nodeSize': nodeSize,
    'linkThickness': linkThickness,
    'runs': runs,
  };

  static GraphDisplay _fromJson(Object? json) {
    final m = _section(json);
    const d = GraphDisplay();
    if (m == null) return d;
    return GraphDisplay(
      arrows: _bool(m['arrows'], d.arrows),
      textFade: _double(m['textFade'], d.textFade, textFadeRange),
      nodeSize: _double(m['nodeSize'], d.nodeSize, nodeSizeRange),
      linkThickness: _double(
        m['linkThickness'],
        d.linkThickness,
        linkThicknessRange,
      ),
      runs: _bool(m['runs'], d.runs),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GraphDisplay &&
      other.arrows == arrows &&
      other.textFade == textFade &&
      other.nodeSize == nodeSize &&
      other.linkThickness == linkThickness &&
      other.runs == runs;

  @override
  int get hashCode =>
      Object.hash(arrows, textFade, nodeSize, linkThickness, runs);
}

/// The panel's «Forze», on the running layout. The defaults are
/// `ForceLayoutParams`'s: gravity 0.05, charge −30, automatic link
/// strength (d3's 1 / min degree), link distance 30.
class GraphForces {
  const GraphForces({
    this.center = 0.05,
    this.repel = 30,
    this.linkStrength,
    this.linkDistance = 30,
  });

  static const SettingRange<double> centerRange = (min: 0.0, max: 0.3);
  static const SettingRange<double> repelRange = (min: 5.0, max: 150.0);
  static const SettingRange<double> linkStrengthRange = (min: 0.05, max: 1.0);
  static const SettingRange<double> linkDistanceRange = (min: 10.0, max: 200.0);

  /// «Forza centrale» → gravity.
  final double center;

  /// «Repulsione» r → charge −r.
  final double repel;

  /// «Forza dei collegamenti»; null = «Automatica».
  final double? linkStrength;

  /// «Distanza dei collegamenti».
  final double linkDistance;

  GraphForces copyWith({
    double? center,
    double? repel,
    double? Function()? linkStrength,
    double? linkDistance,
  }) => GraphForces(
    center: center ?? this.center,
    repel: repel ?? this.repel,
    linkStrength: linkStrength == null ? this.linkStrength : linkStrength(),
    linkDistance: linkDistance ?? this.linkDistance,
  );

  Map<String, Object?> toJson() => {
    'center': center,
    'repel': repel,
    'linkStrength': linkStrength,
    'linkDistance': linkDistance,
  };

  static GraphForces _fromJson(Object? json) {
    final m = _section(json);
    const d = GraphForces();
    if (m == null) return d;
    final strength = m['linkStrength'];
    return GraphForces(
      center: _double(m['center'], d.center, centerRange),
      repel: _double(m['repel'], d.repel, repelRange),
      linkStrength: strength is num && strength.isFinite
          ? _double(strength, 1, linkStrengthRange)
          : null,
      linkDistance: _double(
        m['linkDistance'],
        d.linkDistance,
        linkDistanceRange,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GraphForces &&
      other.center == center &&
      other.repel == repel &&
      other.linkStrength == linkStrength &&
      other.linkDistance == linkDistance;

  @override
  int get hashCode => Object.hash(center, repel, linkStrength, linkDistance);
}

/// The Vicinato's options (local graph, spec §5).
class GraphLocalSettings {
  const GraphLocalSettings({
    this.depth = 1,
    this.incoming = true,
    this.outgoing = true,
    this.neighbourLinks = true,
  });

  static const SettingRange<int> depthRange = (min: 1, max: 3);

  /// «Profondità».
  final int depth;

  /// «Entranti», «Uscenti», «Tra vicini».
  final bool incoming;
  final bool outgoing;
  final bool neighbourLinks;

  GraphLocalSettings copyWith({
    int? depth,
    bool? incoming,
    bool? outgoing,
    bool? neighbourLinks,
  }) => GraphLocalSettings(
    depth: depth ?? this.depth,
    incoming: incoming ?? this.incoming,
    outgoing: outgoing ?? this.outgoing,
    neighbourLinks: neighbourLinks ?? this.neighbourLinks,
  );

  Map<String, Object?> toJson() => {
    'depth': depth,
    'incoming': incoming,
    'outgoing': outgoing,
    'neighbourLinks': neighbourLinks,
  };

  static GraphLocalSettings _fromJson(Object? json) {
    final m = _section(json);
    const d = GraphLocalSettings();
    if (m == null) return d;
    return GraphLocalSettings(
      depth: _int(m['depth'], d.depth, depthRange),
      incoming: _bool(m['incoming'], d.incoming),
      outgoing: _bool(m['outgoing'], d.outgoing),
      neighbourLinks: _bool(m['neighbourLinks'], d.neighbourLinks),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GraphLocalSettings &&
      other.depth == depth &&
      other.incoming == incoming &&
      other.outgoing == outgoing &&
      other.neighbourLinks == neighbourLinks;

  @override
  int get hashCode => Object.hash(depth, incoming, outgoing, neighbourLinks);
}

/// Everything a graph view remembers, for one [GraphSettingsScope].
class GraphViewSettings {
  const GraphViewSettings({
    this.panelOpen = false,
    this.filters = const GraphFilters(),
    this.groups,
    this.display = const GraphDisplay(),
    this.forces = const GraphForces(),
    this.local = const GraphLocalSettings(),
    this.codeMapDepth = 1,
  });

  /// The defaults of [scope]. They are the same values for both scopes:
  /// what differs is what [groups] null means (see there).
  factory GraphViewSettings.defaultsFor(GraphSettingsScope scope) =>
      const GraphViewSettings();

  /// The file format; another `v` reads as the defaults.
  static const version = 1;

  static const SettingRange<int> codeMapDepthRange = (min: 1, max: 2);

  /// Whether the floating panel is open.
  final bool panelOpen;

  final GraphFilters filters;

  /// The colour groups, in order (the first that takes a node wins), at
  /// most [GraphGroup.maxCount]. Null = not chosen yet, the scope's
  /// default: no groups for the memory (its type colours say enough),
  /// «Per area» for the code, computed by its screen from the folders and
  /// not written down until the user changes something.
  final List<GraphGroup>? groups;

  final GraphDisplay display;
  final GraphForces forces;
  final GraphLocalSettings local;

  /// The code map's Vicinato depth, the «1|2» chip (code only).
  final int codeMapDepth;

  GraphViewSettings copyWith({
    bool? panelOpen,
    GraphFilters? filters,
    List<GraphGroup>? Function()? groups,
    GraphDisplay? display,
    GraphForces? forces,
    GraphLocalSettings? local,
    int? codeMapDepth,
  }) => GraphViewSettings(
    panelOpen: panelOpen ?? this.panelOpen,
    filters: filters ?? this.filters,
    groups: groups == null ? this.groups : groups(),
    display: display ?? this.display,
    forces: forces ?? this.forces,
    local: local ?? this.local,
    codeMapDepth: codeMapDepth ?? this.codeMapDepth,
  );

  Map<String, Object?> toJson() => {
    'v': version,
    'panelOpen': panelOpen,
    'filters': filters.toJson(),
    if (groups != null) 'groups': [for (final g in groups!) g.toJson()],
    'display': display.toJson(),
    'forces': forces.toJson(),
    'local': local.toJson(),
    'codeMap': {'depth': codeMapDepth},
  };

  /// Reads [json] for [scope]; never throws. See the library comment for
  /// the rules; the memory ignores the code-only fields.
  factory GraphViewSettings.fromJson(Object? json, GraphSettingsScope scope) {
    final m = _section(json);
    if (m == null || m['v'] != version) {
      return GraphViewSettings.defaultsFor(scope);
    }
    final rawGroups = m['groups'];
    return GraphViewSettings(
      panelOpen: _bool(m['panelOpen'], false),
      filters: GraphFilters._fromJson(m['filters'], scope),
      groups: rawGroups is List
          ? List.unmodifiable(
              rawGroups
                  .map(GraphGroup._fromJson)
                  .whereType<GraphGroup>()
                  .take(GraphGroup.maxCount),
            )
          : null,
      display: GraphDisplay._fromJson(m['display']),
      forces: GraphForces._fromJson(m['forces']),
      local: GraphLocalSettings._fromJson(m['local']),
      codeMapDepth: scope.isMemory
          ? 1
          : _int(_section(m['codeMap'])?['depth'], 1, codeMapDepthRange),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GraphViewSettings &&
      other.panelOpen == panelOpen &&
      other.filters == filters &&
      _listEquals(other.groups, groups) &&
      other.display == display &&
      other.forces == forces &&
      other.local == local &&
      other.codeMapDepth == codeMapDepth;

  @override
  int get hashCode => Object.hash(
    panelOpen,
    filters,
    groups == null ? null : Object.hashAll(groups!),
    display,
    forces,
    local,
    codeMapDepth,
  );
}
