import 'package:flutter/widgets.dart';

import '../../../../core/google/google_product.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/services/cloud/cloud_errors.dart' show formatUsd;
import '../../../../core/services/cloud/cloud_provider.dart';
import '../../../../core/services/project_kind.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/services/project_identity_store.dart';
import '../../providers/project_kit_provider.dart';

/// The Kit's three groups (user's choice of 2026-12-28): what the project
/// is, how the agent works in it, and the services it uses.
enum KitGroup { project, agent, services }

/// How a section is doing: the mark on its tab and the light in its glass.
enum KitMood { todo, going, done, warn }

/// One tab of the Kit. [id] is the panel it opens ([kitAddId] aside).
class KitSection {
  const KitSection({
    required this.id,
    required this.group,
    required this.icon,
    required this.mood,
    required this.state,
    required this.verb,
    this.lines = const [],
    this.checks,
    this.stale = false,
  });

  final String id;
  final KitGroup group;
  final IconData icon;
  final KitMood mood;

  /// Its state in words: «3 di 8 fatti», «Da scrivere».
  final String state;

  /// What its button says.
  final String verb;

  /// What it holds, to read without opening it.
  final List<String> lines;

  /// For the plan: which of [lines] are done.
  final List<bool>? checks;

  /// The Brand's button applies the identity again instead of opening it.
  final bool stale;

  String name(AppLocalizations t) => t.kitPanel(id);
}

/// The tab that offers the services the project does not use yet.
const String kitAddId = 'add';

const _icons = <String, IconData>{
  'identity': AppIcons.identity,
  'description': AppIcons.fileText,
  'plan': AppIcons.plan,
  'settings': AppIcons.play,
  'rules': AppIcons.rules,
  'skills': AppIcons.automation,
  'memory': AppIcons.brain,
  'subagents': AppIcons.agents,
  'sources': AppIcons.sources,
  'database': AppIcons.database,
  'env': AppIcons.key,
  'craft': AppIcons.craftApps,
  'engine': AppIcons.engine,
  kitAddId: AppIcons.add,
};

IconData kitIcon(String id) => _icons[id] ?? AppIcons.palette;

/// The product a tab is, when it is someone else's: its own icon stands in
/// place of ours, with its name beside it.
GoogleProduct? kitProduct(String id) =>
    id == 'sources' ? GoogleProduct.notebook : null;

/// What the tab says where [KitSection.name] would have to shrink too much:
/// next to the product's icon, the word that tells it from the others.
String? kitShortName(String id) => id == 'sources' ? 'Notebook' : null;

/// The panels of the services, in the order they are offered.
const List<String> kitServices = ['database', 'env', 'craft', 'engine'];

/// The services [status]'s project does not use.
List<String> kitUnusedServices(KitStatus status) => [
  for (final id in kitServices)
    if (!_uses(status, id)) id,
];

bool _uses(KitStatus s, String id) => switch (id) {
  'database' => s.database != null,
  'env' => s.envNames.isNotEmpty,
  'craft' => s.craftApps.isNotEmpty,
  _ => s.engine != null,
};

/// Every tab of the Kit for [s], group by group. The services are only the
/// ones the project uses, plus the tab that adds the others.
List<KitSection> kitSections(KitStatus s, AppLocalizations t) {
  KitSection make(
    KitGroup group,
    String id, {
    required bool has,
    required String state,
    required String verb,
    KitMood mood = KitMood.done,
    List<String> lines = const [],
    List<bool>? checks,
    bool stale = false,
  }) => KitSection(
    id: id,
    group: group,
    icon: kitIcon(id),
    mood: has ? mood : KitMood.todo,
    state: state,
    verb: verb == 'reapply' ? t.kitReapply : t.kitVerb(verb),
    lines: lines,
    checks: checks,
    stale: stale,
  );

  /// A section that is there or not, with its two states.
  KitSection list(
    KitGroup group,
    String id,
    List<String> items,
    String Function(int) count, {
    required String empty,
    required String verb,
  }) => make(
    group,
    id,
    has: items.isNotEmpty,
    state: items.isEmpty ? t.kitState(empty) : count(items.length),
    verb: items.isEmpty ? verb : 'open',
    lines: items,
  );

  const project = KitGroup.project;
  const agent = KitGroup.agent;
  const services = KitGroup.services;
  final stale = s.staleGenerators.isNotEmpty;

  final KitSection brand;
  if (s.identityCorrupt) {
    brand = make(
      project,
      'identity',
      has: true,
      mood: KitMood.warn,
      state: s.identityCorruptReason == ProjectIdentityStore.linkReason
          ? t.kitLink
          : t.kitState('broken'),
      verb: 'check',
      lines: [t.kitBrokenHint],
    );
  } else {
    brand = make(
      project,
      'identity',
      has: s.identity != null,
      mood: stale ? KitMood.warn : KitMood.done,
      state: t.kitState(
        s.identity == null
            ? 'toCreate'
            : stale
            ? 'stale'
            : s.identity!.applied.isEmpty
            ? 'saved'
            : 'applied',
      ),
      verb: s.identity == null
          ? 'create'
          : stale
          ? 'reapply'
          : 'open',
      stale: stale,
    );
  }

  // The plan opens where the work is: the last step done, then the next.
  final next = s.plan.indexWhere((step) => !step.done);
  final from = next < 0 ? 0 : (next - 1).clamp(0, s.plan.length);
  final steps = s.plan.skip(from).toList();

  return [
    brand,
    make(
      project,
      'description',
      has: s.hasDescription,
      state: t.kitState(s.hasDescription ? 'written' : 'toWrite'),
      verb: s.hasDescription ? 'open' : 'write',
      lines: [if (s.hasDescription) s.description],
    ),
    make(
      project,
      'plan',
      has: s.plan.isNotEmpty,
      mood: next < 0 ? KitMood.done : KitMood.going,
      state: s.plan.isEmpty
          ? t.kitState('toWrite')
          : t.kitPlanDone(s.planDone, s.planTotal),
      verb: s.plan.isEmpty ? 'write' : 'open',
      lines: [for (final step in steps) step.text],
      checks: [for (final step in steps) step.done],
    ),
    // A project made of files has nothing to start.
    if (!s.madeOfFiles)
      make(
        project,
        'settings',
        has: s.runCommand != null,
        state: t.kitState(s.runCommand == null ? 'toChoose' : 'ready'),
        verb: s.runCommand == null ? 'choose' : 'open',
        lines: [
          if (s.runCommand case final run?) ...[
            run,
            [
              if (s.port case final port?) t.kitPort('$port'),
              if (s.kind != ProjectKind.unknown) s.kind.label,
            ].join(' · '),
          ],
        ],
      ),
    list(agent, 'rules', s.rules, t.kitRulesOn, empty: 'none', verb: 'write'),
    list(
      agent,
      'skills',
      s.skills,
      t.kitSkillsReady,
      empty: 'none',
      verb: 'add',
    ),
    list(
      agent,
      'memory',
      s.notes,
      t.kitMemoryNotes,
      empty: 'empty',
      verb: 'write',
    ),
    list(
      agent,
      'subagents',
      s.agents,
      t.kitAgents,
      empty: 'toChoose',
      verb: 'choose',
    ),
    // The project's sources and the Gemini Notebook that answers from them
    // (user's choice of 2026-12-30). Pages alone are not a linked notebook:
    // no tick on Google's icon until there is one.
    make(
      agent,
      'sources',
      has: s.notebook != null,
      state: [
        t.kitState(s.notebook == null ? 'toLink' : 'linked'),
        if (s.sources.isNotEmpty) t.kitPages(s.sources.length),
      ].join(' · '),
      verb: s.notebook == null ? 'link' : 'open',
      lines: [?s.notebook, ...s.sources],
    ),
    if (s.database case final where?)
      make(
        services,
        'database',
        has: true,
        state: t.kitState(where.name),
        verb: 'open',
        lines: [t.kitWhat('database')],
      ),
    if (s.envNames.isNotEmpty)
      list(services, 'env', s.envNames, t.kitVars, empty: 'none', verb: 'add'),
    if (s.craftApps.isNotEmpty)
      list(
        services,
        'craft',
        s.craftApps,
        t.kitApps,
        empty: 'none',
        verb: 'add',
      ),
    if (s.engine case final engine?)
      make(
        services,
        'engine',
        has: true,
        state: CloudProviders.byId(engine.provider).label,
        verb: 'open',
        lines: [engine.model, t.kitCap(formatUsd(engine.capUsd))],
      ),
    if (kitUnusedServices(s).isNotEmpty)
      make(
        services,
        kitAddId,
        has: false,
        state: '',
        verb: 'add',
        lines: kitUnusedServices(s),
      ),
  ];
}

/// The tab the Kit opens on: what is wrong, else the first thing missing
/// among what the agent needs most, else the plan.
String kitFirstSection(List<KitSection> all) {
  for (final x in all) {
    if (x.mood == KitMood.warn) return x.id;
  }
  for (final id in const ['description', 'plan']) {
    if (all.any((x) => x.id == id && x.mood == KitMood.todo)) return id;
  }
  return 'plan';
}
