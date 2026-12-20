import 'package:material_ui/material_ui.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../theme/app_icons.dart';

/// A section of the graph settings panel («FILTRI», «GRUPPI», …) whose
/// header opens and closes it: a tap, or Enter and Space with the focus on
/// it. Screen readers hear a button and whether it is open; the chevron
/// turns as it opens.
///
/// `SettingsCardHeader` shows a title only: it has neither the tap nor the
/// open state, hence this.
class GraphPanelSection extends StatefulWidget {
  const GraphPanelSection({
    super.key,
    required this.title,
    required this.child,
    this.initiallyExpanded = false,
  });

  /// Upper case, short: «FILTRI».
  final String title;

  /// What the section holds, shown only while it is open.
  final Widget child;

  final bool initiallyExpanded;

  @override
  State<GraphPanelSection> createState() => _GraphPanelSectionState();
}

class _GraphPanelSectionState extends State<GraphPanelSection> {
  late bool _open = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          button: true,
          expanded: _open,
          child: InkWell(
            onTap: () => setState(() => _open = !_open),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  AnimatedRotation(
                    turns: _open ? 0.25 : 0,
                    duration: still
                        ? Duration.zero
                        : const Duration(milliseconds: 150),
                    child: const Icon(
                      AppIcons.chevronRight,
                      size: 14,
                      color: HudTheme.accent,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: HudTheme.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: widget.child,
          ),
      ],
    );
  }
}
