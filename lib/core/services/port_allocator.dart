import 'dart:io';

import 'project_kind.dart';
import 'project_manifest.dart';
import 'stack_detector.dart';

/// Ports something on this machine already counts on: Vite's default, the
/// local AI servers (ds4 8000, llama.cpp 8081, the llamacpp Docker container 8080, ollama 11434),
/// Rizzo Flow 8017, the app's /metrics 9464, the Go gateway 9466, OTLP 4318, Vibe Kanban 3077, the
/// emulator console/adb 5554-5555. Never handed to a new project.
const reservedPorts = {
  3077,
  4318,
  5173,
  5554,
  5555,
  8000,
  8017,
  8080,
  8081,
  9464,
  9466,
  11434,
};

/// Whether 127.0.0.1:[port] can be bound right now.
Future<bool> canBindLoopback(int port) async {
  try {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await s.close();
    return true;
  } catch (_) {
    return false;
  }
}

/// The ports the projects under [projectDirs] already claim: those their
/// manifests declare, and for a known server stack WITHOUT a manifest the
/// [stablePortFor] it starts on — nothing is written down for it, but the
/// port is as good as taken.
Set<int> portsInManifests(Iterable<String> projectDirs) => {
  for (final dir in projectDirs)
    ...() {
      final m = ProjectManifest.load(dir);
      if (m != null) return [?m.port, ?m.postgresPort];
      final stack = detectStack(dir);
      final serves =
          stack != null && stack.kind != ProjectKind.flutter && stack.needsPort;
      return [if (serves) stablePortFor(dir)];
    }(),
};

/// The ports the other projects' manifests claim, read from disk now: a
/// manifest saved a moment ago is seen at once, and the open project's own
/// http port is never "taken by another project". Its own database port
/// is taken, though: with the database stopped it is only in the manifest,
/// and it must not be saved as the http port.
Set<int> portsClaimedByOthers({
  required Iterable<String> projectDirs,
  required String ownDir,
}) => {
  ...portsInManifests(projectDirs.where((d) => d != ownDir)),
  ?ProjectManifest.load(ownDir)?.postgresPort,
};

/// Hands a new server project its own loopback port in 5100–5199, so two
/// projects never fight over one and none collides with the AI servers.
class PortAllocator {
  final Future<bool> Function(int port) isFree;
  final int from;
  final int to;

  const PortAllocator({
    this.isFree = canBindLoopback,
    this.from = 5100,
    this.to = 5199,
  });

  /// The first free port not [used] by another project, or null.
  Future<int?> pick({Set<int> used = const {}}) async {
    for (var p = from; p <= to; p++) {
      if (reservedPorts.contains(p) || used.contains(p)) continue;
      if (await isFree(p)) return p;
    }
    return null;
  }
}

/// The port a server project WITHOUT a manifest runs on: derived from its
/// path, so it is the same at every «Avvia» and the URL to open is known
/// before the server prints it. In 5100–5199 like [PortAllocator]'s, never
/// a [reservedPorts] one (8080 belongs to the llama.cpp Docker
/// container), and never one of [claimed] — other projects' manifests.
///
/// A real bind probe is async; this is not, because the console needs the
/// command synchronously. Adopting the project («Usa questi comandi»)
/// fixes a probed port in its manifest.
int stablePortFor(String projectPath, {Set<int> claimed = const {}}) {
  // FNV-1a a 32 bit: stabile fra esecuzioni, a differenza di hashCode.
  var hash = 0x811c9dc5;
  for (final unit in projectPath.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  const from = 5100, span = 100;
  for (var i = 0; i < span; i++) {
    final port = from + (hash + i) % span;
    if (!reservedPorts.contains(port) && !claimed.contains(port)) return port;
  }
  return from;
}
