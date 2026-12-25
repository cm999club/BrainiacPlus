import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/project_recipes/project_outcome.dart';
import '../../../../core/widgets/outcomes/outcome_card.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/project_creation_controller.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../hud/hud_theme.dart';
import 'step_idea.dart' show tildePath;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «3 · Creazione»: every stage with its time, the tools' last lines, and
/// an honest end — ready, created with a warning, stopped (and where), or
/// interrupted with the partial folder left for the user to decide.
class StepCreation extends ConsumerStatefulWidget {
  /// «Cambia nome e riprova» and «…e riprova»: back to Piano.
  final VoidCallback onRetry;

  /// Closes the wizard; the creation goes on without it.
  final VoidCallback onClose;

  /// Closes the wizard and opens the project.
  final ValueChanged<String> onOpen;

  /// How long «Pronto» stays before the project opens by itself.
  final Duration openDelay;

  /// The clock the elapsed time reads. Real time unless a test sets it.
  final DateTime Function()? now;

  const StepCreation({
    super.key,
    required this.onRetry,
    required this.onClose,
    required this.onOpen,
    this.openDelay = const Duration(milliseconds: 800),
    this.now,
  });

  @override
  ConsumerState<StepCreation> createState() => _StepCreationState();
}

class _StepCreationState extends ConsumerState<StepCreation> {
  Timer? _ticker;
  Timer? _autoOpen;
  DateTime _now() => (widget.now ?? DateTime.now)();

  /// When this step opened: the clock's start only for a creation that
  /// doesn't say when it began ([CreationState.startedAt] is null).
  late final DateTime _opened;
  bool _fullLog = false;
  bool _partialHandled = false;

  @override
  void initState() {
    super.initState();
    _opened = _now();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && ref.read(projectCreationProvider).isRunning) {
        setState(() {});
      }
    });
    // Opened on a creation already finished: the delay reads MediaQuery,
    // which initState can't.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = ref.read(projectCreationProvider);
      if (mounted && now.phase == CreationPhase.done) _scheduleOpen(now);
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _autoOpen?.cancel();
    super.dispose();
  }

  void _scheduleOpen(CreationState s) {
    final path = s.projectPath;
    // A red check stays on screen: the user should read it before leaving.
    // So does a file that could not be copied.
    if (path == null || s.verifyOk == false || s.materialsMissed.isNotEmpty) {
      return;
    }
    final delay = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : widget.openDelay;
    _autoOpen = Timer(delay, () {
      if (mounted) widget.onOpen(path);
    });
  }

  Future<void> _trash(String path, {bool thenRetry = false}) async {
    final ok = await ref.read(moveToTrashProvider)(path);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(context.l10n.npcTrashFailed(path))),
      );
      return;
    }
    setState(() => _partialHandled = true);
    if (thenRetry) widget.onRetry();
  }

  String _secs(Duration d) {
    // The wall clock can step back (NTP, suspend): never show «-2 s».
    final t = d.isNegative ? Duration.zero : d;
    return t.inSeconds < 60
        ? '${t.inSeconds} s'
        : '${t.inMinutes} min ${t.inSeconds % 60} s';
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(projectCreationProvider, (prev, next) {
      if (prev?.phase != CreationPhase.done &&
          next.phase == CreationPhase.done) {
        _scheduleOpen(next);
      }
    });
    final s = ref.watch(projectCreationProvider);
    final name = s.projectName ?? context.l10n.npcProject;
    final failedAt = s.stages.where((x) => x.state == StageState.failed);
    final title = switch (s.phase) {
      CreationPhase.running => context.l10n.npcCreating(name),
      CreationPhase.done =>
        s.verifyOk == false ? context.l10n.npcWarn : context.l10n.npcReady,
      CreationPhase.failed => context.l10n.npcStopped,
      CreationPhase.cancelled => context.l10n.npcCancelled,
      CreationPhase.idle => context.l10n.npcCreation,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            key: const ValueKey('np.creation'),
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            children: [
              Row(
                children: [
                  if (outcomeById(s.request?.outcome ?? '') case final o?) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: 104,
                        child: OutcomeStage(
                          outcome: o,
                          height: 72,
                          padding: const EdgeInsets.all(6),
                          aspect: o.aspectOf(s.request!.choices),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (s.isRunning)
                    Text(
                      _secs(_now().difference(s.startedAt ?? _opened)),
                      key: const ValueKey('np.elapsed'),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontFamily: 'monospace',
                      ),
                    ),
                ],
              ),
              if (s.isRunning && s.stages.isNotEmpty) ...[
                const SizedBox(height: 10),
                _progress(s.stages),
              ],
              const SizedBox(height: 14),
              if (s.phase == CreationPhase.failed)
                _failureCard(s, failedAt.isEmpty ? null : failedAt.first),
              if (s.phase == CreationPhase.cancelled &&
                  s.projectPath != null &&
                  !_partialHandled &&
                  Directory(s.projectPath!).existsSync())
                _partialCard(s.projectPath!),
              if (s.phase == CreationPhase.done) _doneCard(s),
              for (final stage in s.stages) _stageRow(stage),
              if (s.log.isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.l10n.npcOutput,
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('np.fullLog'),
                      onPressed: () => setState(() => _fullLog = !_fullLog),
                      child: Text(
                        _fullLog
                            ? context.l10n.npcFewer
                            : context.l10n.npcFullLog,
                      ),
                    ),
                  ],
                ),
                _logBox(
                  _fullLog
                      ? s.log
                      : s.log.sublist(s.log.length > 6 ? s.log.length - 6 : 0),
                ),
              ],
            ],
          ),
        ),
        _footer(s),
      ],
    );
  }

  /// How far the creation is, at a glance: the stages behind it, and half
  /// of the one running. Only drawn: the rows below say the same in words.
  Widget _progress(List<CreationStage> stages) {
    final done = stages.where((x) => x.state == StageState.done).length;
    final running = stages.any((x) => x.state == StageState.running);
    final value = (done + (running ? 0.5 : 0)) / stages.length;
    return ExcludeSemantics(
      child: ClipRRect(
        key: const ValueKey('np.progress'),
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(
          height: 5,
          child: Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(color: Colors.white.withValues(alpha: 0.08)),
              ),
              FractionallySizedBox(
                widthFactor: value.clamp(0.0, 1.0),
                heightFactor: 1,
                alignment: Alignment.centerLeft,
                child: const DecoratedBox(
                  decoration: BoxDecoration(gradient: Neon.warmGradient),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stageRow(CreationStage stage) {
    final icon = switch (stage.state) {
      StageState.pending => const Icon(
        Icons.circle_outlined,
        size: 14,
        color: Colors.white60,
      ),
      StageState.running => const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: HudTheme.accent,
        ),
      ),
      StageState.done => const Icon(
        AppIcons.check,
        size: 14,
        color: HudTheme.ok,
      ),
      StageState.failed => const Icon(
        AppIcons.close,
        size: 14,
        color: HudTheme.danger,
      ),
      StageState.skipped => const Icon(
        Icons.remove,
        size: 14,
        color: Colors.white60,
      ),
    };
    final took = stage.took;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(width: 22, child: Center(child: icon)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              stage.label,
              style: TextStyle(
                color: stage.state == StageState.pending
                    ? Colors.white60
                    : Colors.white,
              ),
            ),
          ),
          if (took != null && stage.state != StageState.running)
            Text(
              _secs(took),
              style: const TextStyle(
                color: Colors.white60,
                fontFamily: 'monospace',
                fontSize: 12,
              ),
            ),
        ],
      ),
    );
  }

  Widget _logBox(List<String> lines) => Container(
    key: const ValueKey('np.log'),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(8),
    ),
    child: SelectableText(
      lines.join('\n'),
      style: const TextStyle(
        color: Colors.white70,
        fontFamily: 'monospace',
        fontSize: 11,
      ),
    ),
  );

  Widget _card(Color tone, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: tone.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: tone.withValues(alpha: 0.5)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );

  Widget _failureCard(CreationState s, CreationStage? at) {
    final path = s.projectPath;
    final folder = path != null && Directory(path).existsSync();
    final tail = s.log.sublist(s.log.length > 20 ? s.log.length - 20 : 0);
    return _card(HudTheme.danger, [
      Text(
        at == null
            ? context.l10n.npcStoppedDot
            : context.l10n.npcStoppedAt(at.label),
        key: const ValueKey('np.failedAt'),
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
      ),
      if (s.message != null) ...[
        const SizedBox(height: 4),
        Text(s.message!, style: const TextStyle(color: Colors.white70)),
      ],
      if (tail.isNotEmpty) ...[const SizedBox(height: 8), _logBox(tail)],
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          if (folder)
            TextButton(
              key: const ValueKey('np.trashRetry'),
              onPressed: () => _trash(path, thenRetry: true),
              child: Text(context.l10n.npcTrashRetry),
            ),
          TextButton(
            key: const ValueKey('np.retry'),
            onPressed: widget.onRetry,
            child: Text(context.l10n.npcRename),
          ),
          if (folder)
            TextButton(
              key: const ValueKey('np.openAnyway'),
              onPressed: () => widget.onOpen(path),
              child: Text(context.l10n.npcOpenAnyway),
            ),
          TextButton(
            key: const ValueKey('np.copyLog'),
            onPressed: () => Clipboard.setData(
              ClipboardData(text: [s.message ?? '', ...s.log].join('\n')),
            ),
            child: Text(context.l10n.npcCopyLog),
          ),
        ],
      ),
    ]);
  }

  Widget _partialCard(String path) => _card(HudTheme.amber, [
    Text(
      context.l10n.npcPartial(tildePath(path)),
      key: const ValueKey('np.partial'),
      style: const TextStyle(color: Colors.white),
    ),
    const SizedBox(height: 8),
    Wrap(
      spacing: 6,
      children: [
        TextButton(
          key: const ValueKey('np.trashPartial'),
          onPressed: () => _trash(path),
          child: Text(context.l10n.npcTrash),
        ),
        TextButton(
          key: const ValueKey('np.keepPartial'),
          onPressed: () => setState(() => _partialHandled = true),
          child: Text(context.l10n.npcKeep),
        ),
      ],
    ),
  ]);

  Widget _doneCard(CreationState s) =>
      _card(s.verifyOk == false ? HudTheme.amber : HudTheme.ok, [
        Text(
          s.message ?? context.l10n.npcCreated,
          key: const ValueKey('np.doneMessage'),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (s.projectPath != null)
          Text(
            tildePath(s.projectPath!),
            style: const TextStyle(
              color: Colors.white70,
              fontFamily: 'monospace',
              fontSize: 12,
            ),
          ),
        if (s.materialsMissed.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            context.l10n.npoMaterialsMissed(s.materialsMissed.join(', ')),
            key: const ValueKey('np.materialsMissed'),
            style: const TextStyle(color: HudTheme.amber),
          ),
        ],
        if (s.agentNote != null) ...[
          const SizedBox(height: 4),
          Text(
            context.l10n.npcAgentNote(s.agentNote!),
            key: const ValueKey('np.agentNote'),
            style: const TextStyle(color: Colors.white70),
          ),
        ],
      ]);

  Widget _footer(CreationState s) => Container(
    padding: const EdgeInsets.fromLTRB(16, 10, 24, 14),
    decoration: BoxDecoration(
      border: Border(
        top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (s.isRunning) ...[
          Flexible(
            child: TextButton(
              key: const ValueKey('np.stop'),
              onPressed: () =>
                  ref.read(projectCreationProvider.notifier).cancel(),
              child: Text(
                context.l10n.npcStop,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: OutlinedButton(
              key: const ValueKey('np.background'),
              onPressed: widget.onClose,
              child: Text(
                context.l10n.npcBackground,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ] else ...[
          Flexible(
            child: TextButton(
              key: const ValueKey('np.done.close'),
              onPressed: widget.onClose,
              child: Text(
                context.l10n.commonClose,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (s.phase == CreationPhase.done && s.projectPath != null)
            Flexible(
              child: FilledButton.icon(
                key: const ValueKey('np.open'),
                onPressed: () => widget.onOpen(s.projectPath!),
                icon: const Icon(AppIcons.folder, size: 16),
                label: Text(
                  context.l10n.npcOpen,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
      ],
    ),
  );
}
