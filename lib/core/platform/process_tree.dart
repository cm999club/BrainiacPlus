import 'dart:async';
import 'dart:io';

import 'host_os_kind.dart';

/// One row of `ps`: who started whom, and when (a pid alone can be taken
/// by another program once its owner is gone).
typedef ProcessRow = ({int pid, int parent, String started});

/// Reads the answer of `ps -axo pid=,ppid=,lstart=` (the same on Linux and
/// macOS).
List<ProcessRow> parseProcessRows(String out) => [
  for (final line in out.split('\n'))
    if (RegExp(r'^\s*(\d+)\s+(\d+)\s+(.+?)\s*$').firstMatch(line) case final m?)
      (
        pid: int.parse(m.group(1)!),
        parent: int.parse(m.group(2)!),
        started: m.group(3)!,
      ),
];

/// [root]'s children, theirs, and so on; the nearest first, [root] left out.
List<ProcessRow> descendantsOf(int root, List<ProcessRow> rows) {
  final found = <ProcessRow>[];
  final seen = {root};
  var layer = [root];
  while (layer.isNotEmpty) {
    final next = [
      for (final r in rows)
        if (layer.contains(r.parent) && seen.add(r.pid)) r,
    ];
    found.addAll(next);
    layer = [for (final r in next) r.pid];
  }
  return found;
}

List<ProcessRow> _rows() {
  try {
    final r = Process.runSync('ps', ['-axo', 'pid=,ppid=,lstart=']);
    return r.exitCode == 0 ? parseProcessRows('${r.stdout}') : const [];
  } catch (_) {
    return const [];
  }
}

/// Stops [process] and everything it started.
///
/// Killing only the first one left the rest alive: `npm run dev` is npm, a
/// shell and Vite, and the last one kept the port, so the next «Avvia»
/// found it taken. On Windows it was the rule, not the exception: there a
/// killed parent never takes its children along.
///
/// Linux and macOS ask first (SIGTERM, so `flutter run` closes its app and
/// a server its files) and insist after [grace] with who is still there.
/// Windows has no such request: `taskkill /T /F` ends the tree.
void killProcessTree(
  Process process, {
  HostOs? os,
  Duration grace = const Duration(seconds: 4),
}) {
  final host = os ?? hostOsFrom(Platform.operatingSystem);
  if (host == HostOs.windows) {
    try {
      Process.runSync('taskkill', ['/PID', '${process.pid}', '/T', '/F']);
    } catch (_) {
      // The kill below is what is left.
    }
    process.kill();
    return;
  }
  final family = descendantsOf(process.pid, _rows());
  process.kill();
  for (final p in family) {
    Process.killPid(p.pid);
  }
  var ended = false;
  unawaited(process.exitCode.then((_) => ended = true, onError: (_) => true));
  Timer(grace, () {
    if (!ended) process.kill(ProcessSignal.sigkill);
    if (family.isEmpty) return;
    final alive = {for (final r in _rows()) r.pid: r.started};
    for (final p in family) {
      if (alive[p.pid] == p.started) {
        Process.killPid(p.pid, ProcessSignal.sigkill);
      }
    }
  });
}
