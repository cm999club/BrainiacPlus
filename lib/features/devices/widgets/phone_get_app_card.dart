import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/brand.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/widgets/pairing_qr.dart';
import '../../settings/widgets/settings_action.dart';
import '../../settings/widgets/settings_card.dart';
import '../../settings/widgets/settings_text.dart';
import '../../settings/widgets/status_pill.dart';
import '../store_links.dart';
import 'link_device_sheet.dart';

/// Apre un link nel browser. Sostituibile nei test.
typedef OpenLink = Future<bool> Function(Uri uri);

Future<bool> _openExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// «Porta BrainiacPlus sul telefono»: cosa fa l'app sul telefono, i codici
/// da inquadrare per scaricarla (sito, Google Play, App Store) e il passo
/// dopo, collegarla a questo computer.
///
/// Un negozio senza pagina pubblica non ha codice: dice «In arrivo»
/// ([AppStoreChannel.live]).
class PhoneGetAppCard extends StatelessWidget {
  final OpenLink openLink;

  const PhoneGetAppCard({super.key, this.openLink = _openExternal});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return SettingsCard(
      key: const ValueKey('settings.devices.getApp'),
      // Un gruppo suo: i codici sono una griglia, e senza il Tab saltava
      // fra le card in ordine di lettura dell'intera scheda.
      child: FocusTraversalGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Hero(),
            const SizedBox(height: 18),
            for (final (icon, text) in [
              (AppIcons.mic, t.gapPointVoice),
              (AppIcons.chat, t.gapPointProjects),
              (AppIcons.inbox, t.gapPointFiles),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: HudTheme.violet.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(icon, size: 15, color: HudTheme.violetSoft),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        text,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 20),
            Row(
              children: [
                const Icon(AppIcons.scanQr, size: 16, color: Colors.white70),
                const SizedBox(width: 8),
                Text(t.gapScanTitle, style: SettingsText.cardTitle),
              ],
            ),
            const SizedBox(height: 4),
            Text(t.gapScanBody, style: SettingsText.helper),
            const SizedBox(height: 14),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final channel in AppStoreChannel.values)
                  _StoreTile(channel: channel, openLink: openLink),
              ],
            ),
            const SizedBox(height: 18),
            Align(
              alignment: Alignment.centerLeft,
              child: SettingsAction(
                key: const ValueKey('devices.getApp.link'),
                icon: AppIcons.qrCode,
                label: t.gapThenLink,
                onPressed: () => showLinkDeviceSheet(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Il marchio, la promessa e la «Beta».
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Brand.violet.withValues(alpha: 0.35),
            HudTheme.accent.withValues(alpha: 0.18),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BrandMark(size: 48),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      t.gapHeroTitle,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    StatusPill(label: t.gapBeta, tone: StatusTone.warning),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  t.gapHeroBody,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Un posto da cui scaricare: il codice se la pagina c'è, «In arrivo» se
/// no.
class _StoreTile extends StatelessWidget {
  final AppStoreChannel channel;
  final OpenLink openLink;

  const _StoreTile({required this.channel, required this.openLink});

  static const _qr = 132.0;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final (title, sub, icon, soon) = switch (channel) {
      AppStoreChannel.site => (t.gapSite, t.gapSiteSub, AppIcons.globe, ''),
      AppStoreChannel.googlePlay => (
        t.gapGooglePlay,
        t.gapAndroid,
        AppIcons.play,
        t.gapPlaySoon,
      ),
      AppStoreChannel.appStore => (
        t.gapAppStore,
        t.gapIphone,
        AppIcons.appStore,
        t.gapStoreSoon,
      ),
    };
    final url = channel.scannable;
    return Container(
      key: ValueKey('devices.getApp.${channel.name}'),
      width: _qr + 28,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: url != null
              ? HudTheme.violetSoft.withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: HudTheme.violetSoft),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          Text(sub, style: SettingsText.detail),
          const SizedBox(height: 10),
          if (url != null)
            PairingQr(data: url, size: _qr, semanticsLabel: t.gapQrLabel(title))
          else
            _Soon(size: _qr, label: t.gapSoon, note: soon),
          if (url != null) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  key: ValueKey('devices.getApp.copy.${channel.name}'),
                  tooltip: t.gapCopy,
                  icon: const Icon(AppIcons.copy, size: 16),
                  color: Colors.white70,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: url));
                    if (!context.mounted) return;
                    ScaffoldMessenger.maybeOf(
                      context,
                    )?.showSnackBar(SnackBar(content: Text(t.gapCopied)));
                  },
                ),
                IconButton(
                  key: ValueKey('devices.getApp.open.${channel.name}'),
                  tooltip: t.gapOpen,
                  icon: const Icon(AppIcons.externalLink, size: 16),
                  color: Colors.white70,
                  onPressed: () => unawaited(openLink(Uri.parse(url))),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Il posto del codice di un negozio che non c'è ancora.
class _Soon extends StatelessWidget {
  final double size;
  final String label;
  final String note;

  const _Soon({required this.size, required this.label, required this.note});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      constraints: BoxConstraints(minHeight: size),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        color: Colors.white.withValues(alpha: 0.02),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(AppIcons.hourglass, size: 18, color: Colors.white54),
          const SizedBox(height: 6),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            note,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 11.5,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}
