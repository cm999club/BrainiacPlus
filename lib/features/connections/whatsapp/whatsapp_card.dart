import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/local_services/io/service_kit_machine.dart';
import '../../../core/local_services/service_kit.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/widgets/install/system_install_banner.dart';
import '../../../core/widgets/service_mark.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/whatsapp/io/openwa_container.dart';
import '../../../core/whatsapp/openwa_client.dart';
import '../../../core/whatsapp/whatsapp_link.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../connections_screen.dart' show CommandBox;
import '../local_services/local_services_section.dart'
    show localServicesUpProvider, serviceKitMachineProvider;
import 'whatsapp_page.dart';
import 'whatsapp_providers.dart';
import 'whatsapp_web_screen.dart';

export 'whatsapp_providers.dart' show whatsappLinkProvider;

/// How often the card reads again while something moves by itself (a
/// container starting, a code that renews, a phone finishing).
const kWhatsappPollEvery = Duration(seconds: 3);

/// The WhatsApp section of «Connessioni» (spec
/// 2026-12-10-whatsapp-personale-design, phase F0): where the personal
/// OpenWA is, «Avvia» for its container, «Collega» for the session, and the
/// code to scan. It reads the state, never a key: no key value is ever on
/// screen.
class WhatsappCard extends ConsumerStatefulWidget {
  const WhatsappCard({super.key});

  @override
  ConsumerState<WhatsappCard> createState() => _WhatsappCardState();
}

class _WhatsappCardState extends ConsumerState<WhatsappCard> {
  WhatsappLinkState? _state;
  bool _reading = false;
  bool _busy = false;
  String? _failure;
  Timer? _poll;

  /// What the last action did, step by step, for «Dettagli».
  List<String> _lastAction = const [];
  bool _showDetails = false;
  String? _logs;
  bool _loadingLogs = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// A `whatsapp.yml` the person wrote: theirs to start.
  bool get _ownFile =>
      ref.read(serviceKitMachineProvider).state(KitService.whatsapp) ==
      KitState.theirs;

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    _poll?.cancel();
    WhatsappLinkState next;
    try {
      next = await ref.read(whatsappLinkProvider).read();
    } catch (e) {
      next = WhatsappLinkState(WhatsappStep.failed, message: '$e');
    }
    _reading = false;
    if (!mounted) return;
    final changed = _state?.step != next.step;
    setState(() => _state = next);
    // The Connessioni menu says the same as the card.
    if (changed) ref.invalidate(whatsappHubStepProvider);
    if (next.moving) _poll = Timer(kWhatsappPollEvery, _read);
  }

  Future<void> _act(
    Future<String?> Function(WhatsappLink link, void Function(String) log)
    action,
  ) async {
    final steps = <String>[];
    setState(() {
      _busy = true;
      _failure = null;
      _lastAction = steps;
    });
    String? failure;
    try {
      failure = await action(ref.read(whatsappLinkProvider), steps.add);
    } on OpenWaException catch (e) {
      failure = e.message;
      if (!steps.contains(e.debugLine)) steps.add(e.debugLine);
    } catch (e) {
      failure = '$e';
      steps.add('$e');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failure = failure;
      _lastAction = List.unmodifiable(steps);
    });
    await _read();
  }

  Future<void> _start() => _act((link, log) async {
    final r = await link.container.start();
    log(
      'docker start ${OpenWaContainerControl.containerName}: '
      '${r.ok ? 'ok' : 'errore'}${r.message.trim().isEmpty ? '' : ' · ${r.message.trim()}'}',
    );
    return r.ok ? null : r.message;
  });

  Future<void> _install() => _act((link, log) async {
    final r = await ref
        .read(serviceKitMachineProvider)
        .prepareAndStart(KitService.whatsapp);
    log('OpenWA: ${r.message.trim()}');
    ref.invalidate(localServicesUpProvider);
    return r.ok ? null : r.message;
  });

  Future<void> _link() => _act((link, log) async {
    await link.link(onStep: log);
    return null;
  });

  Future<void> _loadLogs() async {
    setState(() => _loadingLogs = true);
    final r = await ref.read(whatsappLinkProvider).container.logs();
    if (!mounted) return;
    setState(() {
      _loadingLogs = false;
      _logs = r.message.trim().isEmpty ? '—' : r.message.trimRight();
    });
  }

  /// Everything «Dettagli» shows, as text to paste in a message.
  String _detailsText() {
    final t = context.l10n;
    return [
      t.waDetailsNow,
      ...?_state?.details,
      ?_state?.message,
      if (_lastAction.isNotEmpty) ...[
        '',
        t.waDetailsLastAction,
        ..._lastAction,
      ],
      if (_logs case final l?) ...['', t.waDetailsLogsTitle, l],
    ].join('\n');
  }

  void _openWeb() => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const WhatsappWebScreen()));

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final s = _state;
    final step = s?.step;
    final linked = step == WhatsappStep.ready;
    final tone = switch (step) {
      null => Colors.white.withValues(alpha: 0.3),
      WhatsappStep.ready => HudTheme.ok,
      WhatsappStep.failed ||
      WhatsappStep.disconnected ||
      WhatsappStep.notOurs ||
      WhatsappStep.noAdminKey => HudTheme.danger,
      _ => HudTheme.amber,
    };
    final body = switch (step) {
      null => t.cnChecking,
      WhatsappStep.noDocker => t.waNoDocker,
      WhatsappStep.dockerUnavailable => t.waDockerUnavailable,
      WhatsappStep.containerMissing => _ownFile ? t.waMissing : t.waInstallBody,
      WhatsappStep.notOurs => t.waNotOurs,
      WhatsappStep.stopped => t.waStopped,
      WhatsappStep.starting => t.waStarting,
      WhatsappStep.noAdminKey => t.waNoAdminKey,
      WhatsappStep.notLinked => t.waNotLinked,
      WhatsappStep.preparing => t.waPreparing,
      WhatsappStep.qr => t.waQrHowTo,
      WhatsappStep.authenticating => t.waAuthenticating,
      WhatsappStep.ready => t.waLinkedBody,
      WhatsappStep.disconnected => t.waDisconnected,
      WhatsappStep.failed => t.waFailed,
    };
    final title = switch (step) {
      WhatsappStep.ready => t.waLinkedAs(s?.pushName ?? s?.phone ?? t.waTitle),
      WhatsappStep.qr => t.waQrTitle,
      _ => t.waTitle,
    };
    final png = s?.qr?.pngBytes;

    return Container(
      key: const ValueKey('wa.card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tone.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // WhatsApp's own glyph (user's request of 2026-12-18).
              const ServiceMark(logos: [ServiceLogo.whatsApp], size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      key: const ValueKey('wa.title'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      t.waWhere,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (step != null)
                Container(
                  key: const ValueKey('wa.status'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    linked ? t.waStatusLinked : t.waStatusTodo,
                    style: TextStyle(color: tone, fontSize: 11),
                  ),
                ),
              IconButton(
                key: const ValueKey('wa.recheck'),
                onPressed: _busy || _reading ? null : _read,
                icon: const Icon(AppIcons.refresh, size: 16),
                color: Colors.white.withValues(alpha: 0.6),
                tooltip: t.cnRecheck,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            body,
            key: const ValueKey('wa.body'),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 12,
              height: 1.4,
            ),
          ),
          if (s?.message case final why?
              when step == WhatsappStep.dockerUnavailable ||
                  step == WhatsappStep.failed ||
                  step == WhatsappStep.disconnected) ...[
            const SizedBox(height: 4),
            Text(
              why,
              key: const ValueKey('wa.reason'),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 11,
              ),
            ),
          ],
          if (step == WhatsappStep.noDocker) ...[
            const SizedBox(height: 8),
            SystemInstallBanner(
              key: const ValueKey('wa.docker-missing'),
              id: 'docker',
              name: 'Docker',
              message: t.sysDockerMissing,
              onInstalled: _read,
            ),
          ],
          if (step == WhatsappStep.containerMissing && _ownFile) ...[
            const SizedBox(height: 8),
            const CommandBox(command: OpenWaContainerControl.createCommand),
          ],
          if (png != null) ...[
            const SizedBox(height: 12),
            Center(
              child: Container(
                key: const ValueKey('wa.qr'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Image.memory(
                  Uint8List.fromList(png),
                  width: 220,
                  height: 220,
                  filterQuality: FilterQuality.none,
                  gaplessPlayback: true,
                ),
              ),
            ),
          ],
          if (s?.phone case final phone? when linked) ...[
            const SizedBox(height: 10),
            Row(
              key: const ValueKey('wa.row.number'),
              children: [
                Icon(
                  AppIcons.smartphone,
                  size: 13,
                  color: Colors.white.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 6),
                Text(
                  '${t.waRowNumber}: +$phone',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ],
            ),
          ],
          if (linked) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Tooltip(
                  message: t.waOpenWebTip,
                  child: FilledButton.icon(
                    key: const ValueKey('wa.open-web'),
                    onPressed: _openWeb,
                    icon: const Icon(AppIcons.globe, size: 15),
                    label: Text(t.waOpenWeb),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('wa.open-page'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const WhatsappPage(),
                    ),
                  ),
                  icon: const Icon(AppIcons.chat, size: 15),
                  label: Text(t.waOpenPage),
                ),
              ],
            ),
          ],
          if (!linked && step != null) ...[
            const SizedBox(height: 10),
            Text(
              t.waRisk,
              key: const ValueKey('wa.risk'),
              style: const TextStyle(
                color: HudTheme.amber,
                fontSize: 11.5,
                height: 1.4,
              ),
            ),
          ],
          if (_failure case final f?) ...[
            const SizedBox(height: 8),
            Text(
              t.waActionFailed(f),
              key: const ValueKey('wa.failure'),
              style: const TextStyle(color: HudTheme.danger, fontSize: 12),
            ),
          ],
          if (_actionFor(step) case final action?) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              key: ValueKey('wa.action.${action.id}'),
              onPressed: _busy ? null : action.run,
              icon: _busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(action.icon, size: 15),
              label: Text(action.label),
            ),
          ],
          if (step != null) ...[const SizedBox(height: 10), _detailsBlock(t)],
        ],
      ),
    );
  }

  Widget _detailsBlock(AppLocalizations t) {
    final dim = Colors.white.withValues(alpha: 0.6);
    const mono = TextStyle(
      color: Colors.white,
      fontFamily: 'monospace',
      fontSize: 11,
      height: 1.45,
    );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Text(
        text,
        style: TextStyle(color: dim, fontSize: 10.5, letterSpacing: 0.8),
      ),
    );
    final now = [...?_state?.details, ?_state?.message];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          key: const ValueKey('wa.details.toggle'),
          onPressed: () => setState(() => _showDetails = !_showDetails),
          icon: Icon(
            _showDetails ? AppIcons.chevronUp : AppIcons.chevronDown,
            size: 14,
          ),
          label: Text(_showDetails ? t.waDetailsHide : t.waDetails),
          style: TextButton.styleFrom(
            foregroundColor: dim,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            visualDensity: VisualDensity.compact,
          ),
        ),
        if (_showDetails)
          Container(
            key: const ValueKey('wa.details'),
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading(t.waDetailsNow),
                SelectableText(now.join('\n'), style: mono),
                if (_lastAction.isNotEmpty) ...[
                  heading(t.waDetailsLastAction),
                  SelectableText(
                    _lastAction.join('\n'),
                    key: const ValueKey('wa.details.last'),
                    style: mono,
                  ),
                ],
                if (_logs case final logs?) ...[
                  heading(t.waDetailsLogsTitle),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: SingleChildScrollView(
                      reverse: true,
                      child: SelectableText(
                        logs,
                        key: const ValueKey('wa.details.logs'),
                        style: mono.copyWith(fontSize: 10.5),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('wa.details.copy'),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.maybeOf(context);
                        await Clipboard.setData(
                          ClipboardData(text: _detailsText()),
                        );
                        messenger?.showSnackBar(
                          SnackBar(content: Text(t.waDetailsCopied)),
                        );
                      },
                      icon: const Icon(AppIcons.copy, size: 14),
                      label: Text(t.waDetailsCopy),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('wa.details.logs.load'),
                      onPressed: _loadingLogs ? null : _loadLogs,
                      icon: const Icon(AppIcons.terminal, size: 14),
                      label: Text(t.waDetailsLogs),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  ({String id, String label, IconData icon, VoidCallback run})? _actionFor(
    WhatsappStep? step,
  ) {
    final t = context.l10n;
    return switch (step) {
      WhatsappStep.containerMissing when !_ownFile => (
        id: 'install',
        label: _busy ? t.seoInstalling : t.commonInstall,
        icon: AppIcons.download,
        run: _install,
      ),
      WhatsappStep.stopped => (
        id: 'start',
        label: t.waStart,
        icon: AppIcons.play,
        run: _start,
      ),
      WhatsappStep.notLinked => (
        id: 'link',
        label: t.waLink,
        icon: AppIcons.qrCode,
        run: _link,
      ),
      WhatsappStep.disconnected || WhatsappStep.failed => (
        id: 'relink',
        label: t.waRelink,
        icon: AppIcons.qrCode,
        run: _link,
      ),
      _ => null,
    };
  }
}
