import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../providers/project_creation_controller.dart';
import '../hud/project_roots_sheet.dart';
import 'creation_ghost_row.dart';
import 'new_project_button.dart';

/// No project yet: one thing to do, big enough to be the first thing seen.
/// The button, the three steps that follow it, and the way in for who has
/// projects in a folder the app does not read yet.
///
/// While the first project is being made the button gives its place to the
/// row that tells how far it is.
class FirstProjectInvite extends ConsumerWidget {
  const FirstProjectInvite({super.key, this.room});

  /// How tall the place is, where it can't grow (a widget of the board).
  /// Under the button the steps are there only if they fit whole.
  final double? room;

  /// From this width the steps stand beside the button; below, under it.
  static const double wide = 520;

  /// The button never grows past this: on a full page it stays a button.
  static const double buttonMax = 440;

  /// Button and steps one above the other need this much.
  static const double stacked = 330;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final making = ref.watch(
      projectCreationProvider.select((s) => s.isRunning),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final beside = box.maxWidth >= wide;
        final door = _Door(making: making, title: beside ? 26 : 24);
        const steps = _Steps();
        if (!beside) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              door,
              if ((room ?? stacked) >= stacked) ...[
                const SizedBox(height: 14),
                steps,
              ],
            ],
          );
        }
        return Row(
          children: [
            Expanded(flex: 11, child: door),
            const SizedBox(width: 28),
            const Expanded(flex: 9, child: steps),
          ],
        );
      },
    );
  }
}

class _Door extends StatelessWidget {
  final bool making;
  final double title;
  const _Door({required this.making, required this.title});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          making ? t.pptFirstTitle : t.firstProjectTitle,
          style: TextStyle(
            fontSize: title,
            fontWeight: FontWeight.w700,
            height: 1.2,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 16),
        ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: FirstProjectInvite.buttonMax,
          ),
          child: making
              ? const CreationGhostRow()
              : const NewProjectButton(large: true),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          key: const ValueKey('firstProject.folder'),
          onPressed: () => unawaited(ProjectRootsSheet.show(context)),
          icon: const Icon(AppIcons.folderOpen, size: 16),
          label: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '${t.firstProjectHave} '),
                TextSpan(
                  text: t.firstProjectFolder,
                  style: const TextStyle(
                    color: Neon.peach,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            style: const TextStyle(fontSize: 13),
          ),
          style: TextButton.styleFrom(
            foregroundColor: Colors.white.withValues(alpha: 0.75),
            minimumSize: const Size(40, 40),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ],
    );
  }
}

/// What happens after the click, in three lines: nothing to guess.
class _Steps extends StatelessWidget {
  const _Steps();

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final steps = [t.pptFirstStep1, t.pptFirstStep2, t.firstProjectStep3];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, step) in steps.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Neon.violet.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Neon.lilac.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    '${i + 1}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      step,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.82),
                        fontSize: 14,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
