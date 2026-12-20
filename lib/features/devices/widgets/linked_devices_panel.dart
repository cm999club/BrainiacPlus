import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/device_link/linked_device.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/settings_action.dart';
import '../../settings/widgets/settings_text.dart';
import '../providers/device_link_providers.dart';
import 'link_device_sheet.dart';
import 'phone_facts.dart';
import 'phone_screen_preview.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Visto 5 min fa», detto come lo direbbe una persona.
String seenAgo(DateTime at, DateTime now, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final gap = now.difference(at);
  if (gap.inMinutes < 1) return t.ldvSeenNow;
  if (gap.inMinutes < 60) return t.ldvSeenMinutes('${gap.inMinutes}');
  if (gap.inHours < 24) return t.ldvSeenHours(gap.inHours);
  if (gap.inDays == 1) return t.ldvSeenYesterday;
  return t.ldvSeenDays('${gap.inDays}');
}

/// Tutti i telefoni collegati a questo computer, e il modo di aggiungerne
/// uno. Lo stesso pannello vive nelle Impostazioni → Telefoni e nella tappa
/// «Il telefono» del primo avvio: un posto solo da capire.
///
/// Con [showScreens] (Impostazioni → Telefoni) ogni telefono ha accanto il
/// suo schermo e i suoi dettagli; il primo avvio resta un elenco.
class LinkedDevicesPanel extends ConsumerWidget {
  final bool showScreens;

  const LinkedDevicesPanel({super.key, this.showScreens = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(
      extendedSettingsProvider.select((s) => s.linkedDevices),
    );
    final talking = ref.watch(streamingDeviceProvider).valueOrNull;
    final online =
        ref.watch(onlinePhonesProvider).valueOrNull ?? const <String>{};
    final now = ref.watch(linkClockProvider)();

    if (devices.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.ldvNoPhones, style: SettingsText.helper),
          const SizedBox(height: 12),
          // Secondario come gli altri pulsanti della Voce: è una funzione
          // facoltativa, non la cosa più forte della scheda.
          SettingsAction(
            key: const ValueKey('devices.link'),
            icon: AppIcons.qrCode,
            label: context.l10n.ldvLinkPhone,
            onPressed: () => showLinkDeviceSheet(context),
          ),
        ],
      );
    }

    final unbound =
        ref.watch(linkUnboundAddressesProvider).valueOrNull ??
        const <String, String>{};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, device) in devices.indexed) ...[
          if (showScreens && i > 0)
            Divider(height: 32, color: Colors.white.withValues(alpha: 0.08)),
          _DeviceRow(
            device: device,
            talking: device.id == talking,
            online: online.contains(device.id),
            now: now,
            showScreen: showScreens,
          ),
        ],
        if (unbound.isNotEmpty) _UnboundNote(addresses: unbound.keys.toList()),
        const SizedBox(height: 10),
        SettingsAction(
          key: const ValueKey('devices.link'),
          icon: AppIcons.qrCode,
          // Coi soli collegamenti di prima nessun telefono si collega: il QR
          // ne collega uno, non «un altro».
          label: devices.linkable.isEmpty
              ? context.l10n.ldvLinkPhone
              : context.l10n.ldvLinkAnother,
          onPressed: () => showLinkDeviceSheet(context),
        ),
      ],
    );
  }
}

/// Una rete su cui la porta dei telefoni non si è aperta. Un telefono da lì
/// dice «BrainiacPlus è chiuso» con l'app aperta, e sul computer niente lo
/// spiegava. Il motivo tecnico resta fuori dalla frase.
class _UnboundNote extends ConsumerWidget {
  const _UnboundNote({required this.addresses});

  final List<String> addresses;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      key: const ValueKey('devices.unbound'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'La porta dei telefoni non si è aperta su ${addresses.join(', ')}: '
            'da quella rete il telefono non trova questo computer.',
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: HudTheme.amber,
            ),
          ),
          const SizedBox(height: 6),
          SettingsAction(
            key: const ValueKey('devices.unbound.retry'),
            icon: AppIcons.refresh,
            label: context.l10n.commonRetry,
            onPressed: () =>
                unawaited(ref.read(deviceLinkServerProvider).open()),
          ),
        ],
      ),
    );
  }
}

class _DeviceRow extends ConsumerWidget {
  final LinkedDevice device;
  final bool talking;

  /// Ha una sessione dati aperta adesso: «in linea» invece dell'ultimo
  /// contatto, che è di quando si è collegato.
  final bool online;
  final DateTime now;
  final bool showScreen;

  const _DeviceRow({
    required this.device,
    required this.talking,
    this.online = false,
    required this.now,
    this.showScreen = false,
  });

  String _status(AppLocalizations t) {
    if (talking) return t.ldvStreaming;
    if (online) return t.ldvOnline;
    final seen = device.lastSeenAt;
    if (seen == null) return t.ldvNeverSeen;
    return t.ldvLastSeen(seenAgo(seen, now, t));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final row = _row(context, ref);
    // Un collegamento di prima non apre sessioni: niente schermo da
    // chiedere né dettagli da leggere.
    if (!showScreen || device.legacy) return row;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Padding(
          padding: const EdgeInsets.only(left: 34, top: 14),
          child: PhoneFactsList(device: device),
        ),
      ],
    );
    final screen = PhoneScreenPreview(device: device);
    return LayoutBuilder(
      key: ValueKey('devices.card.${device.id}'),
      builder: (context, c) {
        // Accanto se c'è posto per lo schermo e per i dettagli; sotto, al
        // centro, su una colonna stretta.
        if (c.maxWidth >= kPhoneFrameWidth + 320) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              screen,
              const SizedBox(width: 24),
              Expanded(child: details),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            details,
            const SizedBox(height: 16),
            Center(child: screen),
          ],
        );
      },
    );
  }

  Widget _row(BuildContext context, WidgetRef ref) {
    return Padding(
      key: ValueKey('devices.row.${device.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(
                    AppIcons.smartphone,
                    size: 22,
                    color: Colors.white,
                  ),
                  if (talking)
                    Positioned(
                      right: -3,
                      top: -3,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: const BoxDecoration(
                          color: HudTheme.ok,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      device.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${device.platform.label} · ${_status(context.l10n)}',
                      style: talking || online
                          ? const TextStyle(fontSize: 12.5, color: HudTheme.ok)
                          : SettingsText.helper,
                    ),
                    if (device.legacy)
                      // Il codice di prima viaggiava senza l'impronta del
                      // computer ed era insieme invito e password: dal
                      // 2026-11-22 il PC lo rifiuta. La riga resta finché la
                      // persona non la toglie (cancellarla non è nostro):
                      // ricollegare il telefono col QR crea un collegamento
                      // nuovo, e questa si toglie col pulsante qui accanto.
                      Text(
                        context.l10n.ldvLegacy,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: HudTheme.amber,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                key: ValueKey('devices.unlink.${device.id}'),
                tooltip: context.l10n.ldvUnlinkTip(device.name),
                icon: const Icon(
                  AppIcons.unlink,
                  size: 18,
                  color: Colors.white70,
                ),
                onPressed: () => _confirmUnlink(context, ref),
              ),
            ],
          ),
          // Il collegamento di prima non apre sessioni: niente permesso da
          // dare a chi non può scrivere nella chat.
          if (!device.legacy) _agentPermission(context, ref),
        ],
      ),
    );
  }

  Widget _agentPermission(BuildContext context, WidgetRef ref) {
    // Un riquadro suo sotto il nome: prima il permesso stava subito sotto
    // «ultimo contatto», con lo stesso peso, e si leggeva come una terza
    // riga di stato del telefono invece che come una scelta.
    return Container(
      margin: const EdgeInsets.only(left: 34, top: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Row(
        children: [
          Icon(
            AppIcons.ai,
            size: 16,
            color: device.canRunAgent
                ? HudTheme.violetSoft
                : Colors.white.withValues(alpha: 0.6),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.ldvCanRunAgent,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                // Lo stesso permesso decide se dal telefono si creano
                // attività: accese, fanno lavorare l'agente da sole.
                Text(
                  device.canRunAgent
                      ? context.l10n.ldvCanRunAgentOn
                      : context.l10n.ldvCanRunAgentOff,
                  style: SettingsText.helper,
                ),
              ],
            ),
          ),
          Switch(
            key: ValueKey('devices.agent.${device.id}'),
            value: device.canRunAgent,
            onChanged: (on) => _setCanRunAgent(context, ref, on),
          ),
        ],
      ),
    );
  }

  /// Spegnere è sempre libero; accendere chiede conferma, perché da lì in
  /// poi un messaggio dal telefono può eseguire comandi sulla macchina, e dal
  /// telefono si creano attività (in pausa: le accende chi è al computer).
  Future<void> _setCanRunAgent(
    BuildContext context,
    WidgetRef ref,
    bool on,
  ) async {
    if (on) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.ldvAllowAgentQ(device.name)),
          content: Text(context.l10n.ldvAllowAgentBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.l10n.commonCancel),
            ),
            FilledButton(
              key: const ValueKey('devices.agent.confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(context.l10n.ldvAllow),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await ref.read(deviceLinkActionsProvider).setCanRunAgent(device.id, on);
  }

  Future<void> _confirmUnlink(BuildContext context, WidgetRef ref) async {
    final settings = ref.read(extendedSettingsProvider);
    // Nessun altro telefono che si colleghi: dopo, l'orecchio ascolta da
    // questo computer (DeviceLinkActions.unlink). Un collegamento di prima
    // che resta non lo cambia.
    final last = settings.linkedDevices.linkable
        .where((d) => d.id != device.id)
        .isEmpty;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.ldvUnlinkQ(device.name)),
        content: Text(
          // Un collegamento di prima non si collega già più: l'orecchio non
          // ascolta da lui (shouldUseNetworkMic), e toglierlo non sposta
          // niente. «Da quel momento» annuncerebbe un cambio già avvenuto.
          device.legacy
              ? context.l10n.ldvUnlinkLegacy
              : last && settings.ambientListeningEnabled
              ? context.l10n.ldvUnlinkEar
              : context.l10n.ldvUnlinkOthers,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('devices.unlink.confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.ldvUnlink),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(deviceLinkActionsProvider).unlink(device.id);
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(context.l10n.ldvUnlinked(device.name))),
    );
  }
}
