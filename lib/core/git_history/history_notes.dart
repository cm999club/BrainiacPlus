/// «In breve» kept per commit, so it is not asked again: in
/// `<git dir>/brainiac/history_notes.json` (spec 2026-11-10 §6.4).
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'ai_context.dart';
import 'git_dir.dart';

class HistoryNotes {
  const HistoryNotes();

  File _file(String gitDir) =>
      File(p.join(brainiacDir(gitDir), 'history_notes.json'));

  Future<Map<String, ({String summary, Risk risk})>> read(String gitDir) async {
    try {
      final f = _file(gitDir);
      if (!await f.exists()) return {};
      final json = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return {
        for (final e in json.entries)
          if (e.value is Map)
            e.key: (
              summary: (e.value as Map)['summary'] as String? ?? '',
              risk: Risk.values.firstWhere(
                (r) => r.name == (e.value as Map)['risk'],
                orElse: () => Risk.unknown,
              ),
            ),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> put(String gitDir, String sha, String summary, Risk risk) async {
    final all = await read(gitDir);
    all[sha] = (summary: summary, risk: risk);
    final f = _file(gitDir);
    await f.parent.create(recursive: true);
    await f.writeAsString(
      jsonEncode({
        for (final e in all.entries)
          e.key: {'summary': e.value.summary, 'risk': e.value.risk.name},
      }),
    );
  }
}
