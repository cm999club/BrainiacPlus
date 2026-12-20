import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/project_creation_controller.dart';
import '../hud/hud_theme.dart';
import 'new_project_wizard.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// A project being created in the background, as a row in Projects:
/// «bollette_bot · creazione 3/7». Tapping it reopens the wizard on it.
class CreationGhostRow extends ConsumerWidget {
  const CreationGhostRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(projectCreationProvider);
    if (!s.isRunning) return const SizedBox.shrink();
    final at = s.stages.indexWhere((x) => x.state == StageState.running);
    final step = (at < 0 ? s.stages.length : at + 1);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        key: const ValueKey('np.ghost'),
        borderRadius: BorderRadius.circular(10),
        onTap: () => NewProjectWizard.show(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HudTheme.accent.withValues(alpha: 0.4)),
            color: HudTheme.accent.withValues(alpha: 0.06),
          ),
          child: Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: HudTheme.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.npcGhost(
                    '${s.projectName}',
                    step,
                    s.stages.length,
                  ),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
