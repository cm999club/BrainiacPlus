import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/project_recipes/blood_files.dart' show bloodSkillName;
import '../../../../core/services/project_kind.dart';
import '../../../../core/project_recipes/plan_recipe.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/theme/app_icons.dart';
import '../hud/hud_theme.dart';
import 'stack_row.dart';

/// The small caps over a group of fields of the second screen.
const planLabelStyle = TextStyle(
  color: Colors.white70,
  fontSize: 12,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.4,
);

/// «Riepilogo»: exactly what will run and be written, for who wants to know
/// before pressing «Crea progetto».
class PlanSummary extends StatelessWidget {
  final Recipe recipe;

  /// Null while there is no name to make a plan with.
  final RecipePlan? plan;
  final int? port;
  final bool postgres;

  /// `.brainiac/plan.md` will be written: there is something to do.
  final bool hasFeatures;

  /// How many files go in `inbox/`.
  final int materials;

  /// The subagents written in `.brainiac/agents/`, by id.
  final List<String> team;

  const PlanSummary({
    super.key,
    required this.recipe,
    required this.plan,
    this.port,
    this.postgres = false,
    this.hasFeatures = false,
    this.materials = 0,
    this.team = const [],
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final plan = this.plan;
    const mono = TextStyle(
      color: Colors.white,
      fontFamily: 'monospace',
      fontSize: 12,
    );
    final files = <String>[
      if (plan != null) ...plan.files.keys,
      '.brainiac/rules.md',
      '.brainiac/project.json',
      if (hasFeatures) '.brainiac/plan.md',
      if (recipe.kind == ProjectKind.blood)
        '.brainiac/skills/$bloodSkillName.md',
      for (final id in team) '.brainiac/agents/$id.md',
      if (postgres) ...['compose.yaml', t.nppEnvNever, '.env.example'],
      if (materials > 0) 'inbox/ ($materials)',
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.nppSummary, style: planLabelStyle),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text(t.nppWillRun, style: planLabelStyle)),
              if (plan != null && plan.steps.isNotEmpty)
                TextButton.icon(
                  key: const ValueKey('np.copyCommands'),
                  onPressed: () => Clipboard.setData(
                    ClipboardData(
                      text: [
                        for (final s in plan.steps)
                          'cd ${s.cwd} && ${s.display}',
                      ].join('\n'),
                    ),
                  ),
                  icon: const Icon(AppIcons.copy, size: 14),
                  label: Text(t.nppCopyCommands),
                ),
            ],
          ),
          if (plan == null)
            Text(
              t.nppNameForCommands,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            )
          else if (plan.steps.isEmpty)
            Text(
              t.nppNoCommands,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            )
          else
            for (final s in plan.steps)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 20,
                      child: s.network
                          ? Tooltip(
                              message: t.nppDownloads,
                              child: const Icon(
                                AppIcons.network,
                                size: 13,
                                color: HudTheme.accent,
                              ),
                            )
                          : null,
                    ),
                    Expanded(child: SelectableText(s.display, style: mono)),
                  ],
                ),
              ),
          const SizedBox(height: 12),
          Text(t.nppWillWrite, style: planLabelStyle),
          const SizedBox(height: 4),
          for (final f in files) Text(f, style: mono),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (recipe.telemetryOff) PlanTag(t.nppNoTelemetry),
              if (port != null) PlanTag(t.nppPortLocal('$port')),
              if (postgres) PlanTag(t.nppPgLocal),
              const PlanTag('Git'),
            ],
          ),
        ],
      ),
    );
  }
}
