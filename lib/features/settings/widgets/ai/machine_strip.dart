import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/model_catalog/machine_profile.dart';
import '../../../../core/services/image_models_catalog.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/machine_providers.dart';
import '../../screens/modern_settings_screen.dart';
import '../../settings_tabs.dart';
import '../settings_group_header.dart';
import '../settings_text.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The machine the image rows are rated on, under the IMMAGINI header (spec
/// 2026-11-20-images-settings, «Layout»): one line — the OS, the
/// GPU with what is free on it now and who holds the rest, the RAM, the
/// disk of the models — and, beside it, «Dettagli» to Sistema → «Il tuo sistema».
///
/// On the page, outside a card, in the colour of the group header's line:
/// the facts before the choices. A value that could not be read says so,
/// never a guess (`machineLine`).
class MachineStrip extends ConsumerWidget {
  const MachineStrip({super.key = const ValueKey('images.machine')});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    final now = ref.watch(gpuNowProvider);
    final disk = ref
        .watch(diskFreeProvider(ImageModelsCatalog.defaultRoot()))
        .valueOrNull;
    final facts = machineFacts(profile, now, disk);
    final line = machineLine(profile, now, disk);
    final noGpu = noGpuLine(profile);
    final color = SettingsGroupHeader.descriptionColorOf(context);
    final style = SettingsText.helper.copyWith(color: color);
    final dark = Theme.of(context).brightness == Brightness.dark;

    // An icon inside the line, before the fact it names.
    InlineSpan icon(IconData data) => WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Icon(data, size: 13, color: color),
      ),
    );

    return Padding(
      // On the 24 (+4) grid of the header above it.
      padding: const EdgeInsets.only(left: 4, bottom: 12),
      child: Row(
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // One node for a screen reader: the line, not three icons in it.
                Semantics(
                  container: true,
                  label: line,
                  child: ExcludeSemantics(
                    child: Text.rich(
                      key: const ValueKey('images.machine.line'),
                      TextSpan(
                        children: [
                          TextSpan(text: context.l10n.msThisMachine(facts.os)),
                          icon(AppIcons.gpu),
                          TextSpan(text: [facts.gpu, ?facts.live].join(' · ')),
                          const TextSpan(text: ' · '),
                          icon(AppIcons.memory),
                          TextSpan(text: '${facts.ram} · '),
                          icon(AppIcons.disk),
                          TextSpan(text: facts.disk),
                        ],
                      ),
                      style: style,
                    ),
                  ),
                ),
                if (noGpu != null) ...[
                  const SizedBox(height: 4),
                  Text(noGpu, style: style),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const ValueKey('images.machine.details'),
            // White on the light theme's gradient, as the header above it:
            // the theme's own link colour is dark on violet.
            style: TextButton.styleFrom(
              foregroundColor: dark ? Colors.white70 : Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
            ),
            // A no-op outside the settings screen.
            onPressed: () =>
                ModernSettingsScreen.showTab(context, SettingsTab.system),
            child: Text(context.l10n.msDetails),
          ),
        ],
      ),
    );
  }
}
