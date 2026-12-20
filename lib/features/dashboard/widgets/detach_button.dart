import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/panel_windows.dart';

/// Tears a panel off into its own OS window.
///
/// Failure is reported, never swallowed: a detach button that silently does
/// nothing is worse than one that is missing, because the user keeps
/// pressing it.
class DetachButton extends StatelessWidget {
  final DetachablePanel panel;
  final Map<String, String> extras;

  /// Compact form for a dense toolbar; otherwise an icon + label.
  final bool iconOnly;

  /// What the icon-only form says on hover: which panel leaves.
  final String? tooltip;

  const DetachButton({
    super.key,
    required this.panel,
    this.extras = const {},
    this.iconOnly = false,
    this.tooltip,
  });

  Future<void> _detach(BuildContext context) =>
      detachPanel(context, panel, extras: extras);

  @override
  Widget build(BuildContext context) {
    // Le finestre separate esistono solo sul desktop: sul telefono un
    // bottone che fallisce sempre è rumore, non una funzione.
    if (!supportsPanelWindows) return const SizedBox.shrink();
    if (iconOnly) {
      return IconButton(
        onPressed: () => _detach(context),
        icon: const Icon(Icons.open_in_new, size: 18),
        color: Colors.white54,
        tooltip: tooltip ?? context.l10n.dtTooltip,
      );
    }
    return TextButton.icon(
      onPressed: () => _detach(context),
      icon: const Icon(Icons.open_in_new, size: 16),
      label: Text(context.l10n.dtDetach),
      style: TextButton.styleFrom(
        foregroundColor: Colors.white70,
        textStyle: const TextStyle(fontSize: 12),
      ),
    );
  }
}

/// Stacca [panel] in una finestra sua, come [DetachButton]: un fallimento
/// si dice in una SnackBar, mai in silenzio. Per chi offre «Stacca» da un
/// menu invece che da un bottone.
Future<void> detachPanel(
  BuildContext context,
  DetachablePanel panel, {
  Map<String, String> extras = const {},
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final t = context.l10n;
  try {
    await openPanelWindow(PanelWindowArgs(panel, extras: extras));
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(t.dtFailed('$e'))));
  }
}
