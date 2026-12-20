import 'dart:collection';

import 'package:path/path.dart' as p;

import 'knowledge_graph.dart';
import 'recorded_paths.dart';

// Dart puro: lo usa il controller al caricamento, e lo possono usare gli
// strumenti di `tool/` sulla memoria su disco.

/// Moves the memory's relative file ids to absolute ones (F4 spec, §3.2).
///
/// Before the spec's commit 14 a written file was keyed by its path
/// relative to the run's project: `file:lib/main.dart` of two projects was
/// one node, and the path of whichever run wrote it last. Here every
/// relative file node is split by the **base of each writer** (`root ??
/// project` of the run behind a `wrote` or `proposed` edge): each group
/// goes to `file:<base>/<path>`, created or merged into the node already
/// there, and its edges move with it. A writer without a base keeps the
/// relative node, alone (D2): its folder is unknown, and nothing guesses
/// it. A relative node left with no edge at all is dropped.
///
/// - A new node takes the relative node's props, its `path` the relative
///   path of before, its label the basename. A node that exists keeps its
///   props: the recorder never rewrites them either.
/// - Pure: [graph] is not changed. Deterministic: the result depends only
///   on [graph], in its order; no dates.
/// - Idempotent: null when there is nothing to move, which is what a
///   migrated memory returns. The caller writes a backup before saving a
///   non-null result.
KnowledgeGraph? migrateFileIds(KnowledgeGraph graph) {
  final edges = graph.edges;
  final retarget = <String, String>{}; // edge key → absolute file id
  final targetsOf = <String, SplayTreeSet<String>>{}; // relative id → ids
  for (final e in edges) {
    if (e.relation != EdgeRelation.wrote &&
        e.relation != EdgeRelation.proposed) {
      continue;
    }
    final relative = _relativePathOf(graph.nodeById(e.to));
    if (relative == null) continue;
    final writer = graph.nodeById(e.from);
    if (writer == null || writer.type != NodeType.task) continue;
    final base = recordBase(writer.props['root'], writer.props['project']);
    if (base == null) continue;
    final id = fileNodeId(relative, base);
    retarget[e.key] = id;
    targetsOf.putIfAbsent(e.to, SplayTreeSet.new).add(id);
  }
  if (retarget.isEmpty) return null;

  final moved = [
    for (final e in edges)
      GraphEdge(
        from: e.from,
        to: retarget[e.key] ?? e.to,
        relation: e.relation,
      ),
  ];
  final stillLinked = {
    for (final e in moved) ...[e.from, e.to],
  };

  final out = KnowledgeGraph();
  void add(GraphNode node) {
    // A node already placed (an absolute node merged into earlier) keeps
    // the props it was placed with.
    if (out.nodeById(node.id) == null) out.upsertNode(node);
  }

  for (final node in graph.nodes) {
    final targets = targetsOf[node.id];
    if (targets == null) {
      add(node);
      continue;
    }
    final relative = _relativePathOf(node)!;
    for (final id in targets) {
      add(
        graph.nodeById(id) ??
            GraphNode(
              id: id,
              type: NodeType.file,
              label: p.posix.basename(id.substring(_prefix.length)),
              props: {...node.props, 'path': node.props['path'] ?? relative},
            ),
      );
    }
    if (stillLinked.contains(node.id)) add(node);
  }
  for (final e in moved) {
    out.addEdge(e.from, e.to, e.relation);
  }
  return out;
}

const _prefix = 'file:';

/// The path of a file node keyed by a relative path; null for any other
/// node (absolute, not a file, missing).
String? _relativePathOf(GraphNode? node) {
  if (node == null || node.type != NodeType.file) return null;
  if (!node.id.startsWith(_prefix)) return null;
  final path = node.id.substring(_prefix.length);
  if (path.isEmpty || p.posix.isAbsolute(path)) return null;
  return path;
}
