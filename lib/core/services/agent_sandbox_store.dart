/// Which projects let the agent's `run` use Docker (Task B1c). The file is
/// `~/.brainiac/agent_sandbox.json`, never the project's `.brainiac/`, where
/// agents write: only the app writes it, when the person flips the switch in
/// «Sandbox dei comandi».
///
/// Same shape as `cloud_engines.json`: a schema number and one entry per
/// project path (normalised, links resolved), a temporary file then a rename,
/// an unreadable file read as empty, 0600. Off is the absence of an entry.
library;

import 'dart:convert';
import 'dart:io';

import '../gateway/gateway_token_file.dart' show writeGatewayTokenFile;
import 'bookkeeping_io.dart' show appHomeDir;
import 'cloud/cloud_engine_store.dart' show CloudEngineStore;

class AgentSandboxStore {
  const AgentSandboxStore({this.home});

  static const int schemaVersion = 1;

  /// Null = the app's home ([appHomeDir], `$HOME` by default).
  final String? home;

  File get file =>
      File('${home ?? appHomeDir() ?? ''}/.brainiac/agent_sandbox.json');

  Map<String, Object?> _readRaw() {
    try {
      if (!file.existsSync()) return {};
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map || json['schema'] != schemaVersion) return {};
      final projects = json['projects'];
      if (projects is! Map) return {};
      return {
        for (final e in projects.entries)
          if (e.key is String) e.key as String: e.value,
      };
    } catch (_) {
      return {};
    }
  }

  bool _newerOnDisk() {
    try {
      if (!file.existsSync()) return false;
      final json = jsonDecode(file.readAsStringSync());
      final schema = json is Map ? json['schema'] : null;
      return schema is int && schema > schemaVersion;
    } catch (_) {
      return false;
    }
  }

  /// Whether the agent's commands in [projectPath] may use Docker.
  bool dockerAllowed(String projectPath) {
    final key = CloudEngineStore.keyFor(projectPath);
    for (final e in _readRaw().entries) {
      if (CloudEngineStore.keyFor(e.key) != key) continue;
      final v = e.value;
      return v is Map && v['docker'] == true;
    }
    return false;
  }

  /// Turns Docker on or off for [projectPath]. False when the file could not
  /// be written (the previous one is intact). Written by
  /// [writeGatewayTokenFile]: a fresh random temporary file made exclusively,
  /// 0600, then a rename that never follows a link planted by someone else.
  Future<bool> setDockerAllowed(String projectPath, bool allowed) async {
    if (_newerOnDisk()) return false;
    final projects = _readRaw();
    final key = CloudEngineStore.keyFor(projectPath);
    projects.removeWhere((k, _) => CloudEngineStore.keyFor(k) == key);
    if (allowed) projects[key] = {'docker': true};
    try {
      await writeGatewayTokenFile(
        'agent_sandbox.json',
        const JsonEncoder.withIndent(
          '  ',
        ).convert({'schema': schemaVersion, 'projects': projects}),
        root: file.parent,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
