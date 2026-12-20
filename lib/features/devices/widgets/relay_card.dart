import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/services/device_link/relay/relay_host_bridge.dart';
import '../../../core/services/device_link/relay/relay_protocol.dart';
import '../../../core/theme/app_icons.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/settings_action.dart';
import '../../settings/widgets/settings_card.dart';
import '../../settings/widgets/settings_input.dart';
import '../../settings/widgets/settings_status_line.dart';
import '../../settings/widgets/settings_text.dart';
import '../providers/relay_providers.dart';
import 'relay_own_cloudflare.dart';

/// «Fuori casa»: il punto d'incontro che porta i telefoni al PC da
/// ovunque. L'indirizzo del Worker, e com'è il collegamento adesso.
///
/// Il QR porta l'indirizzo e la stanza; un telefono collegato prima di
/// accenderlo li impara alla prima sessione in casa (`link.info`).
class RelayCard extends ConsumerStatefulWidget {
  const RelayCard({super.key});

  @override
  ConsumerState<RelayCard> createState() => _RelayCardState();
}

class _RelayCardState extends ConsumerState<RelayCard> {
  late final TextEditingController _url = TextEditingController(
    text: ref.read(extendedSettingsProvider).relayUrl,
  );
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _url.text.trim();
    if (text.isNotEmpty && parseRelayBase(text) == null) {
      setState(() => _error = context.l10n.rlyBadUrl);
      return;
    }
    setState(() => _error = null);
    final settings = ref.read(extendedSettingsProvider);
    await ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings.copyWith(relayUrl: text));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final state =
        ref.watch(relayHostStateProvider).valueOrNull ?? RelayHostState.off;
    final configured = ref.watch(
      extendedSettingsProvider.select((s) => s.relayUrl.trim().isNotEmpty),
    );
    final (tone, label) = switch (state) {
      RelayHostState.online => (StatusLineTone.ok, t.rlyOnline),
      RelayHostState.connecting => (StatusLineTone.neutral, t.rlyConnecting),
      RelayHostState.refused => (StatusLineTone.missing, t.rlyRefused),
      RelayHostState.off =>
        configured
            ? (StatusLineTone.neutral, t.rlyWaitingPort)
            : (StatusLineTone.neutral, t.rlyOff),
    };
    return SettingsCard(
      key: const ValueKey('settings.devices.relay'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(t.rlyExplain, style: SettingsText.helper),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('settings.devices.relay.url'),
                  controller: _url,
                  onSubmitted: (_) => _save(),
                  style: settingsInputText.copyWith(fontFamily: 'monospace'),
                  decoration: settingsInputDecoration(
                    hint: 'https://brainiac-relay.<nome>.workers.dev',
                  ).copyWith(isDense: true, errorText: _error),
                ),
              ),
              const SizedBox(width: 8),
              SettingsAction(
                key: const ValueKey('settings.devices.relay.save'),
                label: t.rlySave,
                icon: AppIcons.check,
                onPressed: _save,
              ),
            ],
          ),
          const SizedBox(height: 10),
          StatusLine.sentence(tone: tone, label: label),
          if (state == RelayHostState.online) ...[
            const SizedBox(height: 4),
            Text(t.rlyRelinkHint, style: SettingsText.helper),
          ],
          const SizedBox(height: 12),
          const RelayOwnCloudflare(),
        ],
      ),
    );
  }
}
