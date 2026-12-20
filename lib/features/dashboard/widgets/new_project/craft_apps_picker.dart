import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/glass_chips.dart';
import '../../../craft_apps/craft_suite.dart';
import '../../../craft_apps/craft_suite_provider.dart';
import '../../../craft_apps/widgets/project_craft_card.dart' show readSuiteOnce;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The apps of the ArtCraft suite a new project starts linked to (spec
/// 2026-11-05, D8): one chip per app, in the suite's order. An app that is
/// not installed says so and can still be chosen: the link is kept, and the
/// project's «App creative» card offers the install later.
///
/// Reads flatpak once, when it is first shown: a wizard that never shows
/// it spawns nothing.
class CraftAppsPicker extends ConsumerStatefulWidget {
  const CraftAppsPicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  /// Ids of the suite, in the order they were chosen.
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  @override
  ConsumerState<CraftAppsPicker> createState() => _CraftAppsPickerState();
}

class _CraftAppsPickerState extends ConsumerState<CraftAppsPicker> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) readSuiteOnce(ref);
    });
  }

  void _toggle(String id) {
    final now = widget.selected.contains(id)
        ? [
            for (final a in widget.selected)
              if (a != id) a,
          ]
        : [...widget.selected, id];
    widget.onChanged(now);
  }

  @override
  Widget build(BuildContext context) {
    final suite = ref.watch(craftSuiteProvider);
    return GlassChipTheme(
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final app in craftSuite)
            if (app.kind == CraftAppKind.app)
              Tooltip(
                message: app.labelIt,
                child: FilterChip(
                  key: ValueKey('np.craft.${app.id}'),
                  // Before the first read «non installata» would be a
                  // guess, not a fact.
                  label: Text(
                    suite.loaded && !suite.isInstalled(app)
                        ? context.l10n.npcNotInstalled(app.name)
                        : app.name,
                  ),
                  selected: widget.selected.contains(app.id),
                  onSelected: (_) => _toggle(app.id),
                ),
              ),
        ],
      ),
    );
  }
}
