import 'package:path/path.dart' as p;

import '../knowledge/knowledge_graph.dart';
import '../models/agent_tool_call.dart';
import '../models/run_verdict.dart';

// Le regole di privacy delle label (spec F4 §4.3), come funzioni pure.
//
// Ogni label che esce dall'app ha un insieme chiuso di valori, dichiarato
// qui e dichiarato dal registro: un valore che non c'è diventa [otherLabel],
// mai il testo che lo ha prodotto. Mai in una label: prompt, summary,
// rationale, path, comandi, URL, nome del modello, nome del server MCP, nome
// utente, path del progetto. Le serie partono a 0 dall'avvio solo perché
// gli insiemi sono finiti; senza, `increase()` perde il primo evento.

/// What a value outside its set becomes. Never declared for an anomaly (an
/// unknown persona), so the series only appears when something is wrong.
const otherLabel = 'other';

/// The value of a label that does not apply: no verdict, no persona, no
/// project.
const noneLabel = 'none';

/// The run outcomes `RunMeta.outcome` can carry.
const outcomeLabels = [
  'completed',
  'stopped',
  'failed',
  'cancelled',
  'interrupted',
];

/// Where a run came from: the chat, the background queue, a team subtask.
const sourceLabels = ['inline', 'background', 'team'];

const planModeLabels = ['false', 'true'];

const tokenDirectionLabels = ['prompt', 'completion'];

/// One per [ToolType]: `mcp` stays `mcp`, never the server's or the tool's
/// name.
final List<String> toolLabels = List.unmodifiable([
  for (final t in ToolType.values) t.name,
]);

const toolResultLabels = ['ok', 'error', 'refused'];

/// One per [NodeType] of the agent-run memory.
final List<String> nodeTypeLabels = List.unmodifiable([
  for (final t in NodeType.values) t.name,
]);

/// One per [EdgeRelation] of the agent-run memory.
final List<String> edgeRelationLabels = List.unmodifiable([
  for (final r in EdgeRelation.values) r.name,
]);

final List<String> stopCodeLabels = List.unmodifiable([
  for (final c in StopCode.values) c.name,
  noneLabel,
]);

final List<String> verdictLabels = List.unmodifiable([
  for (final v in RunVerdict.values) v.name,
  noneLabel,
]);

/// The personas of the agent registry. A `const` on purpose: the label set
/// must not move when a profile is edited at runtime, and a test keeps it
/// equal to `AgentRegistry`.
const knownAgentIds = [
  'dashboard',
  'terminal',
  'packages',
  'automation',
  'file_manager',
  'ai_assistant',
  'core',
  'code_review',
  'test',
  'safety',
  'action',
  'coordinator',
];

/// [knownAgentIds] plus [noneLabel] for a run that is not a team subtask.
const agentLabels = [...knownAgentIds, noneLabel];

/// At most this many projects get their own name, and only with the opt-in.
const maxProjectLabels = 20;

/// Longest project label: a folder name, cut.
const maxProjectLabelLength = 40;

String outcomeLabel(String outcome) =>
    outcomeLabels.contains(outcome) ? outcome : otherLabel;

String sourceLabel(String source) =>
    sourceLabels.contains(source) ? source : otherLabel;

String planModeLabel(bool planMode) => planMode ? 'true' : 'false';

String toolLabel(ToolType tool) => tool.name;

/// `refused`: the perimeter said no before anything ran. `error`: it ran,
/// or tried to, and failed.
String toolResultLabel({required bool ok, bool refused = false}) =>
    refused ? 'refused' : (ok ? 'ok' : 'error');

/// Stop code and verdict of a run; [noneLabel] for both when it has none.
({String stopCode, String verdict}) stopLabels(RunOutcome? outcome) =>
    outcome == null
    ? (stopCode: noneLabel, verdict: noneLabel)
    : (stopCode: outcome.stopCode.name, verdict: outcome.verdict.name);

/// A registry persona, [noneLabel] for a run that is not a team subtask,
/// [otherLabel] for anything else.
String agentLabel(String? agentId) {
  if (agentId == null) return noneLabel;
  return knownAgentIds.contains(agentId) ? agentId : otherLabel;
}

final _notLabelChar = RegExp(r'[^a-z0-9_-]');
final _underscores = RegExp(r'_+');

/// A folder name as a label value: lower case, everything outside
/// `[a-z0-9_-]` becomes `_`, repeated `_` merged, at most
/// [maxProjectLabelLength] characters.
String projectNameLabel(String name) {
  final s = name
      .toLowerCase()
      .replaceAll(_notLabelChar, '_')
      .replaceAll(_underscores, '_');
  return s.length <= maxProjectLabelLength
      ? s
      : s.substring(0, maxProjectLabelLength);
}

/// The dashboard's projects, path → label. Each gets its folder's
/// [projectNameLabel]; the first [maxProjectLabels] by that name keep it,
/// the rest are [otherLabel]. Two projects whose names sanitise alike are
/// both [otherLabel]: a label that means two projects means neither. So is a
/// name that would read as a reserved value (`other`, `none`) or is empty.
Map<String, String> projectLabels(Iterable<String> dashboardProjects) {
  final names = <String, String>{
    for (final path in dashboardProjects.map(p.normalize))
      path: projectNameLabel(p.basename(path)),
  };
  final counts = <String, int>{};
  for (final n in names.values) {
    counts[n] = (counts[n] ?? 0) + 1;
  }
  bool usable(String n) =>
      counts[n] == 1 && n.isNotEmpty && n != otherLabel && n != noneLabel;
  final kept = (names.values.where(usable).toList()..sort())
      .take(maxProjectLabels)
      .toSet();
  return {
    for (final e in names.entries)
      e.key: kept.contains(e.value) ? e.value : otherLabel,
  };
}

/// The label of the project a run was scoped to: [noneLabel] without one,
/// [otherLabel] for a path that is not among [labels].
String projectLabelOf(String? path, Map<String, String> labels) {
  if (path == null) return noneLabel;
  return labels[p.normalize(path)] ?? otherLabel;
}
