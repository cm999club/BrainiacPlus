import 'dart:convert';
import 'dart:io';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// I «Sempre per questo progetto» della persona, fuori da ogni progetto:
/// `~/.brainiac/approvals.json` =
/// `{ "schema": 1, "projects": { "<percorso>": ["mcp:gridcraft"] } }`.
///
/// Mai dentro il progetto: lì un agente può scrivere (anche col `run`) e un
/// repo clonato può arrivare con il file già pronto, e un «sempre» scritto
/// da loro aprirebbe il trust gate MCP senza che tu l'abbia deciso.
///
/// Un tipo d'azione per voce, mai un comando intero: oggi solo le chiamate
/// a un server MCP non fidato (spec 2026-11-05, D3). Un file che non si
/// legge vale «niente»: si chiede di nuovo, che è la direzione sicura.
class ProjectApprovals {
  static const schemaVersion = 1;

  /// La home dell'utente; null = `$HOME`.
  final String? home;

  const ProjectApprovals({this.home});

  File get file =>
      File('${home ?? userHomeDir() ?? ''}/.brainiac/approvals.json');

  Map<String, Set<String>> _readAll() {
    try {
      if (!file.existsSync()) return {};
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map || json['schema'] != schemaVersion) return {};
      final projects = json['projects'];
      if (projects is! Map) return {};
      return {
        for (final e in projects.entries)
          if (e.key is String && e.value is List)
            e.key as String: (e.value as List).whereType<String>().toSet(),
      };
    } catch (_) {
      return {};
    }
  }

  Set<String> read(String projectPath) => _readAll()[projectPath] ?? const {};

  /// Aggiunge [actionKind] per [projectPath]; false se il file non si è
  /// potuto scrivere (la conferma di adesso vale lo stesso, la prossima
  /// volta si richiede).
  bool allow(String projectPath, String actionKind) {
    final all = _readAll();
    all[projectPath] = {...?all[projectPath], actionKind};
    try {
      file.parent.createSync(recursive: true);
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(
        jsonEncode({
          'schema': schemaVersion,
          'projects': {
            for (final e in all.entries) e.key: (e.value.toList()..sort()),
          },
        }),
      );
      tmp.renameSync(file.path);
      return true;
    } catch (_) {
      return false;
    }
  }
}
