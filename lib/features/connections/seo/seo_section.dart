import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/host_os_kind.dart';
import '../../../core/seo/seo_catalog.dart';
import '../../../core/seo/seo_local.dart';
import '../../../core/seo/seo_services.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/install/system_install_banner.dart';
import '../../../core/widgets/install/system_install_flow.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'seo_providers.dart';
import 'seo_web_screen.dart';

/// The SEO section of «Connessioni» (spec 2026-12-14-seo-tools-design):
/// the three tools on this computer, then the four Docker services.
class SeoSection extends StatelessWidget {
  const SeoSection({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final local = kSeoTools.where((x) => x.kind == SeoToolKind.local);
    return Column(
      key: const ValueKey('seo.section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t.seoIntro,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.65),
            fontSize: 12,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 16),
        _GroupTitle(t.seoGroupLocal),
        for (final tool in local) ...[
          SeoLocalCard(tool: tool),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 8),
        _GroupTitle(t.seoGroupServices),
        Consumer(
          builder: (context, ref, _) {
            ref.watch(seoVersionProvider);
            if (ref.watch(seoMachineProvider).dockerPath != null) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SystemInstallBanner(
                key: const ValueKey('seo.docker-missing'),
                id: 'docker',
                name: 'Docker',
                message: t.sysDockerMissing,
                onInstalled: () => ref.invalidate(seoMachineProvider),
              ),
            );
          },
        ),
        for (final id in kSeoServices) ...[
          SeoServiceCard(tool: seoTool(id)),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.55),
        fontSize: 11,
        letterSpacing: 1.2,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// What a tool does, in the person's words.
String seoRoleOf(AppLocalizations t, SeoToolId id) => switch (id) {
  SeoToolId.serpbear => t.seoRoleSerpbear,
  SeoToolId.seonaut => t.seoRoleSeonaut,
  SeoToolId.unlighthouse => t.seoRoleUnlighthouse,
  SeoToolId.umami => t.seoRoleUmami,
  SeoToolId.plausible => t.seoRolePlausible,
  SeoToolId.lychee => t.seoRoleLychee,
  SeoToolId.crawl4ai => t.seoRoleCrawl4ai,
};

IconData seoIconOf(SeoToolId id) => switch (id) {
  SeoToolId.serpbear => AppIcons.search,
  SeoToolId.seonaut => AppIcons.radar,
  SeoToolId.unlighthouse => AppIcons.zap,
  SeoToolId.umami || SeoToolId.plausible => AppIcons.activity,
  SeoToolId.lychee => AppIcons.unlink,
  SeoToolId.crawl4ai => AppIcons.fileText,
};

/// The frame every SEO card shares: icon, name, role, status chip,
/// licence and version, the source link, then [children].
class _SeoFrame extends StatelessWidget {
  const _SeoFrame({
    required this.tool,
    required this.status,
    required this.tone,
    required this.children,
  });

  final SeoTool tool;
  final String status;
  final Color tone;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final muted = Colors.white.withValues(alpha: 0.6);
    return Container(
      key: ValueKey('seo.card.${tool.id.name}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tone.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: HudTheme.violetSoft.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  seoIconOf(tool.id),
                  size: 17,
                  color: HudTheme.violetSoft,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tool.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      seoRoleOf(t, tool.id),
                      style: TextStyle(color: muted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              Container(
                key: ValueKey('seo.status.${tool.id.name}'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  status,
                  style: TextStyle(color: tone, fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            '${t.seoReplaces(tool.replaces)} · '
            '${t.seoLicence(tool.licence, tool.version)} · ${tool.repoUrl}',
            style: TextStyle(color: muted, fontSize: 11),
          ),
          if (tool.attribution case final a?) ...[
            const SizedBox(height: 4),
            Text(
              a,
              key: ValueKey('seo.attribution.${tool.id.name}'),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 10.5,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
          ...children,
        ],
      ),
    );
  }
}

Widget _spinner() => const SizedBox(
  width: 14,
  height: 14,
  child: CircularProgressIndicator(strokeWidth: 2),
);

/// A scrollable, selectable box for a report or a page's text, with copy.
class _OutputBox extends StatelessWidget {
  const _OutputBox({required this.text, required this.keyName});
  final String text;
  final String keyName;

  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey(keyName),
    margin: const EdgeInsets.only(top: 10),
    constraints: const BoxConstraints(maxHeight: 320),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Stack(
      children: [
        SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 10, 40, 10),
          child: SelectableText(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontFamily: 'monospace',
              height: 1.4,
            ),
          ),
        ),
        Positioned(
          right: 4,
          top: 4,
          child: IconButton(
            tooltip: context.l10n.seoCopy,
            icon: const Icon(AppIcons.copy, size: 15),
            color: Colors.white.withValues(alpha: 0.6),
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
          ),
        ),
      ],
    ),
  );
}

// ── The tools on this computer ───────────────────────────────────────────

/// lychee, Unlighthouse or Crawl4AI: install (when the app installs it),
/// then an address (or, for lychee, a folder) and «Analizza».
class SeoLocalCard extends ConsumerStatefulWidget {
  const SeoLocalCard({super.key, required this.tool});
  final SeoTool tool;

  @override
  ConsumerState<SeoLocalCard> createState() => _SeoLocalCardState();
}

class _SeoLocalCardState extends ConsumerState<SeoLocalCard> {
  final _target = TextEditingController();
  bool _busy = false;
  String? _step;
  String? _output;
  String? _failure;

  SeoToolId get _id => widget.tool.id;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  Future<void> _install() async {
    final m = ref.read(seoMachineProvider);
    setState(() {
      _busy = true;
      _failure = null;
    });
    ({bool ok, String message}) r;
    try {
      // Off Linux lychee comes from the system's package manager (Homebrew
      // on a Mac; its release page on Windows), with the command on screen.
      if (_id == SeoToolId.lychee && m.os != HostOs.linux) {
        final done = await runSystemInstall(
          context,
          ref,
          ids: const ['lychee'],
          name: 'lychee',
        );
        r = (ok: done?.ok ?? false, message: done?.message ?? '');
      } else {
        r = _id == SeoToolId.lychee
            ? await m.installLychee()
            : await m.installCrawl4ai(
                onStep: (s) {
                  if (mounted) setState(() => _step = s);
                },
              );
      }
    } catch (e) {
      r = (ok: false, message: '$e');
    }
    if (!mounted) return;
    ref.read(seoVersionProvider.notifier).state++;
    setState(() {
      _busy = false;
      _step = null;
      _failure = r.ok || r.message.isEmpty ? null : r.message;
    });
  }

  Future<void> _run() async {
    final t = context.l10n;
    final m = ref.read(seoMachineProvider);
    final text = _target.text.trim();
    final url = seoTargetUrl(text);
    if (url == null && _id != SeoToolId.lychee) {
      setState(() => _failure = t.seoBadTarget);
      return;
    }
    setState(() {
      _busy = true;
      _failure = null;
      _output = null;
    });
    String? output;
    String? failure;
    try {
      switch (_id) {
        case SeoToolId.lychee:
          final r = await m.checkLinks(text);
          r.report == null ? failure = r.message : output = r.message;
        case SeoToolId.unlighthouse:
          final r = await m.checkSpeed(url!);
          r.report == null ? failure = r.message : output = r.message;
        case SeoToolId.crawl4ai:
          final r = await m.pageText(url!);
          r.text == null ? failure = r.message : output = r.text;
        default:
          break;
      }
    } catch (e) {
      failure = '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _output = output;
      _failure = failure == null ? null : t.seoActionFailed(failure);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    ref.watch(seoVersionProvider);
    final m = ref.watch(seoMachineProvider);
    final ready = m.localReady(_id);
    final tone = ready ? HudTheme.ok : HudTheme.amber;
    final status = ready ? t.seoReady : t.seoNotInstalled;
    final installs = _id != SeoToolId.unlighthouse;
    return _SeoFrame(
      tool: widget.tool,
      status: status,
      tone: tone,
      children: [
        if (_id == SeoToolId.unlighthouse) ...[
          const SizedBox(height: 6),
          Text(
            ready ? t.seoUnlighthouseNote : t.seoNeedsNode,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 11.5,
            ),
          ),
        ],
        if (!ready && installs) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            key: ValueKey('seo.install.${_id.name}'),
            onPressed: _busy ? null : _install,
            icon: _busy ? _spinner() : const Icon(AppIcons.download, size: 15),
            label: Text(_busy ? (_step ?? t.seoInstalling) : t.seoInstall),
          ),
        ],
        if (ready) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey('seo.target.${_id.name}'),
                  controller: _target,
                  enabled: !_busy,
                  onSubmitted: (_) => _busy ? null : _run(),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: _id == SeoToolId.lychee
                        ? t.seoTargetHintFolder
                        : t.seoTargetHint,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: ValueKey('seo.run.${_id.name}'),
                onPressed: _busy ? null : _run,
                icon: _busy ? _spinner() : const Icon(AppIcons.play, size: 15),
                label: Text(t.seoRun),
              ),
            ],
          ),
        ],
        if (_failure case final f?) ...[
          const SizedBox(height: 8),
          SelectableText(
            f,
            key: ValueKey('seo.failure.${_id.name}'),
            style: const TextStyle(color: HudTheme.danger, fontSize: 12),
          ),
        ],
        if (_output case final o?)
          _OutputBox(text: o, keyName: 'seo.output.${_id.name}'),
      ],
    );
  }
}

// ── The Docker services ──────────────────────────────────────────────────

/// SerpBear, SEOnaut, Umami or Plausible: «Installa» writes its compose
/// folder, «Avvia» / «Ferma» drive it, «Apri» shows it inside the app.
class SeoServiceCard extends ConsumerStatefulWidget {
  const SeoServiceCard({super.key, required this.tool});
  final SeoTool tool;

  @override
  ConsumerState<SeoServiceCard> createState() => _SeoServiceCardState();
}

class _SeoServiceCardState extends ConsumerState<SeoServiceCard> {
  SeoServiceState? _state;
  bool _busy = false;
  String? _failure;
  String? _logs;
  Timer? _poll;

  SeoToolId get _id => widget.tool.id;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    _poll?.cancel();
    final s = await ref.read(seoMachineProvider).serviceState(_id);
    if (!mounted) return;
    setState(() => _state = s);
    if (s == SeoServiceState.partial) {
      _poll = Timer(const Duration(seconds: 4), _read);
    }
  }

  Future<void> _act(
    Future<({bool ok, String message})> Function() action,
  ) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    ({bool ok, String message}) r;
    try {
      r = await action();
    } catch (e) {
      r = (ok: false, message: '$e');
    }
    if (!mounted) return;
    ref.read(seoVersionProvider.notifier).state++;
    setState(() {
      _busy = false;
      _failure = r.ok ? null : context.l10n.seoActionFailed(r.message);
    });
    await _read();
  }

  Future<void> _loadLogs() async {
    final r = await ref.read(seoMachineProvider).serviceLogs(_id);
    if (mounted) {
      setState(() => _logs = r.message.trim().isEmpty ? '—' : r.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    ref.watch(seoVersionProvider);
    final m = ref.watch(seoMachineProvider);
    final installed = m.serviceInstalled(_id);
    final hasDocker = m.dockerPath != null;
    final s = _state;
    final (status, tone) = switch (s) {
      _ when !hasDocker => (t.seoNoDocker, HudTheme.danger),
      _ when !installed => (t.seoNotInstalled, HudTheme.amber),
      null => (t.cnChecking, Colors.white.withValues(alpha: 0.4)),
      SeoServiceState.running => (t.seoRunning, HudTheme.ok),
      SeoServiceState.partial => (t.seoPartial, HudTheme.amber),
      SeoServiceState.stopped || SeoServiceState.absent => (
        t.seoStopped,
        Colors.white.withValues(alpha: 0.5),
      ),
    };
    final running = s == SeoServiceState.running;
    final login = installed ? seoLoginHint(_id, m.serviceEnv(_id)) : null;
    final note = switch (_id) {
      SeoToolId.serpbear => t.seoSerpbearNote,
      SeoToolId.umami || SeoToolId.plausible => t.seoAnalyticsNote,
      _ => null,
    };
    final muted = TextStyle(
      color: Colors.white.withValues(alpha: 0.6),
      fontSize: 11.5,
      height: 1.4,
    );
    return _SeoFrame(
      tool: widget.tool,
      status: status,
      tone: tone,
      children: [
        const SizedBox(height: 6),
        Text('${widget.tool.localUrl} · ${t.seoLoopbackOnly}', style: muted),
        if (note != null) ...[
          const SizedBox(height: 4),
          Text(note, key: ValueKey('seo.note.${_id.name}'), style: muted),
        ],
        if (login != null) ...[
          const SizedBox(height: 4),
          SelectableText(
            t.seoLogin(login),
            key: ValueKey('seo.login.${_id.name}'),
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ],
        if (hasDocker) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!installed)
                FilledButton.icon(
                  key: ValueKey('seo.install.${_id.name}'),
                  onPressed: _busy
                      ? null
                      : () => _act(() => m.installService(_id)),
                  icon: const Icon(AppIcons.download, size: 15),
                  label: Text(t.seoInstall),
                ),
              if (installed && !running)
                FilledButton.icon(
                  key: ValueKey('seo.start.${_id.name}'),
                  onPressed: _busy
                      ? null
                      : () => _act(() => m.startService(_id)),
                  icon: _busy
                      ? _spinner()
                      : const Icon(AppIcons.play, size: 15),
                  label: Text(t.seoStart),
                ),
              if (running)
                FilledButton.icon(
                  key: ValueKey('seo.open.${_id.name}'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SeoWebScreen(tool: widget.tool),
                    ),
                  ),
                  icon: const Icon(AppIcons.globe, size: 15),
                  label: Text(t.seoOpen),
                ),
              if (installed &&
                  s != null &&
                  s != SeoServiceState.absent &&
                  s != SeoServiceState.stopped)
                OutlinedButton.icon(
                  key: ValueKey('seo.stop.${_id.name}'),
                  onPressed: _busy
                      ? null
                      : () => _act(() => m.stopService(_id)),
                  icon: const Icon(AppIcons.stop, size: 15),
                  label: Text(t.seoStop),
                ),
              if (installed)
                TextButton(
                  key: ValueKey('seo.logs.${_id.name}'),
                  onPressed: _loadLogs,
                  child: Text(t.seoLogs),
                ),
              IconButton(
                tooltip: t.cnRecheck,
                onPressed: _busy ? null : _read,
                icon: const Icon(AppIcons.refresh, size: 15),
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ],
          ),
          if (installed && !running && s != SeoServiceState.partial) ...[
            const SizedBox(height: 6),
            Text(t.seoFirstStart, style: muted),
          ],
        ],
        if (_failure case final f?) ...[
          const SizedBox(height: 8),
          SelectableText(
            f,
            key: ValueKey('seo.failure.${_id.name}'),
            style: const TextStyle(color: HudTheme.danger, fontSize: 12),
          ),
        ],
        if (_logs case final l?)
          _OutputBox(text: l, keyName: 'seo.logs.text.${_id.name}'),
      ],
    );
  }
}
