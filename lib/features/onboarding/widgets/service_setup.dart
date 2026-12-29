import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/setup/io/setup_machine.dart';
import '../../../core/setup/setup_plan.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/platform/host_os.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../../core/widgets/service_mark.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../providers/setup_installs_provider.dart';

/// [bytes] in GB as the person's language writes it: one decimal under 10.
String setupGb(AppLocalizations t, int bytes) {
  final gb = bytes / 1e9;
  final text = gb < 10 ? gb.toStringAsFixed(1) : gb.toStringAsFixed(0);
  final comma = const {
    'it',
    'es',
    'pt',
  }.contains(t.localeName.split('_').first);
  return comma ? text.replaceAll('.', ',') : text;
}

/// What a service does, in one line for who never heard of it.
String setupServiceWhat(AppLocalizations t, SetupService s) => switch (s) {
  SetupService.ollama => t.suOllamaWhat,
  SetupService.voice => t.suVoiceWhat,
  SetupService.comfyui => t.suComfyWhat,
  SetupService.ds4 => t.suDs4What,
  SetupService.searxng => t.suSearxngWhat,
  SetupService.n8n => t.suN8nWhat,
};

String _stepText(AppLocalizations t, SetupJob job) {
  if (job.stopping) return t.suStopping;
  if (job.state == SetupJobState.queued) return t.suQueued;
  return switch (job.step) {
    null => t.suPreparing,
    SetupStep.tools => t.suStepTools,
    SetupStep.docker => t.suStepDocker,
    SetupStep.download => t.suStepDownload,
    SetupStep.install => t.suStepInstall,
    SetupStep.build => t.suStepBuild,
    SetupStep.start => t.suStepStart,
    SetupStep.model => t.suStepModel,
  };
}

/// Asks once for all of [services], saying what is downloaded, which ones
/// want the password and what changes on the machine; then queues them.
/// [finishing]: they are already there and lack something.
Future<bool> confirmAndInstall(
  BuildContext context,
  WidgetRef ref,
  Set<SetupService> services, {
  bool finishing = false,
}) async {
  final facts = ref.read(setupFactsProvider).valueOrNull;
  if (facts == null || services.isEmpty) return false;
  final t = context.l10n;
  final plans = [
    for (final s in SetupService.values)
      if (services.contains(s)) setupPlanFor(s, facts),
  ];
  final size = setupGb(t, setupTotalBytes(plans));
  final admin = [
    for (final plan in plans)
      if (plan.admin) setupServiceName(t, plan.service),
  ];
  final docker = plans.any((plan) => plan.steps.contains(SetupStep.docker));
  final linux = ref.read(hostOsProvider) == HostOs.linux;
  final notes = [
    if (admin.isNotEmpty) t.suConfirmPassword(admin.join(', ')),
    if (docker) linux ? t.suConfirmDocker : t.suConfirmDockerDesktop,
    if (!finishing && plans.any((plan) => plan.nvidiaDriver)) t.suConfirmNvidia,
    if (!finishing && services.contains(SetupService.ds4)) t.suConfirmDs4,
    if (plans.any((plan) => plan.firstRunByHand)) t.suConfirmComfy,
  ];
  final yes = await roomConfirm(
    context,
    title: t.suConfirmTitle,
    body: finishing ? t.suConfirmFinish(size) : t.suConfirmBody(size),
    icon: AppIcons.download,
    detail: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        for (final plan in plans)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Row(
              children: [
                SetupServiceBadge(plan.service, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    setupServiceName(t, plan.service),
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
                if (!finishing)
                  Text(
                    '${setupGb(t, plan.bytes)} GB',
                    style: const TextStyle(color: Neon.lilac, fontSize: 13),
                  ),
              ],
            ),
          ),
        for (final note in notes)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              note,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),
      ],
    ),
    go: RoomAction(
      key: const ValueKey('setup.confirm'),
      label: finishing ? t.suStart : t.commonInstall,
      icon: AppIcons.download,
      tone: RoomActionTone.primary,
      onPressed: () {},
    ),
    keepKey: const ValueKey('setup.keep'),
    keepLabel: t.commonCancel,
  );
  if (!yes || !context.mounted) return false;
  ref.read(setupInstallsProvider.notifier).enqueue(services);
  return true;
}

/// A service's own logo, or a symbol for what has none here.
class SetupServiceBadge extends StatelessWidget {
  const SetupServiceBadge(this.service, {super.key, this.size = 38});

  final SetupService service;
  final double size;

  @override
  Widget build(BuildContext context) => switch (service) {
    SetupService.ollama => _logo(ServiceLogo.ollama),
    SetupService.comfyui => _logo(ServiceLogo.comfyUi),
    SetupService.ds4 => _logo(ServiceLogo.dwarfStar),
    SetupService.voice => _icon(AppIcons.audio, Neon.magenta),
    SetupService.searxng => _icon(AppIcons.search, Neon.blue),
    SetupService.n8n => _icon(AppIcons.automation, Neon.coral),
  };

  Widget _logo(ServiceLogo logo) => ServiceMark(logos: [logo], size: size);
  Widget _icon(IconData icon, Color color) =>
      NeonIconBadge(icon: icon, color: color, size: size);
}

/// One service: what it is, how big, where it stands. With [onSelect] it is
/// a row to tick (the «Servizi» step); without, it carries its own
/// «Installa» (the brain and voice steps, Settings → Voce).
class ServiceSetupTile extends ConsumerWidget {
  const ServiceSetupTile(
    this.service, {
    super.key,
    this.selected = false,
    this.onSelect,
  });

  final SetupService service;
  final bool selected;
  final ValueChanged<bool>? onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final facts = ref.watch(setupFactsProvider).valueOrNull;
    final presence = ref.watch(
      setupPresenceProvider.select((v) => v.valueOrNull?[service]),
    );
    final job = ref.watch(setupInstallsProvider.select((s) => s[service]));
    final plan = facts == null ? null : setupPlanFor(service, facts);
    final active = job?.active ?? false;
    final ready = !active && presence == SetupPresence.ready;
    final blocker = presence == SetupPresence.absent ? plan?.blocker : null;
    final selectable = setupSelectable(plan, presence, job);

    final tile = NeonGlass(
      border: selected && selectable ? Neon.magenta : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Opacity(
                opacity: blocker == null ? 1 : 0.45,
                child: SetupServiceBadge(service),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      setupServiceName(t, service),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(setupServiceWhat(t, service), style: _small),
                    if (selectable && plan != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        _meta(t, plan),
                        style: const TextStyle(color: Neon.lilac, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _trailing(context, ref, presence, job, ready, selectable),
            ],
          ),
          if (blocker != null)
            // Under the words, not under the logo.
            Padding(
              padding: const EdgeInsets.only(left: 52),
              child: _line(setupBlockerText(t, blocker, facts!.os), _small),
            ),
          if (active) _Progress(service: service, job: job!),
          if (!active && !ready) ..._outcome(context, job),
        ],
      ),
    );
    if (onSelect == null || !selectable) return tile;
    return Semantics(
      checked: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('setup.pick.${service.name}'),
          borderRadius: BorderRadius.circular(13),
          onTap: () => onSelect!(!selected),
          child: tile,
        ),
      ),
    );
  }

  static const _small = TextStyle(
    color: Colors.white70,
    fontSize: 12.5,
    height: 1.35,
  );

  static String _meta(AppLocalizations t, SetupPlan plan) => [
    t.suSize(setupGb(t, plan.bytes)),
    if (plan.model != null) t.suWithModel(plan.model!),
    if (plan.admin) t.suPassword,
  ].join(' · ');

  static Widget _line(String text, TextStyle style) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: SelectableText(text, style: style),
  );

  Widget _trailing(
    BuildContext context,
    WidgetRef ref,
    SetupPresence? presence,
    SetupJob? job,
    bool ready,
    bool selectable,
  ) {
    final t = context.l10n;
    if (job?.active ?? false) {
      return IconButton(
        key: ValueKey('setup.cancel.${service.name}'),
        onPressed: job!.stopping
            ? null
            : () => ref.read(setupInstallsProvider.notifier).cancel(service),
        icon: const Icon(AppIcons.close, size: 18, color: Colors.white70),
        tooltip: t.commonCancel,
      );
    }
    if (ready) return _State(t.suReady);
    if (presence == SetupPresence.off) {
      // DS4 starts from its own button: with another engine at work it
      // would take the card from it.
      if (service == SetupService.ds4) return _State(t.suInstalled);
      return OutlinedButton(
        key: ValueKey('setup.start.${service.name}'),
        onPressed: () => _start(context, ref),
        child: Text(t.suStart),
      );
    }
    if (!selectable) {
      return job?.state == SetupJobState.done
          ? _State(t.suInstalled)
          : const SizedBox.shrink();
    }
    if (onSelect != null) {
      return Icon(
        selected ? AppIcons.checkCircle : Icons.radio_button_unchecked,
        color: selected ? Neon.magenta : Colors.white38,
        size: 24,
      );
    }
    return FilledButton(
      key: ValueKey('setup.install.${service.name}'),
      onPressed: () => confirmAndInstall(context, ref, {service}),
      style: FilledButton.styleFrom(
        backgroundColor: Neon.violet,
        foregroundColor: Colors.white,
      ),
      child: Text(
        job?.state == SetupJobState.failed ? t.commonRetry : t.commonInstall,
      ),
    );
  }

  void _start(BuildContext context, WidgetRef ref) {
    // SearXNG and n8n only start; the others may still have gigabytes to
    // fetch, or a password to ask for.
    if (service == SetupService.searxng || service == SetupService.n8n) {
      ref.read(setupInstallsProvider.notifier).enqueue({service});
    } else {
      confirmAndInstall(context, ref, {service}, finishing: true);
    }
  }

  List<Widget> _outcome(BuildContext context, SetupJob? job) {
    final t = context.l10n;
    const amber = TextStyle(color: HudTheme.amber, fontSize: 12.5, height: 1.4);
    return switch (job) {
      SetupJob(state: SetupJobState.cancelled) => [
        _line(t.suCancelled, _small),
      ],
      SetupJob(state: SetupJobState.failed, :final message?) => [
        _line(message, amber),
      ],
      SetupJob(state: SetupJobState.done, note: SetupNote.dockerLogin) => [
        _line(t.suNoteDockerLogin, amber),
      ],
      SetupJob(state: SetupJobState.done, note: SetupNote.dockerDesktop) => [
        _line(t.suNoteDockerDesktop, amber),
      ],
      SetupJob(state: SetupJobState.done, note: SetupNote.comfyDesktop) => [
        _line(t.suNoteComfy, amber),
        const _CopyArgs('--port 8188'),
      ],
      _ => const [],
    };
  }
}

/// Whether [service] can be ticked now: absent, possible here, not under
/// way and not just installed.
bool setupSelectable(SetupPlan? plan, SetupPresence? presence, SetupJob? job) =>
    plan != null &&
    plan.possible &&
    presence == SetupPresence.absent &&
    !(job?.active ?? false) &&
    job?.state != SetupJobState.done;

class _State extends StatelessWidget {
  const _State(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(AppIcons.checkCircle, color: HudTheme.ok, size: 18),
      const SizedBox(width: 6),
      Text(text, style: const TextStyle(color: HudTheme.ok, fontSize: 13)),
    ],
  );
}

class _Progress extends StatelessWidget {
  const _Progress({required this.service, required this.job});

  final SetupService service;
  final SetupJob job;

  @override
  Widget build(BuildContext context) {
    final f = job.fraction?.clamp(0.0, 1.0);
    final queued = job.state == SetupJobState.queued;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              // Nothing to measure: it moves, unless motion is off.
              value: queued || !cosmicMotion(context) ? f ?? 0 : f,
              minHeight: 5,
              backgroundColor: Colors.white12,
              color: Neon.magenta,
              semanticsLabel: setupServiceName(context.l10n, service),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            [
              _stepText(context.l10n, job),
              if (f != null && !job.stopping) '${(f * 100).floor()}%',
            ].join('  '),
            style: const TextStyle(color: Neon.lilac, fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}

/// The words to paste into Comfy Desktop, with their button.
class _CopyArgs extends StatefulWidget {
  const _CopyArgs(this.text);

  final String text;

  @override
  State<_CopyArgs> createState() => _CopyArgsState();
}

class _CopyArgsState extends State<_CopyArgs> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      children: [
        SelectableText(
          widget.text,
          style: const TextStyle(
            color: Colors.white,
            fontFamily: 'monospace',
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 10),
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: widget.text));
            if (mounted) setState(() => _copied = true);
          },
          icon: Icon(_copied ? AppIcons.check : AppIcons.copy, size: 14),
          label: Text(
            _copied ? context.l10n.suCopied : context.l10n.suCopyArgs,
          ),
          style: TextButton.styleFrom(foregroundColor: Neon.lilac),
        ),
      ],
    ),
  );
}

/// The voice's row where something of it is missing; [hint] (what is
/// missing, in words) only where the app can't install it. [offered]: the
/// row is already on the page, only the hint may still be needed.
class VoiceSetup extends ConsumerWidget {
  const VoiceSetup({super.key, required this.hint, this.offered = false});

  final Widget hint;
  final bool offered;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final facts = ref.watch(setupFactsProvider).valueOrNull;
    if (facts == null) return const SizedBox.shrink();
    if (!setupPlanFor(SetupService.voice, facts).possible) return hint;
    return offered
        ? const SizedBox.shrink()
        : const ServiceSetupTile(SetupService.voice);
  }
}
