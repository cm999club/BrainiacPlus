import 'dart:convert';
import 'dart:io';

import 'notebooklm_client.dart' show isValidNotebookId;
import '../../../core/services/bookkeeping_io.dart';

/// The NotebookLM notebook a project is linked to.
class ResearchLink {
  final String notebookId;
  final String notebookTitle;

  const ResearchLink({required this.notebookId, required this.notebookTitle});
}

/// `.brainiac/research.json`: `{"notebookId": …, "notebookTitle": …}`, the
/// project's opt-in to NotebookLM. No file, or one that cannot be read, is a
/// project that is not linked (and the file is left as it is). Beside the
/// link it keeps `lastRun`, how the last «Approfondisci» ended (any end, so a
/// research that found nothing still leaves a trace the user and the agent
/// can read); a file with only `lastRun` is a project that is not linked.
/// Defensive sync IO like the sibling project services.
class ProjectResearchLinkService {
  const ProjectResearchLinkService();

  File file(String projectPath) => File('$projectPath/.brainiac/research.json');

  /// The link, or null when the project has none.
  ResearchLink? read(String projectPath) {
    try {
      final f = file(projectPath);
      if (!f.existsSync()) return null;
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! Map) return null;
      final id = decoded['notebookId'];
      // The id ends up on a command line and in a URL: a file that holds
      // anything else is not a link.
      if (id is! String || !isValidNotebookId(id.trim())) return null;
      final title = decoded['notebookTitle'];
      return ResearchLink(
        notebookId: id.trim(),
        notebookTitle: title is String ? title : '',
      );
    } catch (_) {
      return null;
    }
  }

  /// False when the id is not a notebook id or the file could not be written.
  /// The last run stays.
  bool save(String projectPath, ResearchLink link) {
    if (!isValidNotebookId(link.notebookId)) return false;
    final lastRun = _object(projectPath)?['lastRun'];
    return _write(projectPath, {
      'notebookId': link.notebookId,
      'notebookTitle': link.notebookTitle,
      'lastRun': ?lastRun,
    });
  }

  /// True when the project is no longer linked afterwards (also when it never
  /// was); false when the file could not be removed. The last run stays.
  bool clear(String projectPath) {
    try {
      final f = file(projectPath);
      if (!f.existsSync()) return true;
      final lastRun = _object(projectPath)?['lastRun'];
      if (lastRun == null) {
        f.deleteSync();
        return true;
      }
      return _write(projectPath, {'lastRun': lastRun});
    } catch (_) {
      return false;
    }
  }

  /// Records [run] as the project's `lastRun`, beside the link if there is
  /// one. False, with nothing written, when the project folder does not exist
  /// or the file is there but is not a JSON object (it is left as it is).
  bool recordRun(String projectPath, Map<String, Object?> run) {
    if (!Directory(projectPath).existsSync()) return false;
    final object = _object(projectPath);
    if (object == null) return false;
    return _write(projectPath, {...object, 'lastRun': run});
  }

  /// The last run [recordRun] wrote, or null when there is none.
  Map<String, Object?>? lastRun(String projectPath) {
    final run = _object(projectPath)?['lastRun'];
    return run is Map ? Map<String, Object?>.from(run) : null;
  }

  /// The file's object: empty when there is no file, null when the file
  /// cannot be read as one.
  Map<String, Object?>? _object(String projectPath) {
    try {
      final f = file(projectPath);
      if (!f.existsSync()) return {};
      final decoded = jsonDecode(f.readAsStringSync());
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  bool _write(String projectPath, Map<String, Object?> object) {
    try {
      final f = file(projectPath);
      writeBookkeepingFile(
        f.path,
        const JsonEncoder.withIndent('  ').convert(object),
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
