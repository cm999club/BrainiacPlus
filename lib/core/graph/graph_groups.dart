/// Colour groups over a graph's nodes (spec F3 §6.4): the first group that
/// takes a node paints it, and while any group paints, the rest goes
/// neutral. Groups change styles only, never the layout. Pure Dart.
library;

import 'dart:typed_data';

import 'graph_query.dart';
import 'graph_view_settings.dart';

/// A named set of groups the panel's «Preset ▾» offers; choosing one
/// replaces the groups.
class GraphGroupPreset {
  const GraphGroupPreset({required this.name, required this.groups});

  /// «Per esito».
  final String name;
  final List<GraphGroup> groups;
}

/// Whether [group] can paint, on or off: its query is valid for [fields]
/// and not empty (an empty query would take every node; a new group starts
/// empty and paints nothing until written). A group that cannot paint is
/// skipped and stays out of the legend.
bool isLiveGroup(GraphGroup group, Set<String> fields) {
  final query = GraphQuery.parse(group.query, fields: fields);
  return query.isValid && !query.isEmpty;
}

/// Per node of [graph], the index in [groups] of the first group that is
/// on, can paint and takes the node, or −1. Null when no group is on and
/// able to paint: then the type colours stay, nothing goes neutral.
Int32List? groupWinners(List<GraphGroup> groups, QueryableGraph graph) {
  final n = graph.nodeCount;
  Int32List? out;
  for (var k = 0; k < groups.length; k++) {
    final group = groups[k];
    if (!group.enabled) continue;
    final query = GraphQuery.parse(group.query, fields: graph.fields);
    if (!query.isValid || query.isEmpty) continue;
    final winners = out ??= Int32List(n)..fillRange(0, n, -1);
    final taken = evaluate(query, graph);
    for (var i = 0; i < n; i++) {
      if (winners[i] < 0 && taken[i] == 1) winners[i] = k;
    }
  }
  return out;
}

/// [groupWinners], remembered for the last groups and graph it was asked
/// about: equal groups (by value, a new list too) on the same graph
/// instance give the same result, without a pass over every node.
///
/// A code graph's time-lapse asks at every step, up to 10 a second, with
/// the same groups and the same query while no group names the runs; only
/// the units of the step's view change (`codeUnitWinners`). Another graph
/// instance (the runs on the files changed, the sources were read again)
/// is always evaluated again. The result is shared: read it, never write
/// it.
class GroupWinnersMemo {
  List<GraphGroup>? _groups;
  QueryableGraph? _graph;
  Int32List? _winners;

  Int32List? of(List<GraphGroup> groups, QueryableGraph graph) {
    if (identical(graph, _graph) && _sameGroups(groups, _groups)) {
      return _winners;
    }
    _groups = groups;
    _graph = graph;
    return _winners = groupWinners(groups, graph);
  }

  static bool _sameGroups(List<GraphGroup> a, List<GraphGroup>? b) {
    if (identical(a, b)) return true;
    if (b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// How the legend names [group]: its preset's name, else its query cut to
/// 24 characters.
String groupLabel(GraphGroup group) {
  const max = 24;
  final name = group.name;
  if (name != null && name.isNotEmpty) return name;
  final query = group.query.trim();
  return query.length <= max ? query : '${query.substring(0, max - 1)}…';
}
