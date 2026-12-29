import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/platform/host_os.dart';
import '../../../../core/services/desktop/gnome_extension.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/desktop_extensions_provider.dart';
import '../../providers/extended_settings_provider.dart';
import '../settings_switch_row.dart';
import '../settings_action.dart';
import '../settings_card.dart';
import '../settings_group_header.dart';
import '../settings_spacing.dart';
import '../settings_status_line.dart';

/// «ESTENSIONI»: what BrainiacPlus adds to the desktop around its window.
/// On Linux the icon in GNOME's top bar, with the Core in it; on macOS and
/// Windows the Core alone, in a window of its own.
class DesktopExtensionsSection extends ConsumerWidget {
  const DesktopExtensionsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroupHeader(
          l10n.extensionsGroupTitle,
          key: const ValueKey('settings.system.group.extensions'),
          description: l10n.extensionsGroupDescription,
        ),
        if (ref.watch(hostOsProvider) != HostOs.linux)
          const SettingsCard(
            key: ValueKey('settings.extensions.core'),
            child: _CoreSwitches(hands: false),
          )
        else
          const GnomeExtensionCard(),
      ],
    );
  }
}

class GnomeExtensionCard extends ConsumerStatefulWidget {
  const GnomeExtensionCard({super.key});

  @override
  ConsumerState<GnomeExtensionCard> createState() => _GnomeExtensionCardState();
}

class _GnomeExtensionCardState extends ConsumerState<GnomeExtensionCard> {
  bool _busy = false;
  String? _error;

  /// Installed or updated in this visit: the shell has not read it yet.
  bool _changed = false;

  Future<void> _do(Future<String?> Function(GnomeExtension) action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await action(ref.read(gnomeExtensionProvider));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _changed = error == null;
    });
    ref.invalidate(desktopExtensionProvider);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final view = ref.watch(desktopExtensionProvider).value;
    final status = view?.status;
    final state = status?.state;

    final (StatusLineTone tone, String words) = switch (state) {
      null => (StatusLineTone.neutral, l10n.extensionsChecking),
      GnomeExtensionState.unavailable => (
        StatusLineTone.neutral,
        l10n.extensionsGnomeUnavailable,
      ),
      GnomeExtensionState.notInstalled => (
        StatusLineTone.neutral,
        l10n.extensionsGnomeNotInstalled,
      ),
      GnomeExtensionState.outdated => (
        StatusLineTone.warning,
        l10n.extensionsGnomeOutdated,
      ),
      GnomeExtensionState.installed when view!.live && !_changed => (
        StatusLineTone.ok,
        l10n.extensionsGnomeLive,
      ),
      GnomeExtensionState.installed when !status!.enabled => (
        StatusLineTone.warning,
        l10n.extensionsGnomeDisabled,
      ),
      GnomeExtensionState.installed => (
        StatusLineTone.neutral,
        l10n.extensionsGnomeNextLogin,
      ),
    };

    final actions = <Widget>[
      if (state == GnomeExtensionState.notInstalled)
        SettingsAction(
          key: const ValueKey('settings.extensions.gnome.install'),
          label: l10n.extensionsInstall,
          icon: AppIcons.download,
          weight: ActionWeight.primary,
          busy: _busy,
          onPressed: () => _do((x) => x.install()),
        ),
      if (state == GnomeExtensionState.outdated)
        SettingsAction(
          key: const ValueKey('settings.extensions.gnome.update'),
          label: l10n.extensionsUpdate,
          icon: AppIcons.refresh,
          weight: ActionWeight.primary,
          busy: _busy,
          onPressed: () => _do((x) => x.install()),
        ),
      if (state == GnomeExtensionState.installed && !status!.enabled)
        SettingsAction(
          key: const ValueKey('settings.extensions.gnome.enable'),
          label: l10n.extensionsEnable,
          icon: AppIcons.power,
          busy: _busy,
          onPressed: () => _do((x) => x.enable()),
        ),
      if (status?.present ?? false)
        SettingsAction(
          key: const ValueKey('settings.extensions.gnome.remove'),
          label: l10n.extensionsRemove,
          icon: AppIcons.delete,
          onPressed: _busy ? null : () => _do((x) => x.remove()),
        ),
    ];

    return SettingsCard(
      key: const ValueKey('settings.extensions.gnome'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: AppIcons.typeExtension,
            title: l10n.extensionsGnomeTitle,
            subtitle: l10n.extensionsGnomeSubtitle,
          ),
          const SizedBox(height: SettingsSpacing.cardGap),
          StatusLine.sentence(tone: tone, label: words),
          if ((status?.present ?? false) && status!.userExtensionsOff)
            StatusLine.sentence(
              key: const ValueKey('settings.extensions.gnome.userOff'),
              tone: StatusLineTone.warning,
              label: l10n.extensionsGnomeUserOff,
            ),
          if (_error != null)
            StatusLine.sentence(
              tone: StatusLineTone.missing,
              label: l10n.extensionsFailed(_error!),
            ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: SettingsSpacing.cardGap),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
          // Il Core sullo schermo e le sue mani vivono in questa estensione
          // (spec 2026-12-16-core-companion-design).
          const SizedBox(height: SettingsSpacing.cardGap),
          const _CoreSwitches(),
        ],
      ),
    );
  }
}

/// «Core sullo schermo» and «Controllo del PC, senza sandbox».
class _CoreSwitches extends ConsumerWidget {
  /// «Controllo del PC» works through the GNOME extension only.
  final bool hands;
  const _CoreSwitches({this.hands = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final (onScreen, control) = ref.watch(
      extendedSettingsProvider.select(
        (s) => (s.coreOnScreen, s.computerControl),
      ),
    );
    final settings = ref.read(extendedSettingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSwitchRow(
          key: const ValueKey('settings.extensions.core.onScreen'),
          padding: const EdgeInsets.symmetric(vertical: 8),
          icon: AppIcons.sparkles,
          title: l10n.coreOnScreenTitle,
          subtitle: l10n.coreOnScreenSubtitle,
          value: onScreen,
          onChanged: (v) => settings.setSettings(
            ref.read(extendedSettingsProvider).copyWith(coreOnScreen: v),
          ),
        ),
        if (hands)
          SettingsSwitchRow(
            key: const ValueKey('settings.extensions.core.computer'),
            padding: const EdgeInsets.symmetric(vertical: 8),
            icon: AppIcons.mousePointer,
            title: l10n.computerControlTitle,
            subtitle: l10n.computerControlSubtitle,
            value: control,
            onChanged: (v) => settings.setSettings(
              ref.read(extendedSettingsProvider).copyWith(computerControl: v),
            ),
          ),
      ],
    );
  }
}
