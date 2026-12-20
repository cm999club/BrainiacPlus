import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/device_link/linked_device.dart';
import '../../../core/services/device_pairing.dart';
import '../../../core/services/pairing_link.dart';
import '../../../core/theme/app_icons.dart';
import '../../ai_assistant/controllers/ambient_listening_provider.dart'
    show pairingAddressesProvider;
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/pairing_qr.dart';
import '../../settings/widgets/settings_action.dart';
import '../../settings/widgets/settings_text.dart';
import '../providers/device_link_providers.dart';
import '../providers/ios_toolchain_provider.dart';
import '../providers/local_name_provider.dart';
import '../providers/relay_providers.dart';
import 'tailnet_health_note.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il comando che costruisce e installa BrainiacPlus sull'iPhone collegato
/// via cavo, dalla cartella di BrainiacPlus.
const iosCompanionCommand = 'cd mobile/brainiacplus_ios && xtool dev';

/// Dove finisce l'APK Android dopo `flutter build apk --release`.
const androidApkPath = 'build/app/outputs/flutter-apk/app-release.apk';

/// [showQr]: il foglio parte già dal QR di un telefono Android, come dopo
/// «Ho l'app: mostra il QR». Lo usa il comando `linkPhone`, che arriva da
/// fuori quando nessuno può cliccare (la persona è fuori casa).
Future<void> showLinkDeviceSheet(BuildContext context, {bool showQr = false}) =>
    showDialog<void>(
      context: context,
      builder: (_) => LinkDeviceSheet(showQr: showQr),
    );

enum _Step { platform, scan, done }

/// Collegare un telefono in tre passi: che telefono è, inquadra il QR,
/// collegato. Il QR esiste solo mentre questo foglio è aperto: chiuderlo
/// ritira l'invito.
class LinkDeviceSheet extends ConsumerStatefulWidget {
  const LinkDeviceSheet({super.key, this.showQr = false});

  /// Parte dal QR (telefono Android) invece che dalla scelta del telefono.
  final bool showQr;

  @override
  ConsumerState<LinkDeviceSheet> createState() => _LinkDeviceSheetState();
}

class _LinkDeviceSheetState extends ConsumerState<LinkDeviceSheet> {
  _Step _step = _Step.platform;
  DevicePlatform _platform = DevicePlatform.android;
  LinkedDevice? _linked;
  Timer? _tick;
  late final PairingInviteController _invites;

  @override
  void initState() {
    super.initState();
    _invites = ref.read(pairingInviteProvider.notifier);
    // L'invito nasce dopo il primo frame: Riverpod non lascia cambiare lo
    // stato mentre l'albero si costruisce.
    if (widget.showQr) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _step == _Step.platform) _showQr();
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    // Anche se il foglio sparisce senza un «pop» (la rotta tolta da sotto):
    // un microtask dopo, perché Riverpod non lascia cambiare lo stato
    // mentre l'albero si smonta.
    if (_linked == null) {
      final invites = _invites;
      scheduleMicrotask(() {
        if (invites.mounted) invites.cancel();
      });
    }
    super.dispose();
  }

  /// Foglio chiuso = QR ritirato, se nessuno l'ha usato. Fatto all'uscita
  /// (pulsante, Esc, tocco fuori) e non in dispose, dove Riverpod non
  /// lascia cambiare lo stato.
  void _onPop(bool didPop, Object? _) {
    if (didPop && _linked == null && _invites.mounted) _invites.cancel();
  }

  void _showQr() {
    _invites.create();
    _tick?.cancel();
    // Il conto alla rovescia si ridisegna da solo una volta al secondo.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    setState(() => _step = _Step.scan);
  }

  @override
  Widget build(BuildContext context) {
    // La porta segue l'invito anche dove la plancia non c'è ancora (il
    // primo avvio): senza, il QR porterebbe a una porta chiusa.
    ref.watch(deviceLinkPortSyncProvider);
    ref.watch(relayHostSyncProvider);
    ref.listen(lastPairedDeviceProvider, (_, next) {
      final device = next.valueOrNull;
      if (device == null || _step != _Step.scan) return;
      _tick?.cancel();
      setState(() {
        _linked = device;
        _step = _Step.done;
      });
    });

    return PopScope(onPopInvokedWithResult: _onPop, child: _dialog());
  }

  Widget _dialog() {
    return Dialog(
      backgroundColor: HudTheme.panel,
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(context),
              const SizedBox(height: 16),
              switch (_step) {
                _Step.platform => _platformStep(),
                _Step.scan => _scanStep(),
                _Step.done => _doneStep(),
              },
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final labels = [
      for (final s in const ['which', 'scan', 'linked'])
        context.l10n.ldvSteps(s),
    ];
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              for (var i = 0; i < labels.length; i++)
                Text(
                  '${i + 1} · ${labels[i]}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: i == _step.index
                        ? FontWeight.w700
                        : FontWeight.w400,
                    color: i == _step.index
                        ? HudTheme.accentGlow
                        : Colors.white70,
                  ),
                ),
            ],
          ),
        ),
        IconButton(
          tooltip: context.l10n.commonClose,
          icon: const Icon(AppIcons.close, size: 18, color: Colors.white70),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  // ── Passo 1 ──────────────────────────────────────────────────────────

  Widget _platformStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.ldvWhichPhone,
          style: TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final p in [DevicePlatform.android, DevicePlatform.ios])
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: p == DevicePlatform.android ? 6 : 0,
                    left: p == DevicePlatform.ios ? 6 : 0,
                  ),
                  child: _PlatformCard(
                    platform: p,
                    selected: _platform == p,
                    onTap: () => setState(() => _platform = p),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (_platform == DevicePlatform.android)
          _androidHowTo()
        else
          _iosHowTo(),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerRight,
          child: SettingsAction(
            key: const ValueKey('devices.sheet.showQr'),
            weight: ActionWeight.primary,
            icon: AppIcons.qrCode,
            label: context.l10n.ldvHaveApp,
            onPressed: _showQr,
          ),
        ),
      ],
    );
  }

  Widget _androidHowTo() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(context.l10n.ldvAndroidNeeds, style: SettingsText.helper),
      const SizedBox(height: 6),
      const _CopyableCommand('flutter build apk --release'),
      const SizedBox(height: 4),
      Text(context.l10n.ldvApkAt(androidApkPath), style: SettingsText.detail),
    ],
  );

  Widget _iosHowTo() {
    final tools = ref.watch(iosToolchainProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.l10n.ldvIosNeeds, style: SettingsText.helper),
        const SizedBox(height: 8),
        _Check(ok: tools.xtoolInstalled, label: context.l10n.ldvXtoolInstalled),
        _Check(
          ok: tools.sdkInstalled,
          label: tools.sdkInstalled
              ? 'SDK iOS pronto'
              : context.l10n.ldvIosSdkMissing,
        ),
        const SizedBox(height: 8),
        Text(context.l10n.ldvIphoneCable, style: SettingsText.helper),
        const SizedBox(height: 6),
        const _CopyableCommand(iosCompanionCommand),
        const SizedBox(height: 4),
        Text(context.l10n.ldvFreeAppleId, style: SettingsText.detail),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => ref.invalidate(iosToolchainProvider),
            child: Text(context.l10n.cnRecheck),
          ),
        ),
      ],
    );
  }

  // ── Passo 2 ──────────────────────────────────────────────────────────

  Widget _scanStep() {
    final invite = ref.watch(pairingInviteProvider);
    // Ogni indirizzo di questo computer, quelli di casa per primi. Mai gli
    // indirizzi su cui il server è in ascolto: fra quelli c'è il loopback.
    final addresses = ref.watch(pairingAddressesProvider);
    final now = ref.watch(linkClockProvider)();
    final hasLan = addresses.any((a) => a.kind == ReachKind.lan);
    final hasTailnet = addresses.any((a) => a.kind == ReachKind.tailnet);
    final relay = ref.watch(relayEndpointProvider);
    final hasRelay = relay != null;
    final port = ref.watch(deviceLinkServerProvider).boundPort ?? 9465;

    if (invite == null || !invite.isValidAt(now)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Il QR è scaduto',
            style: TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(context.l10n.ldvQrValidity, style: SettingsText.helper),
          const SizedBox(height: 12),
          SettingsAction(
            key: const ValueKey('devices.sheet.newQr'),
            weight: ActionWeight.primary,
            icon: AppIcons.refresh,
            label: context.l10n.ldvNewQr,
            onPressed: _showQr,
          ),
        ],
      );
    }

    final identity = ref.watch(linkIdentityProvider);
    if (identity.isLoading) {
      return Text(context.l10n.ldvPreparingCert, style: SettingsText.helper);
    }
    final fingerprint = identity.valueOrNull?.fingerprint;
    if (fingerprint == null) {
      // Mai un QR in chiaro: senza certificato il token viaggerebbe
      // leggibile sulla Wi-Fi di casa.
      return Text(
        context.l10n.ldvCertFailed,
        style: TextStyle(fontSize: 13, height: 1.4, color: HudTheme.amber),
      );
    }

    if (addresses.isEmpty) {
      return Text(
        context.l10n.ldvNoAddress,
        style: const TextStyle(
          fontSize: 13,
          height: 1.4,
          color: HudTheme.amber,
        ),
      );
    }

    // Il QR porta ogni indirizzo: quello di casa per primo, poi gli altri
    // (una tailnet, se c'è), il nome di casa e il punto d'incontro.
    // Nessuno vale meno per la sicurezza: il telefono riconosce questo
    // computer dall'impronta, qualunque sia l'indirizzo.
    final home = addresses.first;
    final lan = addresses.firstWhere(
      (a) => a.kind == ReachKind.lan,
      orElse: () => home,
    );
    final tailnet = addresses.firstWhere(
      (a) => a.kind == ReachKind.tailnet,
      orElse: () => home,
    );
    final link = buildPairingLink(
      PairingLink(
        host: home.address,
        port: port,
        invite: invite.code,
        fingerprint: fingerprint,
        alternates: [
          for (final entry in addresses.skip(1)) '${entry.address}:$port',
          // Il nome di casa dopo gli indirizzi: ritrova il computer quando
          // il router gli dà un altro indirizzo.
          if (ref.watch(localMachineNameProvider) case final name?)
            '$name:$port',
        ],
        // Il punto d'incontro, se acceso: la strada fuori casa.
        relay: relay,
      ),
    );
    final left = invite.remainingAt(now);
    final mm = left.inMinutes;
    final ss = (left.inSeconds % 60).toString().padLeft(2, '0');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.l10n.ldvScanWith('BrainiacPlus'),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _platform == DevicePlatform.ios
              ? context.l10n.ldvScanIos
              : context.l10n.ldvScanAndroid,
          style: SettingsText.helper,
        ),
        const SizedBox(height: 14),
        Center(
          child: PairingQr(
            key: ValueKey('devices.sheet.qr.${invite.code}'),
            data: link,
            size: 220,
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            context.l10n.ldvValidFor('$mm:$ss'),
            key: const ValueKey('devices.sheet.countdown'),
            style: SettingsText.detail,
          ),
        ),
        const SizedBox(height: 10),
        Center(
          child: _ReachChip(
            hasLan: hasLan,
            hasTailnet: hasTailnet,
            hasRelay: hasRelay,
          ),
        ),
        const SizedBox(height: 6),
        // Vale anche sulla Wi-Fi di casa: il telefono riconosce questo
        // computer dall'impronta nel QR.
        Center(
          child: Text(
            context.l10n.ldvEncrypted,
            textAlign: TextAlign.center,
            style: SettingsText.detail,
          ),
        ),
        // Con la tailnet come sola strada fuori casa: cosa serve sul
        // telefono. Col punto d'incontro acceso Tailscale non serve.
        if (hasTailnet && !hasRelay) ...[
          const SizedBox(height: 6),
          Text(
            hasLan
                ? context.l10n.ldvHomeAndAway
                : context.l10n.ldvNoHomeAddress,
            textAlign: TextAlign.center,
            style: hasLan
                ? SettingsText.helper
                : const TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: HudTheme.amber,
                  ),
          ),
          const TailnetHealthNote(),
        ],
        const SizedBox(height: 12),
        SelectableText(
          hasLan && hasTailnet
              ? context.l10n.ldvManualBoth(
                  '${lan.address}:$port',
                  '${tailnet.address}:$port',
                  formatPairingCode(invite.code),
                )
              : context.l10n.ldvManualOne(
                  '${home.address}:$port',
                  formatPairingCode(invite.code),
                ),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 12.5,
            color: Colors.white70,
          ),
        ),
        _earWarning(),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Flexible(
              child: Text(
                context.l10n.ldvWaitingPhone,
                style: TextStyle(fontSize: 13, color: Colors.white),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Avvisa prima, sul computer, quello che il telefono si sentirebbe dire
  /// dopo («il computer non sta ascoltando»), con l'azione che lo sistema.
  Widget _earWarning() {
    final settings = ref.watch(extendedSettingsProvider);
    // Il primo telefono che si collega diventa la sorgente dell'orecchio
    // (onPaired): un collegamento di prima non conta.
    final firstDevice = settings.linkedDevices.linkable.isEmpty;
    final String? problem;
    if (!settings.ambientListeningEnabled) {
      problem = context.l10n.ldvEarOff;
    } else if (!firstDevice && settings.micSource != MicSource.phone) {
      problem = context.l10n.ldvEarLocal;
    } else {
      problem = null;
    }
    if (problem == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: HudTheme.amber.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              problem,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: HudTheme.amber,
              ),
            ),
            const SizedBox(height: 8),
            SettingsAction(
              key: const ValueKey('devices.sheet.listen'),
              icon: AppIcons.ear,
              label: context.l10n.ldvListenPhone,
              onPressed: () =>
                  ref.read(deviceLinkActionsProvider).listenFromPhone(),
            ),
          ],
        ),
      ),
    );
  }

  // ── Passo 3 ──────────────────────────────────────────────────────────

  Widget _doneStep() {
    final device = _linked!;
    final talking = ref.watch(streamingDeviceProvider).valueOrNull == device.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(AppIcons.checkCircle, color: HudTheme.ok, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.l10n.ldvLinked(device.name),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          talking
              ? context.l10n.ldvTalking
              : context.l10n.ldvPressOnPhone(
                  // BrainiacPlus for iPhone speaks Italian only.
                  _platform == DevicePlatform.ios
                      ? 'Parla'
                      : context.l10n.ldvTalkButtonAndroid,
                ),
          style: talking
              ? const TextStyle(fontSize: 13, color: HudTheme.ok)
              : SettingsText.helper,
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.ldvOwnKey(context.l10n.spDevices),
          style: SettingsText.detail,
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerRight,
          child: SettingsAction(
            key: const ValueKey('devices.sheet.done'),
            weight: ActionWeight.primary,
            icon: AppIcons.check,
            label: context.l10n.ldvFinish,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }
}

class _PlatformCard extends StatelessWidget {
  final DevicePlatform platform;
  final bool selected;
  final VoidCallback onTap;

  const _PlatformCard({
    required this.platform,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        key: ValueKey('devices.sheet.platform.${platform.name}'),
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          decoration: BoxDecoration(
            color: selected
                ? HudTheme.accent.withValues(alpha: 0.14)
                : Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? HudTheme.accent : Colors.white24,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              const Icon(AppIcons.smartphone, color: Colors.white, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      platform.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text('app BrainiacPlus', style: SettingsText.detail),
                  ],
                ),
              ),
              if (selected)
                const Icon(AppIcons.check, color: HudTheme.accent, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class _Check extends StatelessWidget {
  final bool ok;
  final String label;

  const _Check({required this.ok, required this.label});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            ok ? AppIcons.checkCircle : AppIcons.warning,
            size: 16,
            color: ok ? HudTheme.ok : HudTheme.amber,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: ok ? Colors.white : HudTheme.amber,
            ),
          ),
        ),
      ],
    ),
  );
}

class _CopyableCommand extends StatelessWidget {
  final String command;

  const _CopyableCommand(this.command);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(left: 12),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.3),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        Expanded(
          child: SelectableText(
            command,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              color: Colors.white,
            ),
          ),
        ),
        IconButton(
          tooltip: context.l10n.ldvCopyCommand,
          icon: const Icon(AppIcons.copy, size: 16, color: Colors.white70),
          onPressed: () => Clipboard.setData(ClipboardData(text: command)),
        ),
      ],
    ),
  );
}

class _ReachChip extends StatelessWidget {
  final bool hasLan;
  final bool hasTailnet;
  final bool hasRelay;

  const _ReachChip({
    required this.hasLan,
    required this.hasTailnet,
    required this.hasRelay,
  });

  @override
  Widget build(BuildContext context) {
    // Verde solo quando vale in casa e fuori; ogni «solo» è un limite. Fuori
    // casa passa dal punto d'incontro; Tailscale solo se è spento.
    final away = hasRelay || hasTailnet;
    final both = away && hasLan;
    final color = both ? HudTheme.ok : HudTheme.amber;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(away ? AppIcons.globe : AppIcons.wifi, size: 15, color: color),
          const SizedBox(width: 7),
          Flexible(
            child: Text(switch ((hasLan, hasRelay, hasTailnet)) {
              (true, true, _) => context.l10n.ldvReachBoth,
              (false, true, _) => context.l10n.ldvReachAnywhere,
              (true, false, true) => context.l10n.ldvReachTailscale,
              (true, false, false) => context.l10n.ldvReachHome,
              (false, false, _) => context.l10n.ldvReachTailnet,
            }, style: TextStyle(fontSize: 12, color: color)),
          ),
        ],
      ),
    );
  }
}
