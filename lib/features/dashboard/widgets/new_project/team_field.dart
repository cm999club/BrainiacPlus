import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/outcomes/outcome_choices.dart';
import '../../../ai_assistant/models/project_squad.dart';
import '../../../ai_assistant/models/team_roles.dart';

/// «La squadra» of the second screen: one line that says who will work on
/// the project, already chosen from what is being made, and «Cambia» for
/// who wants to take someone away or add another. Nothing to do to go on.
class TeamField extends StatelessWidget {
  final String recipe;
  final String outcome;

  /// A project made of files: the crafts of content are offered, not the
  /// roles of code.
  final bool creative;

  /// The members, by id, in the order they are shown.
  final List<String> team;
  final bool open;
  final VoidCallback onOpen;
  final ValueChanged<List<String>> onChanged;

  const TeamField({
    super.key,
    required this.recipe,
    required this.outcome,
    required this.creative,
    required this.team,
    required this.open,
    required this.onOpen,
    required this.onChanged,
  });

  /// The squad of the project first, then who else could help.
  List<String> get _offered => {
    ...?squadFor(recipe: recipe, outcome: outcome),
    ...team,
    for (final r in creative ? kContentRoles : kTeamRoles) r.id,
    if (!creative) 'testi',
  }.toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final names = [for (final id in team) ?readyAgentFor(id)?.name];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(AppIcons.agents, size: 18, color: Colors.white70),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  key: const ValueKey('np.team'),
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${t.nptTeam}  ',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      TextSpan(
                        text: names.isEmpty ? t.nptNobody : names.join(' · '),
                      ),
                    ],
                  ),
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13.5,
                    height: 1.35,
                  ),
                ),
              ),
              TextButton(
                key: const ValueKey('np.teamChange'),
                onPressed: onOpen,
                child: Text(open ? t.nptDone : t.nptChange),
              ),
            ],
          ),
          if (open) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                t.nptHint,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ),
            QuietChips(
              children: [
                for (final id in _offered)
                  if (readyAgentFor(id) case final agent?)
                    FilterChip(
                      key: ValueKey('np.team.$id'),
                      label: Text(agent.name),
                      tooltip: agent.role,
                      selected: team.contains(id),
                      onSelected: (on) => onChanged([
                        for (final m in team)
                          if (m != id) m,
                        if (on) id,
                      ]),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
