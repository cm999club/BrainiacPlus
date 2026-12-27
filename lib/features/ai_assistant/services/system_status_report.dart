import '../../../core/services/inference_activity.dart'
    show InferenceActivitySnapshot, InferenceCall;
import '../../../core/services/inference_telemetry_service.dart'
    show InferenceTelemetry;
import '../../../core/services/system_health.dart';
import '../../../core/services/system_metrics_service.dart';
import '../../dashboard/controllers/process_controller.dart';

/// Un disco, come lo vuole [assessHealth].
typedef DiskUsage = ({String mount, int percent, int freeGB, int totalGB});

/// Il rapporto che il tool `status` consegna al modello.
///
/// Formattatore puro: chi lo chiama raccoglie le misure, questo le mette in
/// parole. Prima il tool rispondeva con GPU e tok/s soltanto — e l'app non
/// sapeva rispondere a «Com'è messo il sistema?», che è il primo
/// suggerimento che offre su una chat vuota — mentre CPU, memoria, swap,
/// dischi, processi e i verdetti di soglia erano già misurati, ma cablati
/// solo ai widget della plancia.
String formatSystemStatus({
  required RealtimeSystemMetrics metrics,
  List<DiskUsage> disks = const [],
  List<ProcessInfo> topCpu = const [],
  List<ProcessInfo> topMemory = const [],
  String? gpuLine,
  String? inferenceLine,
}) {
  final buf = StringBuffer('Machine status:\n');

  final load = metrics.loadAverages.isEmpty
      ? ''
      : ', load ${metrics.loadAverages.map((l) => l.toStringAsFixed(2)).join(' ')}';
  buf.writeln(
    '• CPU: ${metrics.cpuUsagePercent.toStringAsFixed(1)}% '
    'on ${metrics.cpuCores} cores$load',
  );

  buf.writeln(
    '• Memory: ${metrics.memoryUsagePercent.toStringAsFixed(1)}% '
    '(${metrics.usedMemoryMB}/${metrics.totalMemoryMB} MB, '
    '${metrics.freeMemoryMB} MB free)',
  );

  // Swap a zero su una macchina senza swap non è un dato: è l'assenza di
  // swap, e dirla come «0%» farebbe pensare a una misura.
  if (metrics.swapTotalMB > 0) {
    buf.writeln(
      '• Swap: ${metrics.swapUsagePercent.toStringAsFixed(1)}% '
      '(${metrics.swapUsedMB}/${metrics.swapTotalMB} MB)',
    );
  } else {
    buf.writeln('• Swap: none configured');
  }

  if (disks.isEmpty) {
    buf.writeln(
      '• Disk: ${metrics.diskUsagePercent.toStringAsFixed(1)}% '
      '(${metrics.freeDiskGB} GB free of ${metrics.totalDiskGB} GB)',
    );
  } else {
    for (final d in disks) {
      buf.writeln(
        '• Disk ${d.mount}: ${d.percent}% '
        '(${d.freeGB} GB free of ${d.totalGB} GB)',
      );
    }
  }

  if (gpuLine != null) buf.writeln('• $gpuLine');
  if (inferenceLine != null) buf.writeln('• $inferenceLine');

  buf.write(_processes('Top CPU', topCpu, (p) => p.cpu));
  buf.write(_processes('Top memory', topMemory, (p) => p.mem));

  // Gli stessi verdetti del guardiano della plancia: se un disco è oltre
  // soglia, si dice con la sua frase invece di lasciare al modello il
  // compito di accorgersene da una percentuale.
  final step = assessHealth(
    cpuPercent: metrics.cpuUsagePercent.round(),
    memoryPercent: metrics.memoryUsagePercent.round(),
    swapPercent: metrics.swapTotalMB > 0
        ? metrics.swapUsagePercent.round()
        : null,
    freeMemoryMB: metrics.freeMemoryMB,
    totalMemoryMB: metrics.totalMemoryMB,
    disks: disks,
    // Nessuno stato da ricordare: qui si fotografa, non si sorveglia.
    armed: const {},
  );
  if (step.toAnnounce.isNotEmpty) {
    buf.writeln('\nOver threshold:');
    for (final v in step.toAnnounce) {
      buf.writeln('• ${v.line}');
    }
  }

  return buf.toString().trimRight();
}

/// The «Inference» line of the report, from the meter's snapshot and
/// `/metrics`: the last answer's speed with how it was taken, else the
/// server's average since it started, else that it is unknown — never the
/// per-scrape gauge, which read 0 between answers, and nothing under
/// [InferenceCall.minRate] (D4), which `toStringAsFixed(1)` would print as
/// «0.0 tok/s» and the agent would read as a stalled engine. Then who keeps
/// the engine busy: the app's own open calls, or a request from outside it.
/// English, like the rest of the tool's text (D18).
String inferenceStatusLine(
  InferenceActivitySnapshot snapshot,
  InferenceTelemetry? telemetry, {
  String Function(String url, String model)? nameOf,
}) {
  final last = snapshot.lastCompleted;
  final lastRate = last?.finalTokensPerSecond;
  final average = telemetry?.averagePredictedTps;
  final String head;
  if (last != null && lastRate != null && lastRate >= InferenceCall.minRate) {
    final source = last.finalRateFromServer
        ? 'server-measured'
        : last.outputExact
        ? 'measured by the app'
        : 'estimated';
    head =
        'Inference: last answer ${lastRate.toStringAsFixed(1)} tok/s on '
        '${nameOf?.call(last.backendUrl, last.model) ?? last.model} ($source)';
  } else if (average != null && average >= InferenceCall.minRate) {
    head =
        'Inference: llama.cpp average since server start '
        '${average.toStringAsFixed(1)} tok/s';
  } else {
    head = 'Inference: local LLM speed unknown';
  }
  final open = snapshot.open.length;
  if (open > 0) return '$head; busy: $open call${open == 1 ? '' : 's'} open';
  if (telemetry?.isBusy ?? false) {
    return '$head; llama.cpp busy with a request from outside the app';
  }
  return head;
}

String _processes(
  String title,
  List<ProcessInfo> procs,
  String Function(ProcessInfo) value,
) {
  // Una lista vuota si dice; una sezione fantasma no.
  if (procs.isEmpty) return '';
  final buf = StringBuffer('$title: ');
  buf.write(
    procs
        .take(3)
        .map((p) => '${_shortCommand(p.command)} (${value(p)}%)')
        .join(', '),
  );
  return '${buf.toString()}\n';
}

/// Solo il nome dell'eseguibile: una riga di `ps` completa di argomenti
/// riempirebbe il contesto senza dire di più.
String _shortCommand(String command) {
  final first = command.trim().split(RegExp(r'\s+')).first;
  final name = first.split('/').last;
  return name.length > 32 ? '${name.substring(0, 31)}…' : name;
}

/// I mount letti da una riga di `df -B1G --output=target,pcent,avail,size`.
///
/// Puro: il comando lo esegue chi chiama. Le pseudo-partizioni (tmpfs,
/// /snap, /run) si scartano — riempiono l'elenco e non sono spazio che si
/// possa liberare.
List<DiskUsage> parseDiskUsage(String dfOutput) {
  final disks = <DiskUsage>[];
  for (final line in dfOutput.split('\n').skip(1)) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 4) continue;
    final mount = parts[0];
    if (mount.startsWith('/snap') ||
        mount.startsWith('/run') ||
        mount.startsWith('/sys') ||
        mount.startsWith('/dev')) {
      continue;
    }
    final percent = int.tryParse(parts[1].replaceAll('%', ''));
    final free = int.tryParse(parts[2].replaceAll('G', ''));
    final total = int.tryParse(parts[3].replaceAll('G', ''));
    if (percent == null || free == null || total == null) continue;
    // Un mount da 0 GB è una pseudo-partizione: non è spazio.
    if (total <= 0) continue;
    disks.add((mount: mount, percent: percent, freeGB: free, totalGB: total));
  }
  return disks;
}
