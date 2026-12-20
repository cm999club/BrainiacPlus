// La guardia dei dialoghi dell'area progetto (piano 2026-11-15, task 6): ogni
// dialogo nuovo passa dal guscio condiviso (`core/widgets/dialogs/`), non da
// un `AlertDialog`/`Dialog`/`SimpleDialog` nudo. I siti di oggi sono un
// elenco con il loro conto: il task che ne migra uno toglie la voce, e una
// voce che non trova più niente (o ne trova di più) fa fallire. Così il conto
// scende e non risale.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Cartelle dell'area progetto dove vale la regola.
const _roots = [
  'lib/features/dashboard',
  'lib/features/ai_assistant/widgets/project',
  'lib/features/ai_assistant/widgets/chat',
  'lib/features/craft_apps',
];

final _bare = RegExp(r'\b(AlertDialog|SimpleDialog|Dialog)\(');

/// Il conto di oggi, per file. Si accorcia a ogni migrazione.
const allowedBareDialogs = <String, int>{
  'lib/features/dashboard/history/widgets/go_back_actions.dart': 3,
  'lib/features/dashboard/widgets/new_project/step_plan.dart': 2,
  'lib/features/dashboard/history/widgets/save_version_dialog.dart': 2,
  'lib/features/dashboard/history/widgets/branches_panel.dart': 3,
  'lib/features/dashboard/widgets/new_project/new_project_wizard.dart': 1,
  'lib/features/dashboard/widgets/machine/process_table.dart': 1,
  'lib/features/dashboard/widgets/hud/dashboard_shortcuts.dart': 1,
  'lib/features/dashboard/screens/disk_detail_screen.dart': 1,
  'lib/features/dashboard/history/widgets/update_dialog.dart': 1,
  'lib/features/dashboard/board/board_edit.dart': 1,
  'lib/features/ai_assistant/widgets/project/proposal_review_dialog.dart': 2,
  'lib/features/ai_assistant/widgets/project/project_sources_panel.dart': 2,
  'lib/features/ai_assistant/widgets/project/unsaved_edits.dart': 1,
  'lib/features/ai_assistant/widgets/project/research_button.dart': 1,
  'lib/features/ai_assistant/widgets/project/kit_review_dialog.dart': 1,
  'lib/features/ai_assistant/widgets/project/identity_logo_section.dart': 1,
  'lib/features/ai_assistant/widgets/chat/chat_input_bar.dart': 2,
  'lib/features/ai_assistant/widgets/chat/chat_sessions_menu.dart': 3,
};

/// Quanti dialoghi nudi ha ciascun file in [sources] (percorso → testo),
/// senza contare i commenti.
Map<String, int> countBare(Map<String, String> sources) {
  final out = <String, int>{};
  for (final MapEntry(key: path, value: source) in sources.entries) {
    var n = 0;
    for (final line in source.split('\n')) {
      if (line.trimLeft().startsWith('//')) continue;
      n += _bare.allMatches(line).length;
    }
    if (n > 0) out[path] = n;
  }
  return out;
}

/// Che cosa non va rispetto a [allowed]: un file con più dialoghi nudi del suo
/// conto, uno nuovo, o un conto che non torna più (da aggiornare).
List<String> violations(
  Map<String, int> found, {
  Map<String, int> allowed = allowedBareDialogs,
}) {
  final problems = <String>[];
  for (final MapEntry(key: path, value: n) in found.entries) {
    final ok = allowed[path];
    if (ok == null) {
      problems.add(
        '$path: $n dialogo/i nudo/i, non nel conto. Usa il guscio '
        '(core/widgets/dialogs/).',
      );
    } else if (n != ok) {
      problems.add('$path: il conto dice $ok, ne trovo $n (aggiorna la voce).');
    }
  }
  for (final path in allowed.keys) {
    if (!found.containsKey(path)) {
      problems.add('$path: non ha più dialoghi nudi, togli la sua voce.');
    }
  }
  return problems;
}

Map<String, String> _sources() => {
  for (final root in _roots)
    for (final f
        in Directory(root)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')))
      f.path.replaceAll(r'\', '/'): f.readAsStringSync(),
};

void main() {
  test('the project area has no bare dialog beyond the counted list', () {
    expect(violations(countBare(_sources())), isEmpty);
  });

  test('a bare dialog added to a counted file is caught', () {
    final sources = _sources();
    const path = 'lib/features/dashboard/widgets/hud/dashboard_shortcuts.dart';
    sources[path] = '${sources[path]}\nvoid x() => AlertDialog();\n';
    expect(violations(countBare(sources)), hasLength(1));
  });

  test('a new file with a bare dialog is caught', () {
    final sources = _sources()
      ..['lib/features/dashboard/nuovo.dart'] = 'Widget w() => Dialog();';
    final problems = violations(countBare(sources));
    expect(problems.single, contains('nuovo.dart'));
  });

  test('a count that went down must be written down too', () {
    final found = countBare(_sources())
      ..['lib/features/dashboard/widgets/hud/dashboard_shortcuts.dart'] = 0;
    final problems = violations(
      found
        ..remove('lib/features/dashboard/widgets/hud/dashboard_shortcuts.dart'),
    );
    expect(problems.single, contains('togli la sua voce'));
  });

  test('the shared shell is in core and is the one the room uses', () {
    final shell = File('lib/core/widgets/dialogs/room_dialog.dart');
    expect(shell.existsSync(), isTrue);
    expect(
      File(
        'lib/features/workspace3d/widgets/room_dialog.dart',
      ).readAsStringSync(),
      contains("core/widgets/dialogs/room_dialog.dart"),
    );
  });
}
