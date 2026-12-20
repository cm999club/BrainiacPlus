import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../../core/platform/panel_windows.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/services/engine_live.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/qwen_model.dart';
import '../../../settings/providers/engine_controller.dart';
import '../../../settings/settings_paths.dart';
import '../../controllers/machine_expert_provider.dart';
import '../../machine/machine_format.dart';
import '../../machine/machine_part.dart';
import '../hud/hud_theme.dart';
import 'machine_page.dart';

/// The question an action asks before it stops something.
class MachineConfirm {
  final String title;
  final String body;

  /// The verb on the red button: «Ferma», «Scarica».
  final String action;

  const MachineConfirm({
    required this.title,
    required this.body,
    required this.action,
  });
}

/// One quick action of a machine page.
class MachineAction {
  final String label;
  final IconData icon;
  final String? tooltip;

  /// Asked by the chip before [run]; null runs at once.
  final MachineConfirm? confirm;
  final Future<void> Function(BuildContext context, WidgetRef ref) run;

  const MachineAction({
    required this.label,
    required this.icon,
    required this.run,
    this.tooltip,
    this.confirm,
  });
}

/// The quick actions under a page's head: the ones every part has, then
/// the part's own [extra]. Nothing here deletes data; what stops something
/// asks first.
class MachineActionsBar extends ConsumerWidget {
  final MachinePart part;

  /// The expert panel, scrolled into view by «Analizza».
  final GlobalKey? expertKey;
  final List<MachineAction> extra;

  const MachineActionsBar({
    super.key,
    required this.part,
    this.expertKey,
    this.extra = const [],
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expert = ref.watch(machineExpertProvider(part));
    final l10n = context.l10n;
    final actions = [
      MachineAction(
        label: expert.busy ? l10n.machineAnalyzing : l10n.machineAnalyze,
        icon: LucideIcons.shieldCheck,
        tooltip: l10n.machineAnalyzeTooltip(
          part.name,
          'Un esperto di sicurezza legge ${part.phrase} adesso',
        ),
        run: (context, ref) async {
          final target = expertKey?.currentContext;
          if (target != null) {
            await Scrollable.ensureVisible(
              target,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
            );
          }
          await ref.read(machineExpertProvider(part).notifier).analyze();
        },
      ),
      MachineAction(
        label: l10n.machineInvestigate,
        icon: LucideIcons.bot,
        tooltip: l10n.machineInvestigateTooltip,
        run: (context, ref) async {
          final messenger = ScaffoldMessenger.of(context);
          await ref.read(machineInvestigationProvider)(part);
          messenger.showSnackBar(
            SnackBar(content: Text(l10n.machineAgentInvestigating)),
          );
        },
      ),
      MachineAction(
        label: l10n.machineCopySnapshot,
        icon: LucideIcons.clipboardCopy,
        tooltip: l10n.machineCopySnapshotTooltip,
        run: (context, ref) async {
          final messenger = ScaffoldMessenger.of(context);
          final snapshot = await ref
              .read(machineSnapshotCollectorProvider)
              .collect(part);
          await Clipboard.setData(ClipboardData(text: snapshot.toText()));
          messenger.showSnackBar(
            SnackBar(content: Text(l10n.machineSnapshotCopied)),
          );
        },
      ),
      if (supportsPanelWindows)
        MachineAction(
          label: l10n.machineDetach,
          icon: LucideIcons.appWindow,
          tooltip: l10n.machineDetachTooltip,
          run: (context, ref) async {
            final messenger = ScaffoldMessenger.of(context);
            try {
              await openPanelWindow(PanelWindowArgs(DetachablePanel.monitor));
            } catch (e) {
              messenger.showSnackBar(
                SnackBar(content: Text(l10n.machineDetachFailed('$e'))),
              );
            }
          },
        ),
      ...extra,
    ];

    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final a in actions) _ActionChip(action: a)],
      ),
    );
  }
}

class _ActionChip extends ConsumerStatefulWidget {
  final MachineAction action;

  const _ActionChip({required this.action});

  @override
  ConsumerState<_ActionChip> createState() => _ActionChipState();
}

class _ActionChipState extends ConsumerState<_ActionChip> {
  bool _running = false;

  Future<void> _run() async {
    // The question first, the spinner after: a spinner behind a dialog
    // reads as «already doing it».
    final question = widget.action.confirm;
    if (question != null && !await _confirm(context, question)) return;
    if (!mounted) return;
    setState(() => _running = true);
    try {
      await widget.action.run(context, ref);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.machineActionFailed(widget.action.label, '$e'),
            ),
            backgroundColor: HudTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.action;
    final button = OutlinedButton.icon(
      onPressed: _running ? null : _run,
      icon: _running
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(a.icon, size: 15),
      label: Text(a.label),
      style: OutlinedButton.styleFrom(
        foregroundColor: MachineText.primary,
        side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        textStyle: const TextStyle(fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
    return a.tooltip == null
        ? button
        : Tooltip(message: a.tooltip!, child: button);
  }
}

/// What can be stopped to free the GPU, from what the engines say now: a
/// running Qwen or DS4, a model Ollama holds in VRAM. Each asks first: it
/// stops answers the app may be waiting for. [qwenModel] is the GGUF Qwen
/// holds: «Fermare Qwen?» says how much video memory that frees.
///
/// Every one goes through the app's one engine controller, as the
/// Settings do: a «Ferma DS4» pressed here while the engine card restarts
/// DS4 is refused and says so, instead of sending a second `ds4ctl stop`
/// that would close DS4 without saving its cache. The controller reads the
/// engines again by itself once it is done.
///
/// [l10n] is the language of the labels; without it, Italian.
List<MachineAction> freeGpuActions(
  EngineLive? live, {
  required QwenModel qwenModel,
  AppLocalizations? l10n,
}) {
  if (live == null) return const [];
  final t = l10n ?? italianL10n;
  MachineAction stop(LocalAiBackend engine, String name, String what) =>
      MachineAction(
        label: t.machineStopEngine(name),
        icon: LucideIcons.power,
        tooltip: t.machineStopEngineTooltip(name),
        confirm: MachineConfirm(
          title: t.machineStopEngineTitle(name),
          body: t.machineStopEngineBody(what, kSettingsEngine),
          action: t.machineStop,
        ),
        run: (context, ref) async {
          final messenger = ScaffoldMessenger.of(context);
          final outcome = await ref
              .read(engineControllerProvider.notifier)
              .stop(engine);
          messenger.showSnackBar(SnackBar(content: Text(outcome.message)));
        },
      );

  return [
    if (live.isUp(LocalAiBackend.llamacpp))
      stop(
        LocalAiBackend.llamacpp,
        'Qwen',
        // GiB written «GB», like this page's video memory meter, Ollama's
        // «Scarica» below and the GGUF menu (`QwenModel.vram`).
        t.machineQwenHolds(itBytesFromKB(qwenModel.vramBytes / 1024)),
      ),
    if (live.isUp(LocalAiBackend.ds4))
      stop(LocalAiBackend.ds4, 'DS4', t.machineDs4Holds),
    for (final m in live.ollamaLoaded)
      MachineAction(
        label: t.machineUnloadModel(m.name),
        icon: LucideIcons.power,
        tooltip: t.machineUnloadTooltip,
        confirm: MachineConfirm(
          title: t.machineUnloadTitle(m.name),
          body: t.machineUnloadBody(itBytesFromKB(m.vramBytes / 1024)),
          action: t.machineUnload,
        ),
        run: (context, ref) async {
          final messenger = ScaffoldMessenger.of(context);
          final outcome = await ref
              .read(engineControllerProvider.notifier)
              .free(
                GpuBlock(
                  message: '',
                  action: GpuFreeAction.unloadOllama,
                  actionLabel: t.machineUnloadModel(m.name),
                  ollamaModel: m.name,
                ),
              );
          messenger.showSnackBar(SnackBar(content: Text(outcome.message)));
        },
      ),
  ];
}

Future<bool> _confirm(BuildContext context, MachineConfirm q) async {
  final ok = await roomConfirm(
    context,
    title: q.title,
    body: q.body,
    go: RoomAction(
      key: const ValueKey('machine.confirm'),
      label: q.action,
      tone: RoomActionTone.danger,
      onPressed: () {},
    ),
  );
  return ok;
}
