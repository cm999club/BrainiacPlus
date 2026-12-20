// Misura a mano la lettura compatta dello strumento `browser` (spec
// 2026-11-21 lettura compatta, §9): quanti controlli e righe di testo vede il
// modello oggi (la lettura grezza tagliata) e col formato compatto, a parità
// di spazio. Fuori dal gate: le letture sono pagine web vere e non stanno nel
// repo.
//
//   dart run tool/browser_read_bench.dart <cartella> [--budgets=12000,5667]
//
// La cartella contiene letture salvate di Playwright MCP (`browser_snapshot`)
// e di Chrome DevTools MCP (`take_snapshot`), una per file:
// `playwright-<pagina>.txt` e `devtools-<pagina>.txt`. I tetti sono gli
// spazi di una `read` in tutto: 12.000 caratteri con Qwen, 5.667 con un
// contesto da 24.000 (AgenticRunner.soloResultRoom).
//
// Criterio della spec (O1): ogni pagina che non ci sta intera mostra almeno
// il doppio dei controlli di oggi. Esce con 1 se una riga non lo rispetta.
import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/core/browser/browser_backend.dart';
import 'package:brainiac_plus/core/browser/compact_page.dart';
import 'package:brainiac_plus/core/browser/snapshot_nodes.dart';

/// La cornice che lo strumento mette davanti a ogni lettura (`kBrowserFrame`
/// in `browser_tool.dart`, che non si importa qui perché porta Flutter).
const _frame = 95;

/// I controlli che si contano. `option` no: l'opzione di un menu a tendina
/// chiuso non è qualcosa da cliccare, e la lettura compatta la nasconde.
const _controls = {
  'link',
  'button',
  'textbox',
  'searchbox',
  'combobox',
  'checkbox',
  'radio',
  'menuitem',
  'menuitemcheckbox',
  'menuitemradio',
  'tab',
  'switch',
  'slider',
  'spinbutton',
  'treeitem',
  'listbox',
  'gridcell',
  'DisclosureTriangle',
  'DateTime',
  'Date',
  'InputTime',
  'ColorWell',
};

// Anche le righe che Playwright mette fra apici (`- 'link "A: b" [ref=e1]'`).
final _pwControl = RegExp(r"^\s*- '?([A-Za-z][\w-]*)\b.*\[ref=\w+\]");
final _dtControl = RegExp(r'^\s*uid=\S+\s+([A-Za-z][\w-]*)');

void main(List<String> args) {
  final dir = args.where((a) => !a.startsWith('--')).firstOrNull;
  if (dir == null) {
    stderr.writeln(
      'uso: dart run tool/browser_read_bench.dart <cartella> '
      '[--budgets=12000,5667]',
    );
    exit(64);
  }
  final budgetArg = args
      .where((a) => a.startsWith('--budgets='))
      .map((a) => a.substring('--budgets='.length))
      .firstOrNull;
  final budgets = (budgetArg ?? '12000,5667')
      .split(',')
      .map(int.parse)
      .toList();

  final files =
      Directory(dir)
          .listSync()
          .whereType<File>()
          .where(
            (f) => RegExp(
              r'(^|/)(playwright|devtools)-[a-z0-9]+\.txt$',
            ).hasMatch(f.path),
          )
          .where((f) => !f.path.endsWith('-stderr.txt'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  if (files.isEmpty) {
    stderr.writeln('nessuna lettura in $dir');
    exit(66);
  }

  var checked = 0, below = 0;
  for (final engine in ['playwright', 'devtools']) {
    final backend = engine == 'devtools'
        ? kBrowserBackendChromeDevtools
        : kBrowserBackendPlaywright;
    stdout.writeln('\n$engine — controlli (+ righe di testo), oggi → compatto');
    stdout.writeln(
      'pagina'.padRight(12) + budgets.map((b) => '| a $b'.padRight(30)).join(),
    );
    for (final f in files.where((f) => f.path.contains('/$engine-'))) {
      final name = f.uri.pathSegments.last
          .replaceFirst('$engine-', '')
          .replaceFirst('.txt', '');
      final raw = f.readAsStringSync();
      final refs = {
        for (final n in parseSnapshotNodes(raw, backend))
          if (n.ref != null) n.ref,
      };
      final cells = <String>[];
      for (final b in budgets) {
        final today = _todayControls(raw, engine, b);
        final page = compactPage(raw, backend, maxChars: b - _frame);
        final lines = page.split('\n').skip(2).toList();
        // Una riga con un ref è un controllo, salvo un'opzione di un menu
        // aperto: non si conta, come oggi non si contano le opzioni.
        final controls = lines
            .where(
              (l) =>
                  refs.contains(l.split(' ').first) &&
                  l.split(' ').elementAtOrNull(1) != 'option',
            )
            .length;
        final texts = lines.where((l) => l.startsWith(kTextMark)).length;
        final cut = page.contains('[… pagina tagliata');
        var mark = '';
        if (cut) {
          checked++;
          if (controls < 2 * today) {
            below++;
            mark = ' SOTTO';
          }
        }
        cells.add('| $today → $controls (+$texts)$mark'.padRight(30));
      }
      stdout.writeln(name.padRight(12) + cells.join());
    }
  }
  stdout.writeln(
    '\ncriterio O1 (≥ 2× oggi dove la pagina non ci sta): '
    '${checked - below}/$checked',
  );
  if (below > 0) exit(1);
}

/// I controlli che il modello vede oggi: le righe con un ref e un ruolo di
/// controllo nei primi [budget] caratteri della lettura grezza, meno la
/// cornice.
int _todayControls(String raw, String engine, int budget) {
  final head = raw.substring(0, math.min(raw.length, budget - _frame));
  var n = 0;
  for (final line in head.split('\n')) {
    final role = (engine == 'devtools' ? _dtControl : _pwControl)
        .firstMatch(line)
        ?.group(1);
    if (role != null && _controls.contains(role)) n++;
  }
  return n;
}
