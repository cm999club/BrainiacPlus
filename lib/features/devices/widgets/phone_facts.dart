import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/services/device_link/linked_device.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/widgets/settings_text.dart';
import '../providers/device_link_providers.dart';
import '../providers/phone_screen_providers.dart';
import 'linked_devices_panel.dart' show seenAgo;

/// «03/12/2026»: il giorno di una data.
String dayOf(DateTime d) {
  String two(int v) => '$v'.padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}';
}

/// I dettagli di un telefono collegato: modello, sistema,
/// schermo, file nella cartella dell'app, da quando è collegato e l'ultimo
/// contatto. Quello che sa il computer c'è sempre; quello che dice il
/// telefono (`phone.info`) arriva quando è in linea.
class PhoneFactsList extends ConsumerWidget {
  final LinkedDevice device;

  const PhoneFactsList({super.key, required this.device});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final online =
        ref.watch(onlinePhonesProvider).valueOrNull?.contains(device.id) ??
        false;
    final now = ref.watch(linkClockProvider)();
    final facts = online
        ? ref.watch(phoneFactsProvider(device.id)).valueOrNull
        : null;
    final d = facts?.details ?? const <String, String>{};

    String? system() {
      final android = d['android'];
      if (android != null) return t.phsAndroid(android, d['sdk'] ?? '?');
      final os = facts?.osVersion;
      return os == null ? null : '${facts?.platform ?? ''} $os'.trim();
    }

    final rows = <(IconData, String, String)>[
      if (facts?.model case final m?) (AppIcons.smartphone, t.phsFactModel, m),
      if (system() case final s?) (AppIcons.cpu, t.phsFactSystem, s),
      if (d['screen'] case final s?) (AppIcons.typeDesktop, t.phsFactScreen, s),
      if (facts?.files case final f?) (AppIcons.folder, t.phsFactFiles, '$f'),
      (AppIcons.schedule, t.phsFactPaired, dayOf(device.pairedAt)),
      (
        AppIcons.clock,
        t.phsFactSeen,
        online
            ? t.ldvSeenNow
            : device.lastSeenAt == null
            ? t.ldvNeverSeen
            : seenAgo(device.lastSeenAt!, now, t),
      ),
    ];

    return Column(
      key: ValueKey('devices.facts.${device.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (icon, label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 15, color: HudTheme.violetSoft),
                const SizedBox(width: 10),
                SizedBox(
                  width: 120,
                  child: Text(label, style: SettingsText.fieldLabel),
                ),
                Expanded(
                  child: Text(
                    value,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            online ? t.phsOnlyApp : t.phsFactsOffline,
            style: SettingsText.helper,
          ),
        ),
      ],
    );
  }
}
