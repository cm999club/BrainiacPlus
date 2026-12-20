import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../settings/widgets/settings_action.dart';
import '../../settings/widgets/settings_status_line.dart';
import '../../settings/widgets/settings_text.dart';
import '../relay_worker_kit.dart';

/// Dove si crea l'account: la registrazione, che porta poi alla dashboard.
final kCloudflareSignUp = Uri.parse('https://dash.cloudflare.com/sign-up');

/// «Usa il tuo Cloudflare (gratis)», dentro la card «Fuori casa»: i passi
/// per pubblicare il punto d'incontro sul proprio account, con i tre aiuti
/// che li accorciano (aprire Cloudflare, preparare la cartella, copiare i
/// comandi). La guida intera è il `README.md` che finisce nella cartella.
///
/// Chiusa di serie: chi usa il punto d'incontro già pronto non la vede.
class RelayOwnCloudflare extends StatefulWidget {
  const RelayOwnCloudflare({super.key, this.load, this.home, this.openUrl});

  /// Legge un file del Worker; di serie gli asset dell'app (`relay/…`).
  final Future<String> Function(String file)? load;

  /// La home dove va la cartella; di serie `$HOME`.
  final String? home;

  /// Apre un indirizzo; di serie il browser della persona.
  final Future<bool> Function(Uri uri)? openUrl;

  @override
  State<RelayOwnCloudflare> createState() => _RelayOwnCloudflareState();
}

class _RelayOwnCloudflareState extends State<RelayOwnCloudflare> {
  bool _open = false;
  bool _busy = false;
  (StatusLineTone, String)? _note;

  String get _folder => relayWorkerFolder(home: widget.home);

  Future<void> _prepare() async {
    final t = context.l10n;
    setState(() => _busy = true);
    (StatusLineTone, String) note;
    try {
      await prepareRelayWorker(
        _folder,
        widget.load ?? (f) => rootBundle.loadString('relay/$f'),
      );
      note = (StatusLineTone.ok, t.rlyOwnPrepared(_folder));
    } on Object catch (e) {
      final reason = e is FileSystemException ? e.message : '$e';
      note = (StatusLineTone.missing, t.rlyOwnPrepareFailed(reason));
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = note;
    });
  }

  Future<void> _copy() async {
    final t = context.l10n;
    await Clipboard.setData(ClipboardData(text: relayWorkerCommands(_folder)));
    if (!mounted) return;
    setState(() => _note = (StatusLineTone.ok, t.rlyOwnCopied));
  }

  Future<void> _openCloudflare() async {
    final open =
        widget.openUrl ??
        (u) => launchUrl(u, mode: LaunchMode.externalApplication);
    await open(kCloudflareSignUp);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            key: const ValueKey('settings.devices.relay.own'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  const Icon(AppIcons.cloud, size: 16, color: Colors.white70),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(t.rlyOwnTitle, style: SettingsText.fieldLabel),
                  ),
                  Icon(
                    _open ? AppIcons.chevronUp : AppIcons.chevronDown,
                    size: 16,
                    color: Colors.white70,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open) ...[
          const SizedBox(height: 6),
          Text(t.rlyOwnExplain, style: SettingsText.helper),
          const SizedBox(height: 8),
          for (final step in [
            t.rlyOwnStep1,
            t.rlyOwnStep2,
            t.rlyOwnStep3,
            t.rlyOwnStep4,
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(step, style: SettingsText.helper),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SettingsAction(
                key: const ValueKey('settings.devices.relay.own.open'),
                label: t.rlyOwnOpen,
                icon: AppIcons.externalLink,
                onPressed: _openCloudflare,
              ),
              SettingsAction(
                key: const ValueKey('settings.devices.relay.own.prepare'),
                label: t.rlyOwnPrepare,
                icon: AppIcons.folderOpen,
                busy: _busy,
                onPressed: _prepare,
              ),
              SettingsAction(
                key: const ValueKey('settings.devices.relay.own.copy'),
                label: t.rlyOwnCopy,
                icon: AppIcons.copy,
                onPressed: _copy,
              ),
            ],
          ),
          if (_note case (final tone, final label)) ...[
            const SizedBox(height: 8),
            StatusLine.sentence(tone: tone, label: label),
          ],
        ],
      ],
    );
  }
}
