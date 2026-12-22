import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_format.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_part.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/gpu_memory_map.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_l10n.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Quanti agenti lavorano in background adesso: quello al lavoro (la coda è
/// seriale, al più uno) e quelli che aspettano il loro turno.
typedef BackgroundLoad = ({int running, int queued});

/// Il carico della coda letto dal suo stato: un `select`, così la card non
/// si ridisegna a ogni passo di un agente ma solo quando cambiano i numeri.
final backgroundLoadProvider = Provider<BackgroundLoad>((ref) {
  return ref.watch(
    backgroundAgentQueueProvider.select((s) {
      var running = 0;
      var queued = 0;
      for (final t in s.tasks) {
        if (t.status == TaskStatus.running) running++;
        if (t.status == TaskStatus.queued) queued++;
      }
      return (running: running, queued: queued);
    }),
  );
});

/// Porta in vista un controllo della card quando prende il fuoco e sta
/// sopra il bordo della lista.
///
/// Il Tab in avanti scorre la lista solo verso il basso. Sulla finestra
/// larga «Adesso» apre la colonna di destra: dopo l'ultima riga di
/// sinistra, in fondo alla pagina, il fuoco saltava in cima, fuori vista.
void _revealOnFocus(BuildContext context, bool focused) {
  if (!focused) return;
  Scrollable.ensureVisible(
    context,
    alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
  );
}

/// «Adesso»: quanto lavorano processore, memoria e scheda grafica in questo
/// momento, e quanti agenti girano in background.
///
/// La scheda «Il tuo sistema» dice che macchina è; questa dice cosa sta
/// facendo, con le stesse letture della plancia (`systemMetricsProvider`,
/// `gpuMetricsProvider`, ogni 2 s) e le stesse fasce di colore e di parole
/// delle pagine della macchina (`HudTheme.statusColor`, `loadWordIn`,
/// `fillWordIn`): il colore non è mai l'unico a dirlo. Ogni misura apre la
/// sua pagina.
///
/// Processore e memoria stanno in due righe compatte; lo spazio va alla
/// scheda grafica, dove la memoria dei modelli si legge in riquadri (quella
/// della scheda, veloce; la RAM in prestito, più lenta; o la RAM sola di
/// una GPU integrata, o la memoria unica di un Mac) e nel righello di
/// quanto può essere grande un modello.
class LiveMachineCard extends ConsumerWidget {
  const LiveMachineCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final m = ref.watch(systemMetricsProvider);
    final gpu = ref.watch(gpuMetricsProvider);
    final load = ref.watch(backgroundLoadProvider);
    final read = m.hasReading;

    final cpu = _CompactMeter(
      key: const ValueKey('settings.system.live.cpu'),
      icon: AppIcons.cpu,
      label: MachinePart.cpu.titleIn(context),
      percent: read ? m.cpuUsage : null,
      value: read ? itPercent(m.cpuUsage) : '—',
      detail: read
          ? [
              loadWordIn(l10n, m.cpuUsage),
              if (m.cpuTempC != null) '${m.cpuTempC!.round()} °C',
            ].join(' · ')
          : l10n.systemLiveReading,
      fill: false,
      route: AppRoutes.cpuDetail,
    );
    // La RAM che la scheda grafica ha preso adesso: una GPU che non è un
    // Mac la prende dalla RAM del PC, e la barra della memoria la segna
    // in arancio. Sotto 256 MB è solo il driver.
    final shared = gpu?.memoryKind == GpuMemoryKind.unified
        ? null
        : gpu?.sharedMemory;
    final lentMB = shared != null && shared.used >= 256 * 1024 * 1024
        ? shared.used / (1024 * 1024)
        : null;
    final memory = _CompactMeter(
      key: const ValueKey('settings.system.live.memory'),
      icon: AppIcons.ram,
      label: MachinePart.memory.titleIn(context),
      percent: read ? m.memoryUsage : null,
      value: read ? itPercent(m.memoryUsage) : '—',
      detail: read
          ? [
              l10n.systemLiveUsedOf(
                itBytesFromMB(m.usedMemoryMB),
                itBytesFromMB(m.totalMemoryMB),
              ),
              if (lentMB != null)
                l10n.systemLiveLentToGpu(itBytesFromMB(lentMB)),
            ].join(' · ')
          : l10n.systemLiveReading,
      lent: read && lentMB != null && m.totalMemoryMB > 0
          ? lentMB / m.totalMemoryMB * 100
          : null,
      fill: true,
      route: AppRoutes.ramDetail,
    );

    const gap = 10.0;
    return SettingsCard(
      key: const ValueKey('settings.system.live'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            title: l10n.systemLiveTitle,
            subtitle: l10n.systemLiveSubtitle,
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, c) {
              final pair = Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: cpu),
                  const SizedBox(width: gap),
                  Expanded(child: memory),
                ],
              );
              final agents = _AgentsLine(load: load);
              Widget below(Widget top) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [top, const SizedBox(height: 12), agents],
              );
              if (gpu == null) return below(pair);
              final panel = _GpuPanel(gpu: gpu);
              // Largo: processore e memoria in colonna a sinistra, un terzo
              // dello spazio; la scheda grafica prende il resto. Stretto:
              // i due in fila, la scheda sotto a tutta larghezza.
              if (c.maxWidth < 720) {
                return below(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      pair,
                      const SizedBox(height: gap),
                      panel,
                    ],
                  ),
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: (c.maxWidth - gap) * 0.32,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: cpu),
                          const SizedBox(height: gap),
                          Expanded(child: memory),
                          // Largo: gli agenti chiudono la colonna, così
                          // processore e memoria non restano vuoti.
                          const SizedBox(height: gap),
                          agents,
                        ],
                      ),
                    ),
                    const SizedBox(width: gap),
                    Expanded(child: panel),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// La scheda grafica: carico in testa, poi la memoria per i modelli in
/// riquadri e, per una scheda che può prendere RAM in prestito, il
/// righello di quanto può essere grande un modello. Tutto il pannello apre
/// la pagina della scheda grafica.
class _GpuPanel extends StatelessWidget {
  final GpuMetrics gpu;

  const _GpuPanel({required this.gpu});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final busy = gpu.busyPercent?.toDouble();
    final label = MachinePart.gpu.titleIn(context);
    final value = busy == null ? '—' : itPercent(busy);
    final detail = [
      if (busy != null) loadWordIn(l10n, busy),
      if (gpu.temperatureC != null) '${gpu.temperatureC!.round()} °C',
      if (busy == null && gpu.temperatureC == null) l10n.systemLiveNotRead,
    ].join(' · ');
    final tiles = _tiles(context);
    final ruler = ModelSizeRuler.applies(gpu);

    final state = gpuMemoryStateOf(gpu);
    final showStatus = tiles.isNotEmpty && state != null;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            HudTheme.violet.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.03),
          ],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HudTheme.violetSoft.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            label: [
              '$label: $value, $detail',
              for (final t in tiles) t.spokenIn(l10n),
            ].join('. '),
            excludeSemantics: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: const ValueKey('settings.system.live.gpu'),
                borderRadius: BorderRadius.circular(14),
                onFocusChange: (focused) => _revealOnFocus(context, focused),
                onTap: () =>
                    Navigator.of(context).pushNamed(AppRoutes.gpuDetail),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    12,
                    14,
                    showStatus ? 10 : 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            AppIcons.gpu,
                            size: 16,
                            color: Colors.white.withValues(alpha: 0.8),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  detail,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: SettingsText.detail,
                                ),
                              ],
                            ),
                          ),
                          Text(
                            value,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            AppIcons.chevronRight,
                            size: 14,
                            color: Colors.white.withValues(alpha: 0.35),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _Bar(
                        percent: busy,
                        color: busy == null
                            ? Colors.white.withValues(alpha: 0.3)
                            : HudTheme.statusColor(busy),
                      ),
                      if (tiles.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Text(
                          l10n.gpuMemTitle,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < tiles.length; i++) ...[
                                if (i > 0) const SizedBox(width: 8),
                                Expanded(child: tiles[i]),
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (ruler) ...[
                        const SizedBox(height: 14),
                        ModelSizeRuler(gpu: gpu, compact: true),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (showStatus)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: GpuMemoryStatus(
                gpu: gpu,
                compact: true,
                onAction: () =>
                    Navigator.of(context).pushNamed(AppRoutes.settingsAI),
              ),
            ),
        ],
      ),
    );
  }

  List<_PoolTile> _tiles(BuildContext context) {
    final l10n = context.l10n;
    final vram = gpu.vramTotalBytes != null && gpu.vramUsedBytes != null
        ? (used: gpu.vramUsedBytes!, total: gpu.vramTotalBytes!)
        : null;
    final shared = gpu.sharedMemory;
    return switch (gpu.memoryKind) {
      GpuMemoryKind.dedicated => [
        if (vram != null)
          _PoolTile(
            key: const ValueKey('settings.system.live.vram'),
            icon: AppIcons.gpu,
            title: l10n.gpuMemTileCard,
            speed: l10n.gpuMemFast,
            color: HudTheme.ok,
            level: 4,
            pool: vram,
          ),
        if (shared != null)
          _PoolTile(
            key: const ValueKey('settings.system.live.shared'),
            icon: AppIcons.ram,
            title: l10n.gpuMemTileBorrowed,
            speed: l10n.gpuMemSlow,
            color: HudTheme.amber,
            level: 1,
            pool: shared,
            quiet: true,
          ),
      ],
      GpuMemoryKind.integrated => [
        if (gpu.workingMemory case final pool?)
          _PoolTile(
            key: const ValueKey('settings.system.live.vram'),
            icon: AppIcons.ram,
            title: l10n.gpuMemTileRam,
            speed: l10n.gpuMemShared,
            color: HudTheme.indigo,
            level: 2,
            pool: pool,
            note: l10n.systemLiveIntegratedNote,
          ),
      ],
      GpuMemoryKind.unified => [
        if (vram != null)
          _PoolTile(
            key: const ValueKey('settings.system.live.vram'),
            icon: AppIcons.ram,
            title: l10n.gpuMemLaneUnified,
            speed: l10n.gpuMemFast,
            color: HudTheme.ok,
            level: 4,
            pool: vram,
            note: l10n.gpuMemUnifiedNote,
          ),
      ],
    };
  }
}

/// Un riquadro di memoria dentro la scheda grafica: nome corto, velocità
/// in una parola e a gradini, quanta è in uso in grande, una barra, e sotto
/// la percentuale con quanta ne resta libera.
class _PoolTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String speed;
  final Color color;

  /// Gradini di [GpuSpeedChip].
  final int level;
  final ({int used, int total}) pool;
  final String? note;

  /// La RAM in prestito: un passo più quieta, la memoria della scheda resta
  /// la prima cosa che l'occhio legge.
  final bool quiet;

  const _PoolTile({
    super.key,
    required this.icon,
    required this.title,
    required this.speed,
    required this.color,
    required this.level,
    required this.pool,
    this.note,
    this.quiet = false,
  });

  static const _mb = 1024 * 1024;

  String get _used => itBytesFromMB(pool.used / _mb);
  String get _total => itBytesFromMB(pool.total / _mb);
  String get _free =>
      itBytesFromMB((pool.total - pool.used).clamp(0, pool.total) / _mb);
  double get _percent => pool.total == 0 ? 0.0 : pool.used / pool.total * 100;

  String spokenIn(AppLocalizations l10n) => [
    '$title, $speed',
    l10n.systemLiveUsedOf(_used, _total),
    l10n.gpuMemTileFoot(itPercent(_percent), _free),
  ].join(', ');

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final percent = _percent;
    final barColor = quiet
        ? color
        : percent >= fillAlarm
        ? HudTheme.danger
        : percent >= fillAttention
        ? HudTheme.amber
        : color;
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: quiet ? 0.10 : 0.18),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GpuSpeedChip(
                text: speed,
                color: color,
                level: level,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              text: _used,
              children: [
                TextSpan(
                  text: '  /  $_total',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: quiet ? 0.8 : 0.97),
              fontSize: 19,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 7),
          _Bar(percent: percent, color: barColor, height: 6),
          const SizedBox(height: 6),
          Text(
            l10n.gpuMemTileFoot(itPercent(percent), _free),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: SettingsText.detail.copyWith(
              fontSize: 11,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (note != null) ...[
            const Spacer(),
            const SizedBox(height: 4),
            Text(
              note!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: SettingsText.detail.copyWith(fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}

/// Una barra sottile, vuota quando la misura non si legge. [lent] è la
/// parte della misura che la scheda grafica ha preso in prestito (0..100,
/// dentro [percent]): arancio alla fine della parte usata.
class _Bar extends StatelessWidget {
  final double? percent;
  final Color color;
  final double height;
  final double? lent;

  const _Bar({
    required this.percent,
    required this.color,
    this.height = 4,
    this.lent,
  });

  @override
  Widget build(BuildContext context) {
    final p = percent == null ? 0.0 : HudTheme.clampPercent(percent!) / 100;
    final l = lent == null
        ? 0.0
        : (HudTheme.clampPercent(lent!) / 100).clamp(0.0, p);
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: Colors.white.withValues(alpha: 0.08)),
            ),
            FractionallySizedBox(
              widthFactor: p,
              heightFactor: 1,
              child: ColoredBox(color: color),
            ),
            if (l > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: p,
                  heightFactor: 1,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FractionallySizedBox(
                      key: const ValueKey('settings.system.live.lent'),
                      widthFactor: p == 0 ? 0 : l / p,
                      heightFactor: 1,
                      child: const ColoredBox(color: HudTheme.amber),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  final String subtitle;

  const _Header({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          AppIcons.roomQuality,
          size: 18,
          color: Colors.white.withValues(alpha: 0.8),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: SettingsText.cardTitle),
              ),
              const SizedBox(height: 2),
              Text(subtitle, style: SettingsText.cardSubtitle),
            ],
          ),
        ),
        const SizedBox(width: 8),
        const _LiveBadge(),
      ],
    );
  }
}

/// «dal vivo»: un pallino verde e la parola, così chi guarda sa che i numeri
/// sotto si muovono da soli.
class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: HudTheme.ok.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: HudTheme.ok.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              color: HudTheme.ok,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            context.l10n.systemLiveBadge,
            style: const TextStyle(
              color: HudTheme.ok,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Processore o memoria in una riga compatta: etichetta e valore sulla
/// stessa linea, una barra sottile, una riga a parole. Apre la sua pagina.
class _CompactMeter extends StatelessWidget {
  final IconData icon;
  final String label;

  /// 0..100, null quando non si legge: la barra resta vuota.
  final double? percent;
  final String value;
  final String detail;

  /// Si riempie (memoria) o lavora (processore): fasce diverse, come nelle
  /// pagine della macchina.
  final bool fill;
  final String route;

  /// La parte di [percent] presa in prestito dalla scheda grafica.
  final double? lent;

  const _CompactMeter({
    super.key,
    required this.icon,
    required this.label,
    required this.percent,
    required this.value,
    required this.detail,
    required this.fill,
    required this.route,
    this.lent,
  });

  Color _color() {
    final p = percent;
    if (p == null) return Colors.white.withValues(alpha: 0.3);
    if (!fill) return HudTheme.statusColor(p);
    if (p >= fillAlarm) return HudTheme.danger;
    if (p >= fillAttention) return HudTheme.amber;
    return HudTheme.indigo;
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$label: $value, $detail',
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onFocusChange: (focused) => _revealOnFocus(context, focused),
          onTap: () => Navigator.of(context).pushNamed(route),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Icon(
                      icon,
                      size: 14,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.75),
                          fontSize: 12,
                        ),
                      ),
                    ),
                    Text(
                      value,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                _Bar(percent: percent, color: _color(), lent: lent),
                const SizedBox(height: 6),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: SettingsText.detail,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Gli agenti in background, con il passaggio alle loro esecuzioni.
class _AgentsLine extends StatelessWidget {
  final BackgroundLoad load;

  const _AgentsLine({required this.load});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final busy = load.running + load.queued > 0;
    final text = busy
        ? l10n.systemLiveAgents(load.running, load.queued)
        : l10n.systemLiveAgentsIdle;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: const ValueKey('settings.system.live.agents'),
        borderRadius: BorderRadius.circular(10),
        onFocusChange: (focused) => _revealOnFocus(context, focused),
        onTap: () => Navigator.of(context).pushNamed(AppRoutes.agentRuns),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            children: [
              Icon(
                AppIcons.agents,
                size: 16,
                color: busy
                    ? HudTheme.violetSoft
                    : Colors.white.withValues(alpha: 0.6),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: busy ? 0.9 : 0.65),
                    fontSize: 12.5,
                  ),
                ),
              ),
              Text(
                l10n.systemLiveAgentsOpen,
                style: const TextStyle(
                  color: HudTheme.accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                AppIcons.chevronRight,
                size: 14,
                color: HudTheme.accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
