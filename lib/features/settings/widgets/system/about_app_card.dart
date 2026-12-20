import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/config/app_version.dart';
import '../../../../core/legal/bundled_licenses.dart';
import '../../../../core/l10n/app_language.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/brand.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../devices/store_links.dart';
import '../settings_card.dart';
import '../settings_text.dart';
import '../status_pill.dart';

/// Apre un link nel browser. Sostituibile nei test.
typedef AboutOpenLink = Future<bool> Function(Uri uri);

Future<bool> _openExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// Il sistema in due parole: «Linux 6.18.44» invece della riga intera del
/// kernel («Linux 6.18.44 #1 SMP PREEMPT_DYNAMIC …»), che porta data e
/// opzioni di compilazione.
String shortOsVersion(String os, String version) {
  final name = os.isEmpty ? os : '${os[0].toUpperCase()}${os.substring(1)}';
  final words = version.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final rest = words.skipWhile((w) => w.toLowerCase() == os.toLowerCase());
  return rest.isEmpty ? name : '$name ${rest.first}';
}

/// «3.14.0»: la versione di Dart senza canale e data.
String shortDartVersion(String version) => version.split(' ').first;

/// Le informazioni da incollare in una segnalazione: versione, build,
/// sistema, Dart. Niente percorsi né nomi della macchina.
String aboutClipboardText({required String os, required String dart}) =>
    'BrainiacPlus $kAppVersion ($kAppBuildNumber) · $os · Dart $dart';

/// In fondo a Sistema: chi è l'app. Marchio, versione e build, su che
/// sistema gira, cosa usa per pensare, i link (sito, privacy, termini,
/// licenze) e i crediti. «Copia» mette le informazioni per una
/// segnalazione negli appunti.
class AboutAppCard extends StatelessWidget {
  final AboutOpenLink openLink;

  /// Il sistema e Dart, sostituibili nei test.
  final String? os;
  final String? dart;

  const AboutAppCard({
    super.key,
    this.openLink = _openExternal,
    this.os,
    this.dart,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final os =
        this.os ??
        shortOsVersion(
          Platform.operatingSystem,
          Platform.operatingSystemVersion,
        );
    final dart = this.dart ?? shortDartVersion(Platform.version);
    final site = AppStoreChannel.site.url!;
    final facts = <(IconData, String, String)>[
      (AppIcons.sparkles, t.aboutVersion, kAppVersion),
      (AppIcons.hash, t.aboutBuild, kAppBuildNumber),
      (AppIcons.typeDesktop, t.aboutSystem, os),
      (AppIcons.code, t.aboutRuntime, 'Flutter · Dart $dart'),
      (
        AppIcons.ai,
        t.aboutEngines,
        'Ollama · DS4 · Qwen (llama.cpp) · ComfyUI',
      ),
      (
        AppIcons.globe,
        t.aboutLanguages,
        '${AppLanguage.supportedLocales.length}',
      ),
      (AppIcons.shieldCheck, t.aboutData, t.aboutDataValue),
    ];
    final links = <(String, String, IconData, VoidCallback)>[
      (
        'site',
        t.aboutSite,
        AppIcons.globe,
        () => unawaited(openLink(Uri.parse(site))),
      ),
      (
        'privacy',
        t.aboutPrivacy,
        AppIcons.shieldCheck,
        () => unawaited(openLink(Uri.parse('$site/privacy'))),
      ),
      (
        'terms',
        t.aboutTerms,
        AppIcons.fileText,
        () => unawaited(openLink(Uri.parse('$site/terms'))),
      ),
      (
        'licenses',
        t.aboutLicenses,
        AppIcons.license,
        () {
          registerBundledLicenses();
          showLicensePage(
            context: context,
            applicationName: 'BrainiacPlus',
            applicationVersion: '$kAppVersion ($kAppBuildNumber)',
            applicationIcon: const Padding(
              padding: EdgeInsets.all(8),
              child: BrandMark(size: 48),
            ),
          );
        },
      ),
    ];

    return SettingsCard(
      key: const ValueKey('settings.system.about'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Il marchio grande, come una copertina.
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Brand.violet.withValues(alpha: 0.35),
                  Brand.coral.withValues(alpha: 0.16),
                ],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              children: [
                const BrandMark(size: 56),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: 'BRAINIAC',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                TextSpan(
                                  text: ' PLUS',
                                  style: TextStyle(
                                    color: HudTheme.accent,
                                    fontWeight: FontWeight.w300,
                                  ),
                                ),
                              ],
                            ),
                            style: TextStyle(fontSize: 18, letterSpacing: 3),
                          ),
                          StatusPill(
                            label: 'v$kAppVersion · ${t.aboutBeta}',
                            tone: StatusTone.warning,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        t.aboutTagline,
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
          ),
          const SizedBox(height: 16),
          for (final (icon, label, value) in facts)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 15, color: HudTheme.violetSoft),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 150,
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
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (id, label, icon, onTap) in links)
                OutlinedButton.icon(
                  key: ValueKey('settings.about.$id'),
                  onPressed: onTap,
                  icon: Icon(icon, size: 15),
                  label: Text(label),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                ),
              OutlinedButton.icon(
                key: const ValueKey('settings.about.copy'),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(
                      text: aboutClipboardText(os: os, dart: dart),
                    ),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.maybeOf(
                    context,
                  )?.showSnackBar(SnackBar(content: Text(t.aboutCopied)));
                },
                icon: const Icon(AppIcons.copy, size: 15),
                label: Text(t.aboutCopy),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(t.aboutCredits, style: SettingsText.helper),
        ],
      ),
    );
  }
}
