import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/device_link/linked_device.dart';
import '../../devices/widgets/linked_devices_panel.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/settings_text.dart';
import 'wizard_step_scaffold.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Quarta tappa, facoltativa: un telefono come microfono del Core. Lo
/// stesso pannello delle Impostazioni → Telefoni, così quel che si impara
/// qui vale anche dopo.
class PhoneStep extends ConsumerWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;

  const PhoneStep({super.key, required this.onNext, required this.onBack});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Un collegamento di prima non conta: non si collega più, e la tappa
    // resta da fare.
    final linked = ref.watch(
      extendedSettingsProvider.select(
        (s) => s.linkedDevices.linkable.isNotEmpty,
      ),
    );

    return WizardStepScaffold(
      eyebrow: context.l10n.wzPhoneEyebrow,
      title: context.l10n.wzPhoneTitle,
      // «Più tardi» finché non c'è un telefono: la tappa è facoltativa e
      // il pulsante lo dice, invece di un «Avanti» che sembra saltare
      // qualcosa di dovuto.
      primaryLabel: linked ? context.l10n.commonNext : context.l10n.wzLater,
      onPrimary: onNext,
      onBack: onBack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.wzPhoneHint(context.l10n.spDevices),
            style: SettingsText.helper,
          ),
          const SizedBox(height: 16),
          const LinkedDevicesPanel(),
        ],
      ),
    );
  }
}
