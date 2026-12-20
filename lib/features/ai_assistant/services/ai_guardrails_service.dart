import 'package:path/path.dart' as p;

import '../models/agent_profile.dart';

class AiGuardrailsService {
  static const List<String> _blockedPaths = [
    'pubspec.yaml',
    'pubspec.lock',
    'lib/main.dart',
    'android/',
    'ios/',
    'linux/',
    'macos/',
    'windows/',
    '.dart_tool/',
    'build/',
  ];

  /// Filters the file paths SHOWN under an assistant reply (the «File
  /// toccati» chips): display-only, it grants nothing. What an agent may
  /// actually write is decided by `ExecutionPolicy`.
  ///
  /// Returns the paths [agent]'s profile covers, in normalized form, or null
  /// when none survive. Paths are compared after `p.posix.normalize`, so
  /// `lib//main.dart`, `lib/x/../main.dart` and the like are not listed as
  /// ordinary files; paths that still climb out (`..`) or carry backslashes
  /// are dropped. Blocked prefixes ignore case; allowed prefixes match whole
  /// segments.
  List<String>? filterFilePaths(AgentProfile agent, List<String>? paths) {
    if (paths == null || paths.isEmpty) return paths;

    final filtered = <String>[];
    for (final raw in paths) {
      final path = _normalize(raw);
      if (path != null && _isAllowed(agent, path)) filtered.add(path);
    }
    return filtered.isEmpty ? null : filtered;
  }

  /// The posix-normalized [raw], or null when it cannot name a file inside
  /// the project: backslashes (another separator, read differently per
  /// platform), `..` left after normalizing, or nothing at all.
  static String? _normalize(String raw) {
    if (raw.contains(r'\')) return null;
    final path = p.posix.normalize(raw);
    if (path == '.' || p.posix.split(path).contains('..')) return null;
    return path;
  }

  bool _isAllowed(AgentProfile agent, String path) {
    final lower = path.toLowerCase();
    for (final blocked in _blockedPaths) {
      final b = blocked.toLowerCase();
      final dir = b.endsWith('/') ? b.substring(0, b.length - 1) : b;
      if (lower == dir || lower.startsWith(b)) {
        return false;
      }
    }

    for (final allowed in agent.allowedPaths) {
      // An empty prefix admits everything, as plain startsWith did.
      if (allowed.isEmpty) return true;
      final dir = allowed.endsWith('/')
          ? allowed.substring(0, allowed.length - 1)
          : allowed;
      final matchesDir = !allowed.endsWith('/') && path == dir;
      if (matchesDir || path.startsWith('$dir/')) {
        return true;
      }
    }

    return false;
  }
}
