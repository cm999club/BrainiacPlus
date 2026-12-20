import 'dart:io';

/// Why a process deserves a second look. Signals, not verdicts: the
/// expert reads them with everything else, and the page says «da
/// guardare», never «malware».
enum RiskSignal {
  deletedExecutable('il suo eseguibile è stato cancellato dal disco'),
  runsFromTemp('gira da una cartella temporanea'),
  minerName('il nome è quello di un miner di criptovalute noto'),
  hiddenName('il nome comincia con un punto, come un file nascosto');

  final String reason;
  const RiskSignal(this.reason);
}

class ProcessRisk {
  final int pid;
  final String name;
  final List<RiskSignal> signals;

  /// The innocent explanation that is most often the true one, when there
  /// is one: measured on this machine, every «deleted executable» was a
  /// browser updated and not restarted, every «temporary folder» an
  /// AppImage. The expert reads it too: a signal without context reads
  /// like an alarm.
  final String? hint;

  const ProcessRisk({
    required this.pid,
    required this.name,
    required this.signals,
    this.hint,
  });
}

/// The likely innocent reason for [signals], from where the executable is.
String? riskHint(List<RiskSignal> signals, String? exe) {
  if (signals.contains(RiskSignal.minerName)) return null;
  if (signals.contains(RiskSignal.runsFromTemp) &&
      (exe?.contains('/.mount_') ?? false)) {
    return 'un\'AppImage si monta in /tmp: di solito è normale';
  }
  if (signals.contains(RiskSignal.deletedExecutable)) {
    return 'succede dopo un aggiornamento: il programma gira ancora con la '
        'versione vecchia finché non lo riavvii';
  }
  return null;
}

/// One line per program instead of one per process: thirty Chrome
/// processes with the same signal are one finding.
List<({String name, int count, List<RiskSignal> signals, String? hint})>
groupRisks(List<ProcessRisk> risks) {
  final groups = <String, List<ProcessRisk>>{};
  for (final r in risks) {
    groups
        .putIfAbsent(
          '${r.name}|${r.signals.map((s) => s.name).join(',')}',
          () => [],
        )
        .add(r);
  }
  final result = [
    for (final g in groups.values)
      (
        name: g.first.name,
        count: g.length,
        signals: g.first.signals,
        hint: g.first.hint,
      ),
  ];
  // A miner name first, whatever the count; then the rest, larger first.
  int weight(List<RiskSignal> s) => s.contains(RiskSignal.minerName) ? 1 : 0;
  result.sort((a, b) {
    final w = weight(b.signals) - weight(a.signals);
    return w != 0 ? w : b.count - a.count;
  });
  return result;
}

final _miners = RegExp(
  r'^(xmrig|xmr-stak|minerd|cpuminer|ccminer|nbminer|t-rex|lolminer|ethminer|'
  r'phoenixminer|nanominer|kdevtmpfsi|kinsing|teamredminer|srbminer)',
  caseSensitive: false,
);

const _tempDirs = ['/tmp/', '/dev/shm/', '/var/tmp/'];

/// The signals of one process from its name and the target of its
/// `/proc/<pid>/exe` link (null when not readable: another user's process).
List<RiskSignal> riskSignals({required String name, String? exe}) {
  final signals = <RiskSignal>[];
  if (exe != null) {
    if (exe.endsWith(' (deleted)')) signals.add(RiskSignal.deletedExecutable);
    if (_tempDirs.any(exe.startsWith)) signals.add(RiskSignal.runsFromTemp);
  }
  if (_miners.hasMatch(name)) signals.add(RiskSignal.minerName);
  if (name.startsWith('.')) signals.add(RiskSignal.hiddenName);
  return signals;
}

/// Looks at every process the user can read. Cheap: one readlink and one
/// small read per process.
class ProcessRiskProbe {
  final String procRoot;

  const ProcessRiskProbe({this.procRoot = '/proc'});

  List<ProcessRisk> scan() {
    final result = <ProcessRisk>[];
    final List<FileSystemEntity> entries;
    try {
      entries = Directory(procRoot).listSync();
    } on FileSystemException {
      return const [];
    }
    for (final entry in entries) {
      final pid = int.tryParse(
        entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
      );
      if (pid == null) continue;
      String name;
      try {
        name = File('${entry.path}/comm').readAsStringSync().trim();
      } on FileSystemException {
        continue;
      }
      String? exe;
      try {
        exe = Link('${entry.path}/exe').targetSync();
      } on FileSystemException {
        exe = null;
      }
      final signals = riskSignals(name: name, exe: exe);
      if (signals.isNotEmpty) {
        result.add(
          ProcessRisk(
            pid: pid,
            name: name,
            signals: signals,
            hint: riskHint(signals, exe),
          ),
        );
      }
    }
    return result;
  }
}
