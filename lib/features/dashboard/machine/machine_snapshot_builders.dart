import '../../../core/services/engine_live.dart';
import '../../../core/services/gpu_metrics_service.dart';
import '../../../core/services/local_ai_presets.dart';
import '../controllers/machine_history_provider.dart';
import '../controllers/process_controller.dart';
import '../controllers/storage_controller.dart';
import '../controllers/system_metrics_provider.dart';
import 'disk_io_probe.dart';
import 'disk_security.dart';
import 'gpu_process_probe.dart';
import 'kernel_probe.dart';
import 'machine_format.dart';
import 'machine_part.dart';
import 'machine_snapshot.dart';
import 'process_risk.dart';
import 'swap_probe.dart';

// Pure: every input is a value already read. The collector does the I/O,
// these only write it down, so what the expert reads is tested as text.

String _trend(String what, List<double> series, String Function(double) f) {
  final s = seriesStats(series);
  if (s == null) return '$what negli ultimi minuti: non ancora raccolto';
  final minutes = (series.length * 2 / 60).ceil();
  return '$what negli ultimi $minutes min: minimo ${f(s.min)}, media '
      '${f(s.mean)}, massimo ${f(s.max)}';
}

List<String> _processLines(List<ProcessInfo> top) => [
  for (final p in top.take(12))
    '${p.name} (PID ${p.pid}, utente ${p.user}): '
        '${threadsFromPercent(p.cpuPercent)}, ${itBytesFromKB(p.rssKb)} '
        '(${itPercent(p.memPercent)} della RAM) — ${_short(p.command)}',
];

String _short(String command) =>
    command.length > 140 ? '${command.substring(0, 140)}…' : command;

List<String> _riskLines(List<ProcessRisk> risks) => [
  for (final g in groupRisks(risks).take(12))
    '${g.name}${g.count > 1 ? ' ×${g.count}' : ''}: '
        '${g.signals.map((s) => s.reason).join('; ')}'
        '${g.hint == null ? '' : ' (spiegazione probabile: ${g.hint})'}',
];

MachineSnapshot cpuSnapshot({
  required SystemMetrics m,
  required MachineHistory history,
  required List<ProcessInfo> top,
  required List<ProcessRisk> risks,
  required DateTime at,
  KernelFacts? kernel,
}) {
  final threads = m.cpuCores > 0 ? m.cpuCores : m.perCoreUsage.length;
  final load = m.loadAverages;
  final cores = m.perCoreUsage;
  final busiest = cores.isEmpty
      ? null
      : cores.indexed.reduce((a, b) => b.$2 > a.$2 ? b : a);
  return MachineSnapshot(
    part: MachinePart.cpu,
    takenAt: at,
    sections: [
      SnapshotSection('Stato', [
        if (m.cpuModel.isNotEmpty) 'Modello: ${m.cpuModel}, $threads thread',
        'Carico adesso: ${itPercent(m.cpuUsage)} (${loadWord(m.cpuUsage)})',
        _trend('Carico', history.cpu, itPercent),
        if (load.length == 3)
          'Carico medio 1/5/15 min: '
              '${load.map((v) => itDecimal(v, 2)).join(' / ')} su $threads thread',
        m.cpuTempC == null
            ? 'Temperatura: nessun sensore leggibile'
            : 'Temperatura del package: ${m.cpuTempC!.round()} °C',
        if (history.cpuTemp.isNotEmpty)
          _trend('Temperatura', history.cpuTemp, (v) => '${v.round()} °C'),
        if (m.cpuFreqMHz != null)
          'Frequenza media: ${itDecimal(m.cpuFreqMHz! / 1000, 2)} GHz',
      ]),
      SnapshotSection('Thread', [
        if (busiest != null)
          'Il più carico: thread ${busiest.$1} a ${itPercent(busiest.$2)}',
        if (cores.isNotEmpty)
          'Quasi fermi (sotto 5 %): ${cores.where((v) => v < 5).length} '
              'su ${cores.length}',
        if (cores.isNotEmpty)
          'Per thread: ${[for (final (i, v) in cores.indexed) '$i:${v.round()}'].join(' ')}',
      ]),
      SnapshotSection(
        'Processi più attivi (%CPU di ps = media da quando sono partiti)',
        _processLines(top),
      ),
      SnapshotSection('Segnali da guardare', _riskLines(risks)),
      if (kernel != null && kernel.release.isNotEmpty)
        SnapshotSection('Kernel e attese', kernelLines(kernel)),
      const SnapshotSection('Cosa questa istantanea non vede', [
        'I dettagli dei processi di altri utenti (eseguibile, file aperti)',
        'Il carico istantaneo di un singolo processo: ps dà una media',
      ]),
    ],
  );
}

MachineSnapshot memorySnapshot({
  required SystemMetrics m,
  required MachineHistory history,
  required List<ProcessInfo> top,
  required List<SwapUsage> swap,
  required DateTime at,
}) {
  return MachineSnapshot(
    part: MachinePart.memory,
    takenAt: at,
    sections: [
      SnapshotSection('Stato', [
        'RAM totale: ${itBytesFromMB(m.totalMemoryMB)}',
        'In uso dai programmi: ${itBytesFromMB(m.usedMemoryMB)} '
            '(${itPercent(m.memoryUsage)}, ${fillWord(m.memoryUsage)})',
        'Disponibile: ${itBytesFromMB(m.freeMemoryMB)}',
        if (m.unusedMemoryMB > 0) ...[
          'Cache che il kernel libera da sé: ${itBytesFromMB(m.cacheMemoryMB)}',
          'Libera davvero: ${itBytesFromMB(m.unusedMemoryMB)}',
        ],
        _trend('In uso', history.ram, itPercent),
        m.swapTotalMB > 0
            ? 'Swap: ${itBytesFromMB(m.swapUsedMB)} di '
                  '${itBytesFromMB(m.swapTotalMB)} '
                  '(${itPercent(m.swapUsagePercent)})'
            : 'Swap: assente',
      ]),
      SnapshotSection('Processi che occupano più memoria (RSS)', [
        for (final p in top.take(12))
          '${p.name} (PID ${p.pid}, utente ${p.user}): '
              '${itBytesFromKB(p.rssKb)} (${itPercent(p.memPercent)}) — '
              '${_short(p.command)}',
      ]),
      SnapshotSection('Chi sta nello swap', [
        for (final s in swap.take(12))
          '${s.name} (PID ${s.pid}): ${itBytesFromKB(s.swapKb)}',
      ]),
      const SnapshotSection('Cosa questa istantanea non vede', [
        'La memoria condivisa contata due volte fra processi che la usano',
        'Gli eventi di OOM passati: il registro del kernel non è letto',
      ]),
    ],
  );
}

String _engineLabel(LocalAiBackend b) => switch (b) {
  LocalAiBackend.llamacpp => 'Qwen (llama.cpp)',
  LocalAiBackend.ds4 => 'DS4',
  LocalAiBackend.ollama => 'Ollama',
  LocalAiBackend.custom => 'Personalizzato',
};

MachineSnapshot gpuSnapshot({
  required List<GpuMetrics> cards,
  required String? gpuName,
  required MachineHistory history,
  required List<GpuProcessUsage> processes,
  required EngineLive? engines,
  required DateTime at,
}) {
  final ordered = [...cards]
    ..sort((a, b) => (b.vramTotalBytes ?? 0).compareTo(a.vramTotalBytes ?? 0));
  List<String> cardLines(GpuMetrics g, {required bool primary}) {
    final used = g.vramUsedMB;
    final total = g.vramTotalMB;
    return [
      '${primary && gpuName != null ? '$gpuName, ' : ''}${g.cardId}'
          '${g.pciId == null ? '' : ' (PCI ${g.pciId})'}',
      'Carico: ${g.busyPercent == null ? 'non esposto dal driver' : '${g.busyPercent} %'}',
      if (used != null && total != null)
        g.memoryKind == GpuMemoryKind.unified
            ? 'Memoria unificata (la stessa RAM della CPU, quota che la GPU '
                  'può usare): ${itBytesFromMB(used)} di ${itBytesFromMB(total)}'
            : '${g.memoryKind == GpuMemoryKind.integrated ? 'Riserva di memoria video (GPU integrata)' : 'Memoria video'}: '
                  '${itBytesFromMB(used)} di ${itBytesFromMB(total)}, '
                  'libera ${itBytesFromMB(total - used)}',
      if (g.sharedMemory case final s?)
        'Memoria condivisa (GTT, RAM di sistema che la GPU può mappare, '
            'più lenta della VRAM, non si somma fra schede): '
            '${itBytesFromMB(s.used / (1024 * 1024))} di '
            '${itBytesFromMB(s.total / (1024 * 1024))}',
      if (g.temperatureC != null)
        'Temperatura: bordo ${g.temperatureC!.round()} °C'
            '${g.junctionTempC == null ? '' : ', giunzione ${g.junctionTempC!.round()} °C'}'
            '${g.memTempC == null ? '' : ', memoria ${g.memTempC!.round()} °C'}',
      if (g.powerWatts != null)
        'Consumo: ${itDecimal(g.powerWatts!)} W'
            '${g.powerCapWatts == null ? '' : ' su un tetto di ${g.powerCapWatts!.round()} W'}',
      if (g.fanRpm != null) 'Ventola: ${g.fanRpm} giri/min',
      if (g.coreClockMHz != null)
        'Frequenze: core ${g.coreClockMHz} MHz'
            '${g.memClockMHz == null ? '' : ', memoria ${g.memClockMHz} MHz'}',
    ];
  }

  return MachineSnapshot(
    part: MachinePart.gpu,
    takenAt: at,
    sections: [
      if (ordered.isEmpty)
        const SnapshotSection('Schede', ['Nessuna scheda amdgpu leggibile'])
      else ...[
        SnapshotSection(
          'Scheda principale',
          cardLines(ordered.first, primary: true),
        ),
        SnapshotSection('Andamento della principale', [
          _trend('Carico', history.gpuBusy, itPercent),
          _trend('Memoria video in uso', history.gpuVram, itPercent),
          if (history.gpuTemp.isNotEmpty)
            _trend('Temperatura', history.gpuTemp, (v) => '${v.round()} °C'),
          if (history.gpuPower.isNotEmpty)
            _trend('Consumo', history.gpuPower, (v) => '${v.round()} W'),
        ]),
        for (final g in ordered.skip(1))
          SnapshotSection('Altra scheda', cardLines(g, primary: false)),
      ],
      SnapshotSection('Chi usa la memoria video (solo processi dell\'utente)', [
        for (final p in processes.take(12))
          '${p.name} (PID ${p.pid}) su ${p.card}: '
              '${itBytesFromKB(p.vramBytes / 1024)} di VRAM, '
              '${itBytesFromKB(p.gttBytes / 1024)} di GTT — ${_short(p.command)}',
      ]),
      if (engines != null)
        SnapshotSection('Motori AI locali', [
          for (final b in LocalAiBackend.values)
            if (engines.up.containsKey(b))
              '${_engineLabel(b)}: ${engines.isUp(b) ? 'acceso' : 'spento'}',
          for (final m in engines.ollamaLoaded)
            'Ollama tiene ${m.name}: ${itBytesFromKB(m.vramBytes / 1024)} di VRAM',
          if (engines.rizzoOnGpu) 'Rizzo Flow è sulla GPU',
        ]),
      const SnapshotSection('Cosa questa istantanea non vede', [
        'La memoria video dei processi di altri utenti (root, gdm)',
        'Il registro del driver (dmesg) e gli eventi di throttling',
      ]),
    ],
  );
}

MachineSnapshot diskSnapshot({
  required List<MountPoint> mounts,
  required List<MountSecurity> security,
  required List<DiskRate> rates,
  required List<DirectoryInfo> directories,
  String? directoriesOf,
  required DateTime at,
}) {
  String flags(MountSecurity s) => [
    s.encrypted ? 'cifrato (LUKS)' : 'non cifrato',
    if (s.readOnly) 'sola lettura',
    if (s.noexec) 'noexec',
    if (s.nosuid) 'nosuid',
    if (s.nodev) 'nodev',
  ].join(', ');

  return MachineSnapshot(
    part: MachinePart.disk,
    takenAt: at,
    sections: [
      SnapshotSection('Dispositivi montati', [
        for (final mp in mounts)
          '${mp.mountPoint} su ${mp.device} (${mp.fsType}): '
              '${mp.percentage} % pieno, ${itDfSize(mp.used)} occupati, '
              '${itDfSize(mp.available)} liberi di ${itDfSize(mp.size)}',
      ]),
      SnapshotSection('Sicurezza dei mount', [
        for (final s in security) '${s.mountPoint} (${s.fsType}): ${flags(s)}',
      ]),
      SnapshotSection('Traffico adesso', [
        for (final r in rates)
          '${r.device}: lettura ${itBytesFromKB(r.readBytesPerSecond / 1024)}/s, '
              'scrittura ${itBytesFromKB(r.writeBytesPerSecond / 1024)}/s, '
              'occupato ${itPercent(r.busyPercent)}',
      ]),
      if (directories.isNotEmpty)
        SnapshotSection('Cartelle più grandi in ${directoriesOf ?? '?'}', [
          for (final d in directories.take(12))
            '${d.path}: ${itDfSize(d.size)}',
        ]),
      const SnapshotSection('Cosa questa istantanea non vede', [
        'La salute SMART dei dischi: smartctl e nvme-cli vogliono root',
        'Gli errori di I/O nel registro del kernel',
      ]),
    ],
  );
}

/// The kernel lines of a snapshot: release and origin, PSI, scheduler.
List<String> kernelLines(KernelFacts k) {
  String wait(Pressure p) =>
      '${itDecimal(p.some, 1)} % del tempo qualcosa aspettava'
      '${p.full == null ? '' : ', ${itDecimal(p.full!, 1)} % tutto fermo'}'
      ' (ultimi 10 s)';
  return [
    'Kernel: ${k.release} (${switch (k.origin) {
      KernelOrigin.distro => 'della distribuzione, con gli aggiornamenti di sicurezza',
      KernelOrigin.mainline => 'mainline, senza aggiornamenti di sicurezza',
      KernelOrigin.rc => 'versione di prova rc, senza aggiornamenti di sicurezza',
    }})',
    if (k.cpu != null) 'Attesa della CPU: ${wait(k.cpu!)}',
    if (k.memory != null) 'Attesa della memoria: ${wait(k.memory!)}',
    if (k.io != null) 'Attesa del disco: ${wait(k.io!)}',
    if (k.schedExt != null)
      k.schedExt!.isEmpty
          ? 'Scheduler: quello del kernel (EEVDF), sched_ext spento'
          : 'Scheduler: ${k.schedExt} (sched_ext)',
  ];
}
