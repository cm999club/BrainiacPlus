import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;

import '../../../../core/project_recipes/app_type.dart';
import '../../providers/project_creation_controller.dart';

/// «2 · Piano» as the user left it: what they typed, picked and switched.
/// The wizard shell keeps one across «Indietro», «Cambia nome e riprova»
/// and a reopened wizard, so no step ever rebuilds the plan from the idea
/// over the user's own words.
class PlanDraft {
  final AppType type;
  final String recipeId;
  final String name;

  /// The folder the project goes in, as shown.
  final String root;
  final String description;

  /// What it is: a `ProjectOutcome` id. Null for a plan made before they
  /// were there, or by hand: the form finds it from the stack.
  final String? outcome;

  /// The quick choices, choice id → option id.
  final Map<String, String> choices;

  /// The ready points ticked, by their place in the outcome's list. Null =
  /// the draft does not know (a plan made again from a request): the form
  /// finds them among [features].
  final Set<int>? points;

  /// The points written by hand, blank fields too: the form comes back as
  /// it was.
  final List<String> features;

  /// Files to copy in the project, absolute paths.
  final List<String> materials;

  /// The name is the user's (or the assistant's): it no longer follows the
  /// description.
  final bool nameFixed;

  /// The agent's instructions as they stand in the field. Empty = none yet:
  /// the form composes them.
  final String brief;

  /// The «Fai costruire…» switch if the user touched it, else null (on when
  /// there is something to build and a model to build it).
  final bool? build;
  final bool postgres;

  /// The ArtCraft apps ticked, in the order they were ticked.
  final List<String> craftApps;

  /// The subagents picked by hand, by id. Null = nobody touched them: the
  /// squad follows what is being made.
  final List<String>? team;

  /// The stack the wizard settled on for a proposal that only fell back on
  /// one: the first this machine can build, whether it moved there or was
  /// already on it. Null when it settled nothing. The banner says so again
  /// when the plan comes back, and only while that stack is still the one
  /// chosen.
  final String? settledRecipeId;

  const PlanDraft({
    required this.type,
    required this.recipeId,
    required this.name,
    required this.root,
    required this.description,
    required this.features,
    required this.brief,
    required this.build,
    required this.postgres,
    this.craftApps = const [],
    this.settledRecipeId,
    this.outcome,
    this.choices = const {},
    this.points,
    this.materials = const [],
    this.nameFixed = true,
    this.team,
  });

  /// The plan a [CreationRequest] was made from. [brief] defaults to the
  /// request's own instructions; the switch is read off them: instructions
  /// mean it was on, features without instructions mean the user had the
  /// agent off, and a request with nothing to build leaves it on its default.
  factory PlanDraft.fromRequest(
    CreationRequest r, {
    required AppType type,
    String brief = '',
  }) {
    final agentBrief = r.agentBrief.trim();
    return PlanDraft(
      type: type,
      recipeId: r.recipe.id,
      name: r.name,
      root: r.root,
      description: r.description,
      features: List.unmodifiable(r.features),
      brief: brief.isNotEmpty ? brief : r.agentBrief,
      build: agentBrief.isNotEmpty
          ? true
          : r.features.any((f) => f.trim().isNotEmpty)
          ? false
          : null,
      postgres: r.postgres,
      craftApps: List.unmodifiable(r.craftApps),
      outcome: r.outcome,
      choices: Map.unmodifiable(r.choices),
      materials: List.unmodifiable(r.materials),
      team: r.team == null ? null : List.unmodifiable(r.team!),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PlanDraft &&
      type == other.type &&
      recipeId == other.recipeId &&
      name == other.name &&
      root == other.root &&
      description == other.description &&
      listEquals(features, other.features) &&
      brief == other.brief &&
      build == other.build &&
      postgres == other.postgres &&
      listEquals(craftApps, other.craftApps) &&
      settledRecipeId == other.settledRecipeId &&
      outcome == other.outcome &&
      mapEquals(choices, other.choices) &&
      setEquals(points, other.points) &&
      listEquals(materials, other.materials) &&
      nameFixed == other.nameFixed &&
      listEquals(team, other.team);

  @override
  int get hashCode => Object.hash(
    type,
    recipeId,
    name,
    root,
    description,
    Object.hashAll(features),
    brief,
    build,
    postgres,
    Object.hashAll(craftApps),
    settledRecipeId,
    outcome,
    Object.hashAllUnordered(choices.values),
    points == null ? null : Object.hashAllUnordered(points!),
    Object.hashAll(materials),
    nameFixed,
    team == null ? null : Object.hashAll(team!),
  );
}
