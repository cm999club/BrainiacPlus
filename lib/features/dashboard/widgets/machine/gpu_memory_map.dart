import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/services/gpu_metrics_service.dart';
import '../../../../core/theme/app_icons.dart';
import '../../machine/machine_format.dart';
import '../hud/hud_theme.dart';
import 'machine_page.dart';
import 'machine_readouts.dart';

const _mib = 1024 * 1024;

/// «Memoria per i modelli»: where a model lives on this GPU, said for
/// someone who never heard of VRAM or GTT.
///
/// One lane per pool the GPU really uses, each with its speed in a word
/// («Veloce», «Più lenta», «Condivisa») and a bar of used and free; one
/// sentence above that says what kind of GPU this is, and a tip under it
/// with the one rule that matters for models. A discrete card shows its own
/// memory and, apart, the RAM it may borrow: never summed, because a model
/// split across the two runs at the speed of the slow part. An integrated
/// GPU has only the RAM; a Mac has one pool for both.
class GpuMemoryMap extends StatelessWidget {
  final GpuMetrics gpu;

  /// The PC's RAM, to say that the borrowed memory is part of it. Null
  /// before the first reading.
  final int? ramTotalMB;

  /// The status line's button («Scegli un altro modello», «Apri il
  /// Motore»); null hides it.
  final VoidCallback? onAction;

  const GpuMemoryMap({
    super.key,
    required this.gpu,
    this.ramTotalMB,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final vram = gpu.vramTotalBytes != null && gpu.vramUsedBytes != null
        ? (used: gpu.vramUsedBytes!, total: gpu.vramTotalBytes!)
        : null;
    final shared = gpu.sharedMemory;
    final ram = ramTotalMB == null ? null : itBytesFromMB(ramTotalMB!);
    String gb(int bytes) => itBytesFromMB(bytes / _mib);

    final lanes = <Widget>[];
    String intro;
    String tip;
    String? fast;

    switch (gpu.memoryKind) {
      case GpuMemoryKind.dedicated:
        if (vram == null) return const SizedBox.shrink();
        fast = gb(vram.total);
        intro = shared == null
            ? l10n.gpuMemIntroDedicatedNoShared(gb(vram.total))
            : l10n.gpuMemIntroDedicated(gb(vram.total), gb(shared.total));
        tip = l10n.gpuMemTipDedicated;
        lanes.add(
          _Lane(
            key: const ValueKey('gpu.memory.card'),
            icon: AppIcons.gpu,
            title: l10n.gpuMemLaneCard,
            speed: l10n.gpuMemFast,
            speedColor: HudTheme.ok,
            level: 4,
            pool: vram,
            note: l10n.gpuMemCardNote,
          ),
        );
        if (shared != null) {
          lanes.add(
            _Lane(
              key: const ValueKey('gpu.memory.borrowed'),
              icon: AppIcons.ram,
              title: l10n.gpuMemLaneBorrowed,
              speed: l10n.gpuMemSlow,
              speedColor: HudTheme.amber,
              level: 1,
              pool: shared,
              note: ram == null
                  ? l10n.gpuMemBorrowedNoteNoRam
                  : l10n.gpuMemBorrowedNote(ram),
              quiet: true,
            ),
          );
        }
      case GpuMemoryKind.integrated:
        final pool = shared ?? vram;
        if (pool == null) return const SizedBox.shrink();
        intro = l10n.gpuMemIntroIntegrated(gb(pool.total));
        tip = l10n.gpuMemTipIntegrated;
        final reserved = shared != null && vram != null && vram.total > 0
            ? l10n.gpuMemReservedNote(gb(vram.total))
            : null;
        lanes.add(
          _Lane(
            key: const ValueKey('gpu.memory.ram'),
            icon: AppIcons.ram,
            title: l10n.gpuMemLaneRam,
            speed: l10n.gpuMemShared,
            speedColor: HudTheme.indigo,
            level: 2,
            pool: pool,
            note: [
              if (ram != null) l10n.gpuMemPartOfRam(ram),
              ?reserved,
            ].join(' · '),
          ),
        );
      case GpuMemoryKind.unified:
        if (vram == null) return const SizedBox.shrink();
        fast = gb(vram.total);
        intro = ram == null
            ? l10n.gpuMemIntroUnifiedNoRam(gb(vram.total))
            : l10n.gpuMemIntroUnified(gb(vram.total), ram);
        tip = l10n.gpuMemTipUnified;
        lanes.add(
          _Lane(
            key: const ValueKey('gpu.memory.unified'),
            icon: AppIcons.ram,
            title: l10n.gpuMemLaneUnified,
            speed: l10n.gpuMemFast,
            speedColor: HudTheme.ok,
            level: 4,
            pool: vram,
            note: l10n.gpuMemUnifiedNote,
          ),
        );
    }

    return MachineSection(
      key: const ValueKey('gpu.memory'),
      title: l10n.gpuMemTitle,
      trailing: fast == null
          ? null
          : Text(
              l10n.gpuMemFastTotal(fast),
              style: TextStyle(
                color: MachineText.muted,
                fontSize: 12.5,
                fontFeatures: MachineText.tabular,
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            intro,
            style: TextStyle(
              color: MachineText.muted,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          for (final lane in lanes) ...[const SizedBox(height: 14), lane],
          if (ModelSizeRuler.applies(gpu)) ...[
            const SizedBox(height: 18),
            ModelSizeRuler(gpu: gpu),
          ],
          const SizedBox(height: 14),
          GpuMemoryStatus(gpu: gpu, onAction: onAction),
          const SizedBox(height: 12),
          _Tip(text: tip),
        ],
      ),
    );
  }
}

/// One pool: its name, its speed in a word, a bar of used and free, and a
/// line that says where it comes from.
class _Lane extends StatelessWidget {
  final IconData icon;
  final String title;
  final String speed;
  final Color speedColor;

  /// Steps of [GpuSpeedChip].
  final int level;
  final ({int used, int total}) pool;
  final String note;

  /// The borrowed RAM: drawn a step quieter, so the card's own memory
  /// stays the first thing the eye reads.
  final bool quiet;

  const _Lane({
    super.key,
    required this.icon,
    required this.title,
    required this.speed,
    required this.speedColor,
    required this.level,
    required this.pool,
    required this.note,
    this.quiet = false,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final usedMB = pool.used / _mib;
    final freeMB = (pool.total - pool.used).clamp(0, pool.total) / _mib;
    final percent = pool.total == 0 ? 0.0 : pool.used / pool.total * 100;
    return Semantics(
      container: true,
      label: '$title, $speed',
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: quiet ? 0.025 : 0.045),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: speedColor.withValues(alpha: 0.28)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: speedColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: MachineText.primary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                GpuSpeedChip(text: speed, color: speedColor, level: level),
              ],
            ),
            const SizedBox(height: 10),
            SegmentBar(
              total: pool.total / _mib,
              segments: [
                Segment(
                  l10n.machineInUse,
                  usedMB,
                  quiet ? speedColor : fillColor(percent),
                  itBytesFromMB(usedMB),
                ),
                Segment(
                  l10n.gpuMemFree,
                  freeMB,
                  Colors.white.withValues(alpha: 0.12),
                  itBytesFromMB(freeMB),
                ),
              ],
            ),
            if (note.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                note,
                style: TextStyle(color: MachineText.faint, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// How fast a pool is for a model, in a word and in steps: four little
/// bars of rising height, as many lit as the pool is quick (the card's own
/// memory four, the shared RAM of an integrated GPU two, borrowed RAM one).
/// Word and steps together: the colour is never the only sign.
class GpuSpeedChip extends StatelessWidget {
  final String text;
  final Color color;

  /// 1..4 lit steps.
  final int level;
  final bool compact;

  const GpuSpeedChip({
    super.key,
    required this.text,
    required this.color,
    required this.level,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final h = compact ? 10.0 : 12.0;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < 4; i++) ...[
            if (i > 0) const SizedBox(width: 1.5),
            Container(
              width: compact ? 2.5 : 3,
              height: h * (i + 1) / 4,
              decoration: BoxDecoration(
                color: i < level ? color : color.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ],
          SizedBox(width: compact ? 5 : 6),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: compact ? 10.5 : 11.5,
              fontWeight: FontWeight.w600,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// The one rule for models on this kind of GPU.
class _Tip extends StatelessWidget {
  final String text;

  const _Tip({required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(AppIcons.info, size: 15, color: HudTheme.violetSoft),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: MachineText.muted,
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }
}

/// «Quanto può essere grande un modello»: one line from zero to the card's
/// memory (fast, green) and on through the RAM it may borrow (slow,
/// amber), with a mark at what the GPU holds now. Only for a discrete card
/// that can borrow: elsewhere there is one speed and nothing to compare.
/// No LayoutBuilder inside, so it can sit in an IntrinsicHeight row.
class ModelSizeRuler extends StatelessWidget {
  final GpuMetrics gpu;

  /// Smaller type and gaps, for the «Adesso» card.
  final bool compact;

  const ModelSizeRuler({super.key, required this.gpu, this.compact = false});

  /// Whether [gpu] has two speeds to show.
  static bool applies(GpuMetrics gpu) =>
      gpu.memoryKind == GpuMemoryKind.dedicated &&
      gpu.sharedMemory != null &&
      (gpu.vramTotalBytes ?? 0) > 0;

  @override
  Widget build(BuildContext context) {
    if (!applies(gpu)) return const SizedBox.shrink();
    final l10n = context.l10n;
    final fast = gpu.vramTotalBytes!;
    final shared = gpu.sharedMemory!;
    final whole = fast + shared.total;
    final vramUsed = gpu.vramUsedBytes ?? 0;
    final now = vramUsed + shared.used;
    String gb(int bytes) => itBytesFromMB(bytes / _mib);
    final small = compact ? 11.0 : 12.0;
    final fastFlex = (fast / whole * 1000).round().clamp(1, 999);

    Widget legend(Color color, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: MachineText.muted, fontSize: small),
          ),
        ),
      ],
    );

    return Semantics(
      key: const ValueKey('gpu.memory.ruler'),
      container: true,
      label: [
        l10n.gpuMemRulerTitle,
        l10n.gpuMemRulerFast(gb(fast)),
        l10n.gpuMemRulerSlow(gb(whole)),
        l10n.gpuMemRulerNow(gb(now)),
      ].join(', '),
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.gpuMemRulerTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: MachineText.primary,
                    fontSize: compact ? 12 : 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                l10n.gpuMemRulerNow(gb(now)),
                style: TextStyle(
                  color: MachineText.faint,
                  fontSize: small,
                  fontFeatures: MachineText.tabular,
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 8 : 10),
          SizedBox(
            height: compact ? 10 : 12,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Row(
                children: [
                  Expanded(
                    flex: fastFlex,
                    child: _RulerPart(
                      color: HudTheme.ok,
                      used: fast == 0 ? 0 : vramUsed / fast,
                    ),
                  ),
                  Container(width: 2, color: Colors.black54),
                  Expanded(
                    flex: 1000 - fastFlex,
                    child: _RulerPart(
                      color: HudTheme.amber,
                      used: shared.total == 0 ? 0 : shared.used / shared.total,
                      striped: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: compact ? 6 : 8),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              legend(HudTheme.ok, l10n.gpuMemRulerFast(gb(fast))),
              legend(HudTheme.amber, l10n.gpuMemRulerSlow(gb(whole))),
            ],
          ),
        ],
      ),
    );
  }
}

/// How the memory for models is doing now, in three states.
enum GpuMemoryState {
  /// There is room: a model runs at the speed of the memory it sits in.
  room,

  /// The card is full and has spilled onto borrowed RAM: much slower.
  borrowing,

  /// Nothing left: a bigger model does not start, or crawls.
  full,
}

/// The one rule for [GpuMemoryState]. Null when the GPU says nothing about
/// its memory.
///
/// A discrete card borrows only when its own memory is nearly full and a
/// real amount (1 GiB or more) sits in the RAM: drivers always keep a few
/// hundred MB there, which is not a model spilling over. Full is the whole
/// memory the GPU can use, borrowed RAM included, at [fillAlarm].
GpuMemoryState? gpuMemoryStateOf(GpuMetrics gpu) {
  const gib = 1024 * _mib;
  final shared = gpu.sharedMemory;
  final working = gpu.workingMemory;
  if (working == null || working.total <= 0) return null;
  if (gpu.memoryKind == GpuMemoryKind.dedicated && shared != null) {
    final total = working.total + shared.total;
    final used = working.used + shared.used;
    if (total > 0 && used / total * 100 >= fillAlarm) {
      return GpuMemoryState.full;
    }
    if (working.used / working.total * 100 >= fillAlarm && shared.used >= gib) {
      return GpuMemoryState.borrowing;
    }
    return GpuMemoryState.room;
  }
  return working.used / working.total * 100 >= fillAlarm
      ? GpuMemoryState.full
      : GpuMemoryState.room;
}

/// One line that says how the memory for models is doing, with colour,
/// glyph and words together (never colour alone), and when it helps one
/// button: «Scegli un altro modello» while borrowing, «Apri il Motore» when
/// full. [onAction] null hides the button.
class GpuMemoryStatus extends StatelessWidget {
  final GpuMetrics gpu;
  final VoidCallback? onAction;
  final bool compact;

  const GpuMemoryStatus({
    super.key,
    required this.gpu,
    this.onAction,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = gpuMemoryStateOf(gpu);
    if (state == null) return const SizedBox.shrink();
    final shared = gpu.sharedMemory;
    final (
      IconData icon,
      Color color,
      String text,
      String? action,
    ) = switch (state) {
      GpuMemoryState.room => (
        AppIcons.check,
        HudTheme.ok,
        gpu.memoryKind == GpuMemoryKind.integrated
            ? l10n.gpuMemStateRoomShared
            : l10n.gpuMemStateRoomFast,
        null,
      ),
      GpuMemoryState.borrowing => (
        AppIcons.warning,
        HudTheme.amber,
        l10n.gpuMemStateBorrowing(itBytesFromMB((shared?.used ?? 0) / _mib)),
        l10n.gpuMemActionPickModel,
      ),
      GpuMemoryState.full => (
        AppIcons.xCircle,
        HudTheme.danger,
        l10n.gpuMemStateFull,
        l10n.gpuMemActionOpenEngine,
      ),
    };
    final button = action == null || onAction == null
        ? null
        : TextButton(
            key: const ValueKey('gpu.memory.status.action'),
            onPressed: onAction,
            style: TextButton.styleFrom(
              foregroundColor: Color.lerp(color, Colors.white, 0.35),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 30),
              textStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Text(action),
          );
    final line = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: compact ? 14 : 15, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: MachineText.primary.withValues(alpha: 0.88),
              fontSize: compact ? 12 : 13,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
    return Container(
      key: const ValueKey('gpu.memory.status'),
      padding: EdgeInsets.fromLTRB(10, compact ? 7 : 9, 6, compact ? 7 : 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: button == null
          ? line
          : Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 4,
              children: [line, button],
            ),
    );
  }
}

/// One stretch of [ModelSizeRuler]: the part in use bright, the rest dim;
/// the borrowed RAM striped, so the two speeds differ by more than colour.
class _RulerPart extends StatelessWidget {
  final Color color;
  final double used;
  final bool striped;

  const _RulerPart({
    required this.color,
    required this.used,
    this.striped = false,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.infinite,
      painter: _RulerPainter(
        color: color,
        used: used.clamp(0.0, 1.0),
        striped: striped,
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  final Color color;
  final double used;
  final bool striped;

  _RulerPainter({
    required this.color,
    required this.used,
    required this.striped,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Offset.zero & size;
    canvas.drawRect(whole, Paint()..color = color.withValues(alpha: 0.22));
    if (striped) {
      canvas.save();
      canvas.clipRect(whole);
      final stripe = Paint()
        ..color = color.withValues(alpha: 0.22)
        ..strokeWidth = 2;
      for (var x = -size.height; x < size.width; x += 6) {
        canvas.drawLine(
          Offset(x, size.height),
          Offset(x + size.height, 0),
          stripe,
        );
      }
      canvas.restore();
    }
    if (used > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width * used, size.height),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RulerPainter old) =>
      old.color != color || old.used != used || old.striped != striped;
}
