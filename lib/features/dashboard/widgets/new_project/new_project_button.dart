import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../board/tiles/quick_actions.dart' show shortcutFor;
import 'new_project_wizard.dart';

/// «＋ Nuovo progetto»: the one door to the wizard wherever the dashboard
/// offers it (the Progetti toolbar, the empty states). A warm neon pill
/// with its glow, so it reads as the main action of the tile and not as one
/// more grey icon among Rileggi and Cartelle; the keys (Ctrl+N) sit inside
/// it as a small keycap, the same keys the help sheet lists. The ink is the
/// night, not white: white on the orange end reads 2.6:1, the night 7:1.
///
/// [large]: the empty state's version, taller, for a tile whose only
/// action is this one.
class NewProjectButton extends StatefulWidget {
  final bool large;

  /// What a press does; the wizard unless a test says otherwise.
  final VoidCallback? onPressed;

  const NewProjectButton({super.key, this.large = false, this.onPressed});

  @override
  State<NewProjectButton> createState() => _NewProjectButtonState();
}

class _NewProjectButtonState extends State<NewProjectButton> {
  bool _hover = false;

  void _open() {
    final custom = widget.onPressed;
    if (custom != null) {
      custom();
    } else {
      unawaited(NewProjectWizard.show(context));
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = context.l10n.projectNew;
    final keys = shortcutFor('Nuovo progetto');
    final large = widget.large;
    final height = large ? 44.0 : 36.0;
    final radius = BorderRadius.circular(large ? 14 : 12);
    return Semantics(
      button: true,
      label: label,
      hint: keys,
      excludeSemantics: true,
      child: Tooltip(
        message: keys == null ? label : '$label · $keys',
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: AnimatedContainer(
            key: const ValueKey('np.button'),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 140),
            height: height,
            decoration: BoxDecoration(
              gradient: Neon.warmGradient,
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: Neon.orange.withValues(alpha: _hover ? 0.6 : 0.35),
                  blurRadius: _hover ? 22 : 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: radius,
                onTap: _open,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: large ? 18 : 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        AppIcons.add,
                        size: large ? 18 : 16,
                        color: Neon.night,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Neon.night,
                            fontSize: large ? 14 : 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (keys != null) ...[
                        const SizedBox(width: 8),
                        _Keycap(keys),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// «Ctrl+N» on a light cap inside the pill.
class _Keycap extends StatelessWidget {
  final String keys;
  const _Keycap(this.keys);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.28),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: Neon.night.withValues(alpha: 0.25)),
    ),
    child: Text(
      keys,
      style: const TextStyle(
        color: Neon.night,
        fontFamily: 'monospace',
        fontSize: 10,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
