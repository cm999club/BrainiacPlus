import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/linux_desktop_integration_provider.dart';
import '../../dashboard/widgets/hud/hud_panel.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../dashboard/widgets/hud/project_roots_sheet.dart';
import '../../settings/providers/extended_settings_provider.dart';
import 'wizard_step_scaffold.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

const _ok = HudTheme.ok;

/// Quarta tappa: la postazione. Avvio automatico al login (l'esito mostrato
/// è quello VERIFICATO dal controller, non l'interruttore) e le cartelle
/// da cui la plancia pesca i progetti (riusa il foglio già esistente).
class StationStep extends ConsumerWidget {
  final VoidCallback onBack;
  final VoidCallback onComplete;

  const StationStep({
    super.key,
    required this.onBack,
    required this.onComplete,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final autostart = ref.watch(linuxAutostartControllerProvider);

    return WizardStepScaffold(
      eyebrow: context.l10n.wzStationEyebrow,
      title: context.l10n.wzStationTitle,
      primaryLabel: context.l10n.wzEnterBoard,
      onPrimary: onComplete,
      onBack: onBack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (Platform.isLinux) ...[
            HudPanel(
              title: context.l10n.wzStartup,
              icon: Icons.power_settings_new,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Material trasparente: una ListTile dipinge l'ink sul
                  // Material più vicino, e il DecoratedBox del pannello lo
                  // coprirebbe (assertion di Flutter in debug).
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        context.l10n.wzAutostart,
                        style: TextStyle(color: Colors.white, fontSize: 14),
                      ),
                      // Prima «quando accendi il PC»: l'avvio è un file
                      // autostart XDG, quindi parte quando accedi, come
                      // dice Preferenze.
                      subtitle: Text(
                        context.l10n.wzAutostartHint,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.55),
                          fontSize: 12,
                        ),
                      ),
                      value: settings.linuxAutostartEnabled,
                      onChanged: (value) => ref
                          .read(extendedSettingsProvider.notifier)
                          .setSettings(
                            settings.copyWith(linuxAutostartEnabled: value),
                          ),
                    ),
                  ),
                  if (autostart != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        autostart.message,
                        style: TextStyle(
                          color: autostart.failed ? HudTheme.danger : _ok,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          HudPanel(
            title: context.l10n.wzProjects,
            icon: Icons.folder_open,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (settings.projectRoots.isEmpty)
                  Text(
                    context.l10n.wzDefaultRoots,
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  )
                else
                  ...settings.projectRoots.map(
                    (root) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        root,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontFamily: 'monospace',
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: () => ProjectRootsSheet.show(context),
                  child: Text(context.l10n.wzPickRoots),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
