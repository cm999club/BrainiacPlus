/// The code map's four switches (F7 spec §4.5). They were «in the code,
/// never in Settings» (D11); since the model-params work they are the
/// «Strumenti» block of the Agente and Sfondo profiles
/// (`lib/core/model_params/`), with the cost the measure of §15.9 found said
/// beside each, and the brief and the tool start on (C6).
library;

import '../../../core/model_params/model_profile.dart';

/// What of the code map a run uses.
class CodeMapFeatures {
  const CodeMapFeatures({
    this.brief = false,
    this.tool = false,
    this.api = false,
    this.plannerMap = false,
  }) : assert(!tool || brief, 'code_map without the map in the context');

  /// The map takes the place of the 60-file list in a project's context.
  final bool brief;

  /// The agent may call `code_map` (outside the sandbox).
  final bool tool;

  /// The API of the types an error names, and of a file just written,
  /// arrives without asking (PR 7.4).
  final bool api;

  /// The team planner reads the map, fenced as data.
  final bool plannerMap;

  /// The baseline of a run built without a profile's switches: no code
  /// graph to read, or a test that wants today's catalogue. Only the planner
  /// map, which passed the §9 measure on the GPU (2026-10-13, spec §15.7).
  ///
  /// It is not what the app runs: the app's runs read their profile
  /// ([AgentToolsFeatures.toFeatures] of [ModelProfiles.defaults], where the
  /// brief and the tool are on since C6, and the API notes still off because
  /// they slow T1 187 s against 57 s, §15.9).
  static const shipped = CodeMapFeatures(plannerMap: true);
}

/// The switches of a profile's «Strumenti» block, as the code map's
/// features. An extension here, not a method of [AgentTools], because the
/// profile types are pure `core` and this type belongs to the AI assistant.
extension AgentToolsFeatures on AgentTools {
  CodeMapFeatures toFeatures() => CodeMapFeatures(
    brief: codeMapBrief,
    // The tool without the map is not a feature (the constructor asserts it).
    tool: codeMapTool && codeMapBrief,
    api: codeMapApi,
    plannerMap: plannerMap,
  );
}
