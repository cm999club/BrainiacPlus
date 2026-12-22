import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/local_services/io/service_kit_machine.dart';
import '../../../core/local_services/local_services.dart';
import '../../../core/local_services/service_kit.dart';
import '../../../core/platform/host_os.dart';
import '../../../core/platform/system_install.dart';
import '../../../core/platform/user_home.dart';
import '../../../core/services/process_runner.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/install/system_install_banner.dart';
import '../../../core/widgets/install/system_install_flow.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/screens/pages/comfy_log_page.dart';
import '../../settings/screens/pages/engine_log_page.dart';
import 'local_web_screen.dart';

/// Whether something accepts a connection on `127.0.0.1:<port>`. Only a
/// TCP handshake: nothing is sent, so a service is never woken or charged
/// by the check. Tests hand in a fake.
final localPortProbeProvider = Provider<Future<bool> Function(int port)>(
  (ref) => (port) async {
    try {
      final s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 700),
      );
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  },
);

/// The kit that writes and starts SearXNG and n8n on a machine that has
/// never had them (service_kit.dart). Tests override it.
final serviceKitMachineProvider = Provider<ServiceKitMachine>(
  (ref) => ServiceKitMachine(
    home: userHomeDir() ?? '',
    os: ref.watch(hostOsProvider),
    runner: const KillOnTimeoutProcessRunner(),
  ),
);

/// Which services answer now, by id: all at once, one handshake each.
/// «Ricontrolla» invalidates it.
final localServicesUpProvider = FutureProvider.autoDispose<Map<String, bool>>((
  ref,
) async {
  final probe = ref.watch(localPortProbeProvider);
  final os = ref.watch(hostOsProvider);
  // Only what this system lists: a Mac never asks for the workstation's
  // container, Linux never for MLX (and two entries can share a port
  // across systems, never on one).
  final listed = [
    for (final s in kLocalServices)
      if (s.shownOn(os)) s,
  ];
  final answers = await Future.wait([for (final s in listed) probe(s.port)]);
  return {for (var i = 0; i < listed.length; i++) listed[i].id: answers[i]};
});

/// How many services answer, for the line of the hub; null while checking.
final localServicesUpCountProvider = Provider.autoDispose<int?>((ref) {
  final up = ref.watch(localServicesUpProvider).valueOrNull;
  return up?.values.where((v) => v).length;
});

/// The log page the app already has for a service, by id: the engines'
/// own register and ComfyUI's. A service with none has no «Log» yet (the
/// plan's next step: one log page for all).
final Map<String, Widget Function()> kLocalServiceLogPages = {
  'ollama': () => const EngineLogPage(engine: LocalAiBackend.ollama),
  'ds4': () => const EngineLogPage(engine: LocalAiBackend.ds4),
  'qwen': () => const EngineLogPage(engine: LocalAiBackend.llamacpp),
  'comfyui': () => const ComfyLogPage(),
};

/// «Servizi locali» in Connessioni (spec
/// 2026-12-15-local-services-hub-design): every service the app uses on
/// the loopback, in one list. Each row says whether it answers, who runs
/// it, and opens its page inside the app («Apri qui») and its log where
/// the app has one.
class LocalServicesSection extends ConsumerWidget {
  const LocalServicesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final up = ref.watch(localServicesUpProvider);
    final answers = up.valueOrNull;
    final os = ref.watch(hostOsProvider);
    final docker = ref.watch(dockerPresentProvider);
    return Column(
      key: const ValueKey('local.section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                t.lsIntro,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              key: const ValueKey('local.recheck'),
              onPressed: up.isLoading
                  ? null
                  : () => ref.invalidate(localServicesUpProvider),
              icon: const Icon(AppIcons.refresh, size: 14),
              label: Text(t.cnRecheck),
            ),
          ],
        ),
        if (!docker) ...[
          const SizedBox(height: 14),
          SystemInstallBanner(
            key: const ValueKey('local.docker-missing'),
            id: 'docker',
            name: 'Docker',
            message: t.sysDockerMissing,
            onInstalled: () {
              ref.invalidate(dockerPresentProvider);
              ref.invalidate(localServicesUpProvider);
            },
          ),
        ],
        for (final group in LocalServiceGroup.values) ...[
          const SizedBox(height: 18),
          _GroupTitle(_groupName(t, group)),
          for (final s in kLocalServices.where(
            (s) => s.group == group && s.shownOn(os),
          )) ...[
            _ServiceRow(
              service: s,
              up: answers?[s.id],
              here: s.runsOn(os),
              os: os,
              docker: docker,
            ),
            const SizedBox(height: 8),
          ],
        ],
      ],
    );
  }

  static String _groupName(AppLocalizations t, LocalServiceGroup g) =>
      switch (g) {
        LocalServiceGroup.models => t.lsGroupModels,
        LocalServiceGroup.images => t.lsGroupImages,
        LocalServiceGroup.connections => t.lsGroupConnections,
        LocalServiceGroup.seo => t.lsGroupSeo,
        LocalServiceGroup.observability => t.lsGroupObservability,
        LocalServiceGroup.app => t.lsGroupApp,
      };
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.6),
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.2,
      ),
    ),
  );
}

class _ServiceRow extends ConsumerStatefulWidget {
  const _ServiceRow({
    required this.service,
    required this.up,
    required this.os,
    this.here = true,
    this.docker = true,
  });

  /// False when this service can't exist on this system (a systemd unit
  /// or a `~/ai/scripts` script off Linux): the row says so instead of
  /// «non risponde», which would read as something to fix.
  final bool here;

  final LocalService service;

  /// Whether it answers; null while checking.
  final bool? up;

  final HostOs os;

  /// Whether Docker is installed: the kit needs it.
  final bool docker;

  @override
  ConsumerState<_ServiceRow> createState() => _ServiceRowState();
}

class _ServiceRowState extends ConsumerState<_ServiceRow> {
  bool _busy = false;
  String? _note;

  Future<void> _startKit(KitService kit) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    final r = await ref.read(serviceKitMachineProvider).prepareAndStart(kit);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = r.ok ? null : r.message;
    });
    if (r.ok) ref.invalidate(localServicesUpProvider);
  }

  Future<void> _install(String id) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    final r = await runSystemInstall(
      context,
      ref,
      ids: [id],
      name: widget.service.name,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = r?.message;
    });
    if (r?.ok == true) ref.invalidate(localServicesUpProvider);
  }

  /// What the row offers while the service is silent: the kit for a
  /// container the app knows how to write, else the install recipe of
  /// this system (a click with the command on screen, or its page).
  Widget? _action(BuildContext context) {
    final t = context.l10n;
    final s = widget.service;
    if (widget.up != false || !widget.here || !s.ours) return null;
    final kit = kitServiceFor(s.id);
    if (kit != null) {
      if (!widget.docker) return null; // the Docker banner covers it
      final state = ref.watch(serviceKitMachineProvider).state(kit);
      if (state == KitState.theirs) {
        return Text(
          t.lsKitTheirs,
          key: ValueKey('local.kit.theirs.${s.id}'),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.55),
            fontSize: 11,
          ),
        );
      }
      return Tooltip(
        message: t.lsKitPrepareHint('~/ai/compose/${kitComposeName(kit)}'),
        child: TextButton.icon(
          key: ValueKey('local.kit.${s.id}'),
          onPressed: _busy ? null : () => unawaited(_startKit(kit)),
          icon: const Icon(AppIcons.play, size: 14),
          label: Text(
            state == KitState.ours ? t.lsKitStart : t.lsKitPrepareStart,
          ),
        ),
      );
    }
    final id = s.installId;
    if (id == null) return null;
    final recipe = installRecipeFor(id, widget.os);
    if (recipe == null) return null;
    return TextButton.icon(
      key: ValueKey('local.install.${s.id}'),
      onPressed: _busy || ref.watch(systemInstallRunningProvider)
          ? null
          : () => unawaited(_install(id)),
      icon: Icon(
        recipe.runnable ? AppIcons.download : AppIcons.externalLink,
        size: 14,
      ),
      label: Text(recipe.runnable ? t.commonInstall : t.lsGetIt),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final s = widget.service;
    final up = widget.up;
    final here = widget.here;
    final os = widget.os;
    final (Color tone, String state) = switch (up) {
      _ when !here && up != true => (
        Colors.white.withValues(alpha: 0.25),
        t.lsLinuxOnly,
      ),
      null => (Colors.white.withValues(alpha: 0.4), t.cnChecking),
      true => (HudTheme.ok, t.lsUp),
      false => (Colors.white.withValues(alpha: 0.45), t.lsDown),
    };
    final name = s.runnerNameOn(os);
    final runner = switch (s.runnerOn(os)) {
      LocalServiceRunner.docker => t.lsRunDocker(name),
      LocalServiceRunner.systemd => t.lsRunSystemd(name),
      LocalServiceRunner.script => t.lsRunScript(name),
      LocalServiceRunner.app => t.lsRunApp,
      LocalServiceRunner.other => t.lsRunOther(name),
    };
    final action = _action(context);
    final log = kLocalServiceLogPages[s.id];
    return Container(
      key: ValueKey('local.row.${s.id}'),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        s.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!s.ours) ...[
                      const SizedBox(width: 8),
                      Text(
                        t.lsNotOurs,
                        key: ValueKey('local.notOurs.${s.id}'),
                        style: const TextStyle(
                          color: HudTheme.amber,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  _busy && kitServiceFor(s.id) != null
                      ? t.lsKitBusy
                      : '${s.hosts.first}:${s.port} · $runner · $state',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 11.5,
                  ),
                ),
                if (_note != null && _note!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  SelectableText(
                    _note!,
                    key: ValueKey('local.note.${s.id}'),
                    maxLines: 4,
                    style: const TextStyle(color: HudTheme.amber, fontSize: 11),
                  ),
                ],
              ],
            ),
          ),
          ?action,
          if (log != null)
            TextButton(
              key: ValueKey('local.log.${s.id}'),
              onPressed: () => unawaited(
                Navigator.of(
                  context,
                ).push(MaterialPageRoute<void>(builder: (_) => log())),
              ),
              child: Text(t.lsLog),
            ),
          if (s.hasPage)
            TextButton.icon(
              key: ValueKey('local.open.${s.id}'),
              onPressed: up == true
                  ? () => unawaited(openLocalPage(context, s))
                  : null,
              icon: const Icon(AppIcons.externalLink, size: 14),
              label: Text(t.lsOpenHere),
            ),
        ],
      ),
    );
  }
}
