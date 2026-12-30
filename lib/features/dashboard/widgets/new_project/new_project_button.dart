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
/// [large]: the empty state's version, for a place whose only action is this
/// one. As wide as it is given, 72 px tall, the plus in its own square and
/// the keys at the far end.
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
  bool _focused = false;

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
    final radius = BorderRadius.circular(large ? 16 : 12);
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Neon.night,
        fontSize: large ? 21 : 13,
        fontWeight: large ? FontWeight.w800 : FontWeight.w700,
      ),
    );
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
            constraints: BoxConstraints(minHeight: large ? 72 : 36),
            decoration: BoxDecoration(
              gradient: Neon.warmGradient,
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: Neon.orange.withValues(alpha: _hover ? 0.6 : 0.35),
                  blurRadius: (_hover ? 22 : 14) + (large ? 8 : 0),
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            // The light on the edge; the keyboard's place is a full ring.
            foregroundDecoration: BoxDecoration(
              borderRadius: radius,
              border: _focused
                  ? Border.all(color: Colors.white, width: 2)
                  : large
                  ? Border.all(color: Colors.white.withValues(alpha: 0.34))
                  : null,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: radius,
                onTap: _open,
                onFocusChange: (on) => setState(() => _focused = on),
                child: Padding(
                  padding: large
                      ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
                      : const EdgeInsets.symmetric(horizontal: 12),
                  child: large
                      ? LayoutBuilder(
                          builder: (context, box) => Row(
                            children: [
                              const _Plus(),
                              const SizedBox(width: 14),
                              Expanded(child: text),
                              // In a narrow place the name matters more.
                              if (keys != null && box.maxWidth >= 310) ...[
                                const SizedBox(width: 8),
                                _Keycap(keys, large: true),
                              ],
                            ],
                          ),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              AppIcons.add,
                              size: 16,
                              color: Neon.night,
                            ),
                            const SizedBox(width: 6),
                            Flexible(child: text),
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

/// The plus of the large button, in its own dark square.
class _Plus extends StatelessWidget {
  const _Plus();

  @override
  Widget build(BuildContext context) => Container(
    width: 48,
    height: 48,
    decoration: BoxDecoration(
      color: Neon.night.withValues(alpha: 0.88),
      borderRadius: BorderRadius.circular(10),
    ),
    child: const Icon(AppIcons.add, size: 26, color: Neon.peach),
  );
}

/// «Ctrl+N» on a light cap inside the pill.
class _Keycap extends StatelessWidget {
  final String keys;
  final bool large;
  const _Keycap(this.keys, {this.large = false});

  @override
  Widget build(BuildContext context) => Container(
    padding: large
        ? const EdgeInsets.symmetric(horizontal: 9, vertical: 5)
        : const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.28),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: Neon.night.withValues(alpha: 0.25)),
    ),
    child: Text(
      keys,
      style: TextStyle(
        color: Neon.night,
        fontFamily: 'monospace',
        fontSize: large ? 12 : 10,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
