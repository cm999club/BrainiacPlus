import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../controllers/project_agents_provider.dart';
import '../../models/project_agent.dart';
import '../../services/project_agents_service.dart';

/// «Aggiungi la squadra base» for a project that has none: the specialists
/// that fit it (`project_squad.dart`), named, in one tap. New projects are
/// born with theirs; this is for the ones that were already there.
class AddSquadButton extends ConsumerStatefulWidget {
  final String projectPath;
  const AddSquadButton({super.key, required this.projectPath});

  @override
  ConsumerState<AddSquadButton> createState() => _AddSquadButtonState();
}

class _AddSquadButtonState extends ConsumerState<AddSquadButton> {
  static const _service = ProjectAgentsService();
  late List<ProjectAgent> _missing = _service.missingSquad(widget.projectPath);
  String? _failed;

  @override
  void didUpdateWidget(AddSquadButton old) {
    super.didUpdateWidget(old);
    if (old.projectPath != widget.projectPath) {
      _missing = _service.missingSquad(widget.projectPath);
      _failed = null;
    }
  }

  void _add() {
    final failed = _service.addAll(widget.projectPath, _missing);
    setState(() => _failed = failed.firstOrNull);
    ref.invalidate(projectAgentsProvider(widget.projectPath));
  }

  @override
  Widget build(BuildContext context) {
    if (_missing.isEmpty) return const SizedBox.shrink();
    final t = context.l10n;
    final failed = _failed;
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          key: const ValueKey('bg-team-add'),
          onPressed: _add,
          icon: const Icon(AppIcons.teamAdd, size: 15),
          label: Text(t.agentsAddStarter),
        ),
        Text(
          failed == null
              ? _missing.map((a) => a.name).join(' · ')
              : t.agentsPlusFailed(failed),
          style: TextStyle(
            fontSize: 12,
            color: failed == null
                ? AppColors.textSecondaryDark
                : AppColors.systemOrange,
          ),
        ),
      ],
    );
  }
}
