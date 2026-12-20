import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../controllers/process_controller.dart';
import '../hud/hud_theme.dart';
import '../../machine/machine_format.dart';
import 'machine_page.dart';
import 'machine_readouts.dart';
import '../../../../core/l10n/l10n.dart';
import '../../machine/machine_part.dart';
import 'machine_l10n.dart';

/// «Who is using it»: the top processes by [sort], refreshed every three
/// seconds while the page is on top.
///
/// The list stops while the pointer is over it, and on «Ferma»: rows that
/// reorder under the cursor turn «Termina» into a lottery. It also stops
/// while another page or a dialog covers it — no `ps` for a list nobody
/// sees.
class ProcessTable extends ConsumerStatefulWidget {
  final ProcessSort sort;

  /// Hardware threads, to say what share of the machine a process takes.
  final int cpuThreads;

  final Duration interval;

  const ProcessTable({
    super.key,
    required this.sort,
    required this.cpuThreads,
    this.interval = const Duration(seconds: 3),
  });

  @override
  ConsumerState<ProcessTable> createState() => _ProcessTableState();
}

class _ProcessTableState extends ConsumerState<ProcessTable> {
  Timer? _timer;
  bool _paused = false;
  bool _hovering = false;

  ProcessController get _controller =>
      ref.read(processListProvider(widget.sort).notifier);

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) _controller.load(widget.sort);
    });
    _timer = Timer.periodic(widget.interval, (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _tick() {
    if (!mounted || _paused || _hovering) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    _controller.load(widget.sort);
  }

  String get _status {
    if (_paused) return context.l10n.machineProcPaused;
    if (_hovering) return context.l10n.machineProcHovering;
    return context.l10n.machineProcEvery('${widget.interval.inSeconds}');
  }

  @override
  Widget build(BuildContext context) {
    final processes = ref.watch(processListProvider(widget.sort));
    final byCpu = widget.sort == ProcessSort.cpu;

    return MachineSection(
      title: byCpu
          ? context.l10n.machineProcTitleCpu
          : context.l10n.machineProcTitleMemory,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              _status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: MachineText.faint, fontSize: 12),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            tooltip: _paused
                ? context.l10n.machineProcResume
                : context.l10n.machineProcPause,
            color: MachineText.muted,
            icon: Icon(_paused ? AppIcons.play : AppIcons.pause),
            onPressed: () {
              setState(() => _paused = !_paused);
              if (!_paused) _controller.load(widget.sort);
            },
          ),
        ],
      ),
      child: processes.when(
        skipLoadingOnRefresh: true,
        skipLoadingOnReload: true,
        loading: () => const Padding(
          padding: EdgeInsets.all(28),
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: HudTheme.accent,
              ),
            ),
          ),
        ),
        error: (error, _) => _Problem(
          message: context.l10n.machineProcReadFailed,
          detail: '$error',
          onRetry: () => _controller.load(widget.sort),
        ),
        data: (list) {
          if (list.isEmpty) {
            return _Problem(
              message: context.l10n.machineProcNone,
              onRetry: () => _controller.load(widget.sort),
            );
          }
          return MouseRegion(
            onEnter: (_) => setState(() => _hovering = true),
            onExit: (_) => setState(() => _hovering = false),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Three widths: everything; without PID and user (they
                // move under the name); and on a phone also without the
                // second measure, or the fixed columns alone overflow.
                final wide = constraints.maxWidth >= 720;
                final compact = constraints.maxWidth < 480;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _HeaderRow(byCpu: byCpu, wide: wide, compact: compact),
                    for (final p in list)
                      _ProcessRow(
                        process: p,
                        byCpu: byCpu,
                        wide: wide,
                        compact: compact,
                        cpuThreads: widget.cpuThreads,
                        scale: _scale(list, byCpu),
                        onTerminate: () => _confirmTerminate(p),
                        onLowerPriority: () => _confirmRenice(p),
                      ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  /// What a full bar means. For CPU the busiest row, but never less than
  /// one whole thread: in an idle list the top 2 % must not look full. For
  /// memory the largest RSS, never less than 1 GB, for the same reason.
  double _scale(List<ProcessInfo> list, bool byCpu) {
    if (byCpu) {
      final top = list.fold<double>(
        0,
        (m, p) => p.cpuPercent > m ? p.cpuPercent : m,
      );
      return top < 100 ? 100 : top;
    }
    final top = list.fold<int>(0, (m, p) => p.rssKb > m ? p.rssKb : m);
    return top < 1024 * 1024 ? 1024 * 1024 : top.toDouble();
  }

  Future<void> _confirmRenice(ProcessInfo process) async {
    // Il guscio condiviso dei dialoghi (core/widgets/dialogs): la guardia
    // `shared_dialog_guard_test` non ammette un AlertDialog nudo nuovo.
    final confirmed = await roomConfirm(
      context,
      title: context.l10n.machineReniceTitle(process.name),
      body: context.l10n.machineReniceBody,
      detail: Text(
        context.l10n.machinePidUser(process.pid, process.user),
        style: TextStyle(color: MachineText.muted),
      ),
      go: RoomAction(
        key: const ValueKey('machine.process.renice.confirm'),
        label: context.l10n.machineLower,
        icon: AppIcons.lower,
        onPressed: () {},
      ),
    );
    if (!confirmed || !mounted) return;

    final controller = _controller;
    final success = await controller.reniceProcess(process.pid);
    if (!mounted) return;
    final reason = controller.lastReniceFailure;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? context.l10n.machineReniceDone(process.name, process.pid)
              : context.l10n.machineReniceFailed(
                  process.name,
                  reason ?? context.l10n.machineSystemRefused,
                ),
        ),
      ),
    );
  }

  Future<void> _confirmTerminate(ProcessInfo process) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: HudTheme.panel,
        // Il pannello è scuro anche col tema chiaro di sistema: i testi lo
        // seguono, o il titolo sarebbe nero su viola.
        titleTextStyle: TextStyle(
          color: MachineText.primary,
          fontSize: 19,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: TextStyle(
          color: MachineText.primary,
          fontSize: 14,
          height: 1.4,
        ),
        title: Text(context.l10n.machineTerminateTitle(process.name)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10n.machinePidUser(process.pid, process.user),
                style: TextStyle(color: MachineText.muted),
              ),
              const SizedBox(height: 12),
              Text(context.l10n.machineTerminateBody),
              const SizedBox(height: 12),
              SelectableText(
                process.command,
                maxLines: 3,
                style: TextStyle(
                  color: MachineText.faint,
                  fontSize: 12,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: HudTheme.danger),
            child: Text(context.l10n.machineTerminate),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final controller = _controller;
    final success = await controller.killProcess(process.pid);
    if (!mounted) return;
    // Il motivo arriva dal kernel e si mostra così com'è: «Operation not
    // permitted» dice a chi legge cosa fare (serve un altro utente),
    // «Failed to kill process» no.
    final reason = controller.lastKillFailure;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? context.l10n.machineTerminated(process.name, process.pid)
              : context.l10n.machineTerminateFailed(
                  process.name,
                  reason ?? context.l10n.machineSystemRefused,
                ),
        ),
        duration: Duration(seconds: success ? 3 : 6),
        backgroundColor: success ? HudTheme.panel : HudTheme.danger,
      ),
    );
    if (success) unawaited(controller.load(widget.sort));
  }
}

const _pidWidth = 84.0;
const _userWidth = 104.0;
const _primaryWidth = 230.0;
const _primaryCompactWidth = 160.0;
const _secondaryWidth = 92.0;
const _actionWidth = 40.0;

class _HeaderRow extends StatelessWidget {
  final bool byCpu;
  final bool wide;
  final bool compact;

  const _HeaderRow({
    required this.byCpu,
    required this.wide,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: MachineText.faint, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 8),
      child: Row(
        children: [
          Expanded(child: Text(context.l10n.machineColProgram, style: style)),
          if (wide) ...[
            SizedBox(
              width: _pidWidth,
              child: Text('PID', style: style),
            ),
            SizedBox(
              width: _userWidth,
              child: Text(context.l10n.machineColUser, style: style),
            ),
          ],
          SizedBox(
            width: compact ? _primaryCompactWidth : _primaryWidth,
            child: Text(
              byCpu
                  ? MachinePart.cpu.titleIn(context)
                  : MachinePart.memory.titleIn(context),
              style: style,
            ),
          ),
          if (!compact)
            SizedBox(
              width: _secondaryWidth,
              child: Text(
                byCpu
                    ? MachinePart.memory.titleIn(context)
                    : MachinePart.cpu.titleIn(context),
                textAlign: TextAlign.right,
                style: style,
              ),
            ),
          const SizedBox(width: _actionWidth),
        ],
      ),
    );
  }
}

enum _RowAction { lowerPriority, terminate }

class _ProcessRow extends StatefulWidget {
  final ProcessInfo process;
  final bool byCpu;
  final bool wide;
  final bool compact;
  final int cpuThreads;
  final double scale;
  final VoidCallback onTerminate;
  final VoidCallback onLowerPriority;

  const _ProcessRow({
    required this.process,
    required this.byCpu,
    required this.wide,
    required this.compact,
    required this.cpuThreads,
    required this.scale,
    required this.onTerminate,
    required this.onLowerPriority,
  });

  @override
  State<_ProcessRow> createState() => _ProcessRowState();
}

class _ProcessRowState extends State<_ProcessRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.process;
    final threads = widget.cpuThreads > 0 ? widget.cpuThreads : 1;
    // ps counts one thread as 100 %: the machine's share is that over all.
    final machineShare = p.cpuPercent / threads;
    final numbers = TextStyle(
      color: MachineText.primary,
      fontSize: 13,
      fontWeight: FontWeight.w600,
      fontFeatures: MachineText.tabular,
    );
    final small = TextStyle(
      color: MachineText.faint,
      fontSize: 11.5,
      fontFeatures: MachineText.tabular,
    );

    final primary = widget.byCpu
        ? _Metric(
            fraction: p.cpuPercent / widget.scale,
            color: HudTheme.statusColor(machineShare),
            value: threadsIn(context.l10n, p.cpuPercent),
            detail: context.l10n.machineOfTotal(itPercent(machineShare)),
            tooltip: context.l10n.machinePsTooltip(itDecimal(p.cpuPercent)),
            valueStyle: numbers,
            detailStyle: small,
          )
        : _Metric(
            fraction: p.rssKb / widget.scale,
            color: HudTheme.statusColor(p.memPercent),
            value: itBytesFromKB(p.rssKb),
            detail: context.l10n.machineOfRam(itPercent(p.memPercent)),
            tooltip: context.l10n.machineRss,
            valueStyle: numbers,
            detailStyle: small,
          );
    final secondary = widget.byCpu
        ? itBytesFromKB(p.rssKb)
        : threadsFromPercent(p.cpuPercent);

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 4, 9),
        decoration: BoxDecoration(
          color: _hover ? Colors.white.withValues(alpha: 0.045) : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Expanded(
              child: Tooltip(
                message: p.command,
                waitDuration: const Duration(milliseconds: 600),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: MachineText.primary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.wide
                          ? p.command
                          : 'PID ${p.pid} · ${p.user} · ${p.command}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: MachineText.faint,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.wide) ...[
              SizedBox(
                width: _pidWidth,
                child: Text(
                  p.pid,
                  style: TextStyle(
                    color: MachineText.muted,
                    fontSize: 12.5,
                    fontFeatures: MachineText.tabular,
                  ),
                ),
              ),
              SizedBox(
                width: _userWidth,
                child: Text(
                  p.user,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: MachineText.muted, fontSize: 12.5),
                ),
              ),
            ],
            SizedBox(
              width: widget.compact ? _primaryCompactWidth : _primaryWidth,
              child: primary,
            ),
            if (!widget.compact)
              SizedBox(
                width: _secondaryWidth,
                child: Text(
                  secondary,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: MachineText.muted,
                    fontSize: 12.5,
                    fontFeatures: MachineText.tabular,
                  ),
                ),
              ),
            SizedBox(
              width: _actionWidth,
              child: PopupMenuButton<_RowAction>(
                tooltip: context.l10n.machineRowActions(p.name),
                icon: Icon(
                  AppIcons.moreHorizontal,
                  size: 16,
                  color: Colors.white.withValues(alpha: _hover ? 0.55 : 0.28),
                ),
                onSelected: (action) => switch (action) {
                  _RowAction.lowerPriority => widget.onLowerPriority(),
                  _RowAction.terminate => widget.onTerminate(),
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: _RowAction.lowerPriority,
                    child: Text(context.l10n.machineLowerPriority),
                  ),
                  PopupMenuItem(
                    value: _RowAction.terminate,
                    child: Text(
                      context.l10n.machineTerminate,
                      style: const TextStyle(color: HudTheme.danger),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  final double fraction;
  final Color color;
  final String value;
  final String detail;
  final String tooltip;
  final TextStyle valueStyle;
  final TextStyle detailStyle;

  const _Metric({
    required this.fraction,
    required this.color,
    required this.value,
    required this.detail,
    required this.tooltip,
    required this.valueStyle,
    required this.detailStyle,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: Row(
        children: [
          Expanded(
            child: LoadBar(fraction: fraction, color: color),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 92,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(value, style: valueStyle),
                Text(detail, style: detailStyle, maxLines: 1),
              ],
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  final String message;
  final String? detail;
  final VoidCallback onRetry;

  const _Problem({required this.message, required this.onRetry, this.detail});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        children: [
          Text(message, style: TextStyle(color: MachineText.primary)),
          if (detail != null) ...[
            const SizedBox(height: 6),
            Text(
              detail!,
              textAlign: TextAlign.center,
              style: TextStyle(color: MachineText.faint, fontSize: 12),
            ),
          ],
          const SizedBox(height: 10),
          TextButton(onPressed: onRetry, child: Text(context.l10n.commonRetry)),
        ],
      ),
    );
  }
}
