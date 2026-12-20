import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A subagent renamed from the «Sottoagenti» panel: its file
/// `.brainiac/agents/<fromId>.md` became `<toId>.md`, and the agent is now
/// called [toName] (it was called [fromName]). Renaming writes a new file and deletes the old one, so
/// whatever named the agent by id (a workstation of the office) is left
/// orphaned unless it follows
/// (docs/superpowers/specs/2026-11-12-workspace-office-design.md, O7).
class AgentRename {
  final String projectPath;
  final String fromId;
  final String toId;
  final String toName;

  /// The name the person knew before the rename; null when it was not
  /// read. Say [fromLabel], never the id slug, when it is there.
  final String? fromName;

  const AgentRename(
    this.projectPath,
    this.fromId,
    this.toId,
    this.toName, {
    this.fromName,
  });

  /// How to name the agent as it was: its old name, else its old id.
  String get fromLabel {
    final name = fromName?.trim();
    return name == null || name.isEmpty ? fromId : name;
  }

  @override
  bool operator ==(Object other) =>
      other is AgentRename &&
      other.projectPath == projectPath &&
      other.fromId == fromId &&
      other.toId == toId &&
      other.toName == toName &&
      other.fromName == fromName;

  @override
  int get hashCode => Object.hash(projectPath, fromId, toId, toName, fromName);

  @override
  String toString() => 'AgentRename($fromId → $toId @ $projectPath)';
}

/// The renames not yet followed or dismissed, oldest first. Neutral on
/// purpose: the AI area writes it and knows nothing of who listens (the
/// office of Workspace V.3D reads it; the AI area never imports the room).
///
/// Only in memory: a restart forgets it, and an orphaned workstation still
/// has «Ricollega a…».
class AgentRenames extends StateNotifier<List<AgentRename>> {
  AgentRenames() : super(const []);

  /// The most renames kept: the oldest fall off first.
  static const maxEntries = 16;

  /// Adds [r], joining chains: a pending `X→B` becomes `X→C` when `B→C`
  /// arrives, and a rename back to where it started (`X→B` then `B→X`)
  /// leaves nothing pending.
  void record(AgentRename r) {
    if (r.fromId == r.toId) return;
    final next = <AgentRename>[];
    var joined = false;
    for (final e in state) {
      if (!joined && e.projectPath == r.projectPath && e.toId == r.fromId) {
        joined = true;
        if (e.fromId != r.toId) {
          next.add(
            AgentRename(
              r.projectPath,
              e.fromId,
              r.toId,
              r.toName,
              fromName: e.fromName,
            ),
          );
        }
        continue;
      }
      next.add(e);
    }
    if (!joined) next.add(r);
    final over = next.length - maxEntries;
    state = List.unmodifiable(over > 0 ? next.sublist(over) : next);
  }

  /// Forgets every rename to [agentId] in [projectPath]: that subagent was
  /// deleted, and nothing may follow it to a file that is gone.
  void forget(String projectPath, String agentId) {
    final next = [
      for (final e in state)
        if (e.projectPath != projectPath || e.toId != agentId) e,
    ];
    if (next.length != state.length) state = List.unmodifiable(next);
  }

  /// Forgets [r]: followed, or the person said no.
  void dismiss(AgentRename r) {
    if (!state.contains(r)) return;
    state = List.unmodifiable([
      for (final e in state)
        if (e != r) e,
    ]);
  }
}

/// The pending renames of subagents, written by the «Sottoagenti» panel
/// only after a rename that really happened (old file gone, new one there).
final agentRenamesProvider =
    StateNotifierProvider<AgentRenames, List<AgentRename>>(
      (ref) => AgentRenames(),
    );
