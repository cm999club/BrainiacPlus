import 'dart:io';
import 'dart:isolate';

/// One process with part of its memory moved to swap.
class SwapUsage {
  final int pid;
  final String name;
  final int swapKb;

  const SwapUsage({
    required this.pid,
    required this.name,
    required this.swapKb,
  });
}

/// Reads `Name` and `VmSwap` from one `/proc/<pid>/status`; null for a
/// kernel thread (no VmSwap line) or nothing swapped.
SwapUsage? parseSwapStatus(int pid, String status) {
  final swap = RegExp(
    r'^VmSwap:\s+(\d+)\s*kB',
    multiLine: true,
  ).firstMatch(status);
  final kb = int.tryParse(swap?.group(1) ?? '') ?? 0;
  if (kb <= 0) return null;
  final name =
      RegExp(r'^Name:\s+(.+)$', multiLine: true).firstMatch(status)?.group(1) ??
      '$pid';
  return SwapUsage(pid: pid, name: name.trim(), swapKb: kb);
}

/// «Chi sta nello swap»: the processes whose memory the kernel moved to
/// disk, largest first. `status` is readable for every process, other
/// users' included, so this list is complete — unlike the GPU one.
class SwapProbe {
  final String procRoot;

  const SwapProbe({this.procRoot = '/proc'});

  Future<List<SwapUsage>> read({int limit = 15}) {
    final root = procRoot;
    return Isolate.run(() => scan(root, limit: limit));
  }

  static List<SwapUsage> scan(String procRoot, {int limit = 15}) {
    final result = <SwapUsage>[];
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
      try {
        final usage = parseSwapStatus(
          pid,
          File('${entry.path}/status').readAsStringSync(),
        );
        if (usage != null) result.add(usage);
      } on FileSystemException {
        // Gone between the listing and the read.
        continue;
      }
    }
    result.sort((a, b) => b.swapKb.compareTo(a.swapKb));
    return result.length > limit ? result.sublist(0, limit) : result;
  }
}
