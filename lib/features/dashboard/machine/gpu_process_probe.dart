import 'dart:io';
import 'dart:isolate';

/// One DRM client of one process, as its `/proc/<pid>/fdinfo/<fd>` says.
class DrmClient {
  final String clientId;

  /// PCI address of the card («0000:7b:00.0»).
  final String pdev;
  final int vramKib;
  final int gttKib;

  const DrmClient({
    required this.clientId,
    required this.pdev,
    required this.vramKib,
    required this.gttKib,
  });

  /// Reads one fdinfo file; null when it is not a DRM client (most fds are
  /// files and sockets).
  ///
  /// `drm-total-*` is what the client allocated. `drm-resident-*` (and
  /// amdgpu's `drm-memory-*`, the same figure) counts every buffer the
  /// client can see, imported ones included: measured on this machine,
  /// gnome-shell «held» 33,8 GB of a 32 GB card that way, against 643 MB
  /// allocated. So total first, then amdgpu's `amd-requested-*`, and the
  /// resident figure only from a kernel that gives nothing else.
  static DrmClient? parse(String fdinfo) {
    String? field(String key) {
      final m = RegExp('^$key:\\s*(.+)\$', multiLine: true).firstMatch(fdinfo);
      return m?.group(1)?.trim();
    }

    final id = field('drm-client-id');
    if (id == null) return null;
    int kib(String key) {
      final raw = field(key);
      if (raw == null) return 0;
      final m = RegExp(r'^(\d+)\s*([KMG]i?B)?$').firstMatch(raw);
      if (m == null) return 0;
      final value = int.tryParse(m.group(1)!) ?? 0;
      return switch (m.group(2)) {
        'MiB' || 'MB' => value * 1024,
        'GiB' || 'GB' => value * 1024 * 1024,
        // A bare number is bytes in the DRM usage-stats document.
        null => value ~/ 1024,
        _ => value,
      };
    }

    int first(String region) {
      for (final key in [
        'drm-total-$region',
        'amd-requested-$region',
        'drm-memory-$region',
        'drm-resident-$region',
      ]) {
        if (field(key) != null) return kib(key);
      }
      return 0;
    }

    return DrmClient(
      clientId: id,
      pdev: field('drm-pdev') ?? '',
      vramKib: first('vram'),
      gttKib: first('gtt'),
    );
  }
}

/// How much memory of a card one process holds.
class GpuProcessUsage {
  final int pid;
  final String name;
  final String command;

  /// The card's DRM id («card1»), or its PCI address when unknown.
  final String card;
  final int vramBytes;
  final int gttBytes;

  const GpuProcessUsage({
    required this.pid,
    required this.name,
    required this.command,
    required this.card,
    required this.vramBytes,
    required this.gttBytes,
  });
}

/// Sums the clients of one process: a process opens the same client on
/// several fds (dup, fork), and counting each fd would count it twice.
List<({String pdev, int vramKib, int gttKib})> sumClients(
  Iterable<DrmClient> clients,
) {
  final byClient = <String, DrmClient>{};
  for (final c in clients) {
    byClient['${c.pdev}#${c.clientId}'] = c;
  }
  final byCard = <String, ({int vram, int gtt})>{};
  for (final c in byClient.values) {
    final now = byCard[c.pdev] ?? (vram: 0, gtt: 0);
    byCard[c.pdev] = (vram: now.vram + c.vramKib, gtt: now.gtt + c.gttKib);
  }
  return [
    for (final e in byCard.entries)
      (pdev: e.key, vramKib: e.value.vram, gttKib: e.value.gtt),
  ];
}

/// Who holds the GPU's memory, process by process.
///
/// Reads the fdinfo of the fds that point at `/dev/dri`: only the user's
/// own processes are readable, which is the honest limit of a non-root app
/// and is said on the page. The scan touches many small files, so it runs
/// in an isolate and only while someone looks at it.
class GpuProcessProbe {
  final String procRoot;
  final String drmRoot;

  const GpuProcessProbe({
    this.procRoot = '/proc',
    this.drmRoot = '/sys/class/drm',
  });

  Future<List<GpuProcessUsage>> read() {
    final proc = procRoot;
    final drm = drmRoot;
    return Isolate.run(() => scan(proc, drm));
  }

  /// The scan itself, synchronous; public for tests on a fake tree.
  static List<GpuProcessUsage> scan(String procRoot, String drmRoot) {
    final cards = _cardsByPdev(drmRoot);
    final result = <GpuProcessUsage>[];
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
      final clients = <DrmClient>[];
      try {
        for (final fd in Directory('${entry.path}/fd').listSync()) {
          final String target;
          try {
            target = Link(fd.path).targetSync();
          } on FileSystemException {
            continue;
          }
          if (!target.startsWith('/dev/dri/')) continue;
          final name = fd.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
          try {
            final client = DrmClient.parse(
              File('${entry.path}/fdinfo/$name').readAsStringSync(),
            );
            if (client != null) clients.add(client);
          } on FileSystemException {
            continue;
          }
        }
      } on FileSystemException {
        // Another user's process: its fds are not ours to read.
        continue;
      }
      if (clients.isEmpty) continue;
      final name = _read('${entry.path}/comm') ?? '$pid';
      final command = (_read('${entry.path}/cmdline') ?? '')
          .replaceAll('\u0000', ' ')
          .trim();
      for (final card in sumClients(clients)) {
        if (card.vramKib == 0 && card.gttKib == 0) continue;
        result.add(
          GpuProcessUsage(
            pid: pid,
            name: name,
            command: command.isEmpty ? name : command,
            card: cards[card.pdev] ?? card.pdev,
            vramBytes: card.vramKib * 1024,
            gttBytes: card.gttKib * 1024,
          ),
        );
      }
    }
    result.sort((a, b) => b.vramBytes.compareTo(a.vramBytes));
    return result;
  }

  /// `card1` for `0000:7b:00.0`: the device link of each card ends in its
  /// PCI address.
  static Map<String, String> _cardsByPdev(String drmRoot) {
    final map = <String, String>{};
    try {
      for (final entry in Directory(drmRoot).listSync()) {
        final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (!RegExp(r'^card\d+$').hasMatch(name)) continue;
        try {
          final target = Link('${entry.path}/device').targetSync();
          final pdev = target.split('/').lastWhere((s) => s.isNotEmpty);
          map[pdev] = name;
        } on FileSystemException {
          continue;
        }
      }
    } on FileSystemException {
      return map;
    }
    return map;
  }

  static String? _read(String path) {
    try {
      return File(path).readAsStringSync().trim();
    } on FileSystemException {
      return null;
    }
  }
}
