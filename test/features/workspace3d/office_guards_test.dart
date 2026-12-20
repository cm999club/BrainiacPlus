// Le guardie dell'ufficio (spec 2026-11-12-workspace-office-design.md,
// «Guardie»): la stanza produce un riferimento all'agente, mai un
// esecutore. Niente sotto lib/features/workspace3d costruisce una run,
// tocca la politica di esecuzione o scrive i file dei sottoagenti (lo fa
// solo il pannello «Sottoagenti»); e l'area AI non importa la stanza.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// I file Dart sotto [dir], in ordine.
List<File> dartFiles(String dir) =>
    Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

/// Le righe `import`/`export` di [source].
Iterable<String> directives(String source) => source
    .split('\n')
    .map((l) => l.trim())
    .where((l) => l.startsWith('import ') || l.startsWith('export '));

/// Cosa non va in [source] per la stanza: un import vietato, un nome
/// vietato, una scrittura dei sottoagenti.
List<String> officeViolations(String source) {
  final found = <String>[];
  for (final d in directives(source)) {
    for (final banned in const [
      'agentic_runner.dart',
      'execution_policy.dart',
    ]) {
      if (d.contains(banned)) found.add('importa $banned');
    }
  }
  // Fuori dai commenti: una riga che spiega la regola la può nominare.
  final code = source
      .split('\n')
      .where((l) => !l.trimLeft().startsWith('//'))
      .join('\n');
  for (final name in const [
    'ExecutionPolicy',
    'buildAgenticRunner',
    'AgenticRunner',
  ]) {
    if (RegExp('\\b$name\\b').hasMatch(code)) found.add('usa $name');
  }
  if (RegExp(
        r'ProjectAgentsService\s*\([^)]*\)\s*\.\s*(save|delete)\b',
      ).hasMatch(code) ||
      (code.contains('ProjectAgentsService') &&
          RegExp(r'\.\s*(save|delete)\s*\(').hasMatch(code))) {
    found.add('scrive i sottoagenti');
  }
  return found;
}

void main() {
  test('la guardia riconosce ciò che vieta', () {
    expect(
      officeViolations(
        "import '../../ai_assistant/services/agentic_runner.dart';",
      ),
      ['importa agentic_runner.dart'],
    );
    expect(
      officeViolations(
        "import 'package:brainiac_plus/features/ai_assistant/models/"
        "execution_policy.dart';",
      ),
      ['importa execution_policy.dart'],
    );
    expect(officeViolations('final p = ExecutionPolicy();'), [
      'usa ExecutionPolicy',
    ]);
    expect(officeViolations('buildAgenticRunner(ollama: o);'), [
      'usa buildAgenticRunner',
    ]);
    expect(
      officeViolations('const ProjectAgentsService().save(path, agent);'),
      ['scrive i sottoagenti'],
    );
    expect(
      officeViolations(
        'final s = ProjectAgentsService();\ns.delete(path, id);',
      ),
      ['scrive i sottoagenti'],
    );
    expect(
      officeViolations('// niente ExecutionPolicy qui\nfinal max = 8;'),
      isEmpty,
    );
    expect(officeViolations('ProjectAgentsService.maxTeam'), isEmpty);
  });

  test('niente sotto lib/features/workspace3d costruisce una run, tocca la '
      'politica o scrive i sottoagenti', () {
    final files = dartFiles('lib/features/workspace3d');
    // La scansione vede davvero la stanza, Scheda compresa.
    expect(
      files.map((f) => f.path),
      containsAll([
        'lib/features/workspace3d/screens/workspace3d_screen.dart',
        'lib/features/workspace3d/widgets/agent_card.dart',
      ]),
    );
    final bad = {
      for (final f in files)
        if (officeViolations(f.readAsStringSync()) case final v
            when v.isNotEmpty)
          f.path: v,
    };
    expect(bad, isEmpty);
  });

  test('l\'area AI non importa la stanza', () {
    final bad = [
      for (final f in dartFiles('lib/features/ai_assistant'))
        if (directives(
          f.readAsStringSync(),
        ).any((d) => d.contains('workspace3d/')))
          f.path,
    ];
    expect(bad, isEmpty);
  });
}
