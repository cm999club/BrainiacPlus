// La guardia dei dialoghi della stanza (piano 2026-11-13, task 1): fuori
// da `widgets/room_dialog.dart` nessun file di `lib/features/workspace3d/`
// apre un dialogo, un foglio o un menu a modo suo. Le eccezioni hanno un
// motivo e un conto esatto: l'elenco si accorcia a ogni task che migra, e
// una voce che non trova più niente (o ne trova di più) fa fallire.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Un'eccezione: le righe che [pattern] riconosce fra quelle colpite, e
/// quante devono essere.
typedef Allowance = ({String pattern, int count});

const _shell = 'lib/core/widgets/dialogs/room_dialog.dart';

/// I modi di aprire qualcosa sopra la stanza senza il guscio: le funzioni
/// che aprono (anche passate per nome, `final open = showDialog;`), le
/// rotte dei dialoghi e dei menu, e i widget che sono già un dialogo o un
/// menu a comparsa.
final _forbidden = <RegExp>[
  RegExp(
    r'\bshow(Dialog|AdaptiveDialog|GeneralDialog|CupertinoDialog|'
    r'CupertinoModalPopup|ModalBottomSheet|BottomSheet|Menu|DatePicker|'
    r'DateRangePicker|TimePicker|AboutDialog|LicensePage|Search)\b',
  ),
  RegExp(r'\b(Raw)?DialogRoute\b'),
  RegExp(r'\b(Cupertino)?(Modal)?PopupRoute\b'),
  RegExp(r'\bModalBottomSheetRoute\b'),
  RegExp(r'\bCupertinoDialogRoute\b'),
  RegExp(r'\bPopupMenu(Button|Item|Entry|Divider)\b'),
  RegExp(
    r'\b(MenuAnchor|SubmenuButton|MenuItemButton|DropdownMenu|'
    r'DropdownButton|DropdownButtonFormField)\b',
  ),
  RegExp(
    r'\b(AlertDialog|SimpleDialog|Dialog|CupertinoAlertDialog|'
    r'CupertinoActionSheet)\b',
  ),
  RegExp(r'showRunDetailSheet\('),
  RegExp(r'FilePicker\.platform'),
];

/// Ogni sito di oggi, col motivo. Si accorcia: il task che migra toglie
/// la sua voce.
const allowedDialogSites = <String, Map<String, Allowance>>{
  'lib/features/workspace3d/widgets/agent_card.dart': {
    'foglio condiviso con l\'app, vestito per la stanza con '
        '`background`/`showClose`': (
      pattern: r'showRunDetailSheet\(',
      count: 1,
    ),
  },
  'lib/features/workspace3d/screens/workspace3d_screen.dart': {
    'selettore di file GTK: non si veste, porta dialogTitle': (
      pattern: r'FilePicker\.platform',
      count: 4,
    ),
  },
};

/// [source] senza commenti, con le righe al loro posto.
String _withoutComments(String source) {
  final noBlocks = source.replaceAllMapped(
    RegExp(r'/\*[\s\S]*?\*/'),
    (m) => '\n' * '\n'.allMatches(m[0]!).length,
  );
  return noBlocks
      .split('\n')
      .map((l) => l.replaceFirst(RegExp(r'//.*$'), ''))
      .join('\n');
}

/// Che cosa non va in [sources] (percorso → testo) rispetto ad [allowed]:
/// un sito senza eccezione, o un'eccezione che ne trova un numero diverso
/// dal suo conto (anche zero: niente eccezioni morte).
List<String> dialogGuardViolations(
  Map<String, String> sources, {
  Map<String, Map<String, Allowance>> allowed = allowedDialogSites,
}) {
  final problems = <String>[];
  final seen = <String, Map<String, int>>{};
  for (final MapEntry(key: path, value: source) in sources.entries) {
    if (path == _shell) continue;
    final rules = allowed[path] ?? const {};
    final lines = _withoutComments(source).split('\n');
    for (final (i, line) in lines.indexed) {
      for (final bad in _forbidden) {
        for (final _ in bad.allMatches(line)) {
          final reason = rules.entries
              .where((r) => RegExp(r.value.pattern).hasMatch(line))
              .map((r) => r.key)
              .firstOrNull;
          if (reason == null) {
            problems.add(
              '$path:${i + 1}: «${line.trim()}» apre qualcosa senza il '
              'guscio (usa room_dialog.dart)',
            );
          } else {
            (seen[path] ??= {})[reason] = (seen[path]?[reason] ?? 0) + 1;
          }
        }
      }
    }
  }
  for (final MapEntry(key: path, value: rules) in allowed.entries) {
    for (final MapEntry(key: reason, value: rule) in rules.entries) {
      final found = seen[path]?[reason] ?? 0;
      if (found != rule.count) {
        problems.add(
          '$path: «$reason» ne aspetta ${rule.count}, ne trova $found '
          '(togli o aggiorna la voce)',
        );
      }
    }
  }
  return problems;
}

Map<String, String> _featureSources() => {
  for (final f
      in Directory('lib/features/workspace3d')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
    f.path.replaceAll(r'\', '/'): f.readAsStringSync(),
};

void main() {
  test('fuori dal guscio, solo le eccezioni elencate e col loro conto', () {
    final sources = _featureSources();
    expect(File(_shell).existsSync(), isTrue);
    expect(dialogGuardViolations(sources), isEmpty);
  });

  test('un showDialog in più si trova', () {
    final sources = _featureSources();
    const path = 'lib/features/workspace3d/widgets/edit_bar.dart';
    sources[path] =
        '${sources[path]}\n'
        'void extra(dynamic c) => showDialog(context: c, builder: (_) => '
        'null);\n';
    final problems = dialogGuardViolations(sources);
    expect(problems, hasLength(1));
    expect(problems.single, contains(path));
  });

  test('un sito in più dentro un\'eccezione fa saltare il conto', () {
    final sources = _featureSources();
    const path = 'lib/features/workspace3d/widgets/agent_card.dart';
    sources[path] =
        '${sources[path]}\n'
        'Future<void> other(dynamic c) => showRunDetailSheet(c, null);\n';
    final problems = dialogGuardViolations(sources);
    expect(problems.single, contains('ne aspetta 1, ne trova 2'));
  });

  test('un\'eccezione che non trova più niente fa fallire', () {
    final sources = _featureSources();
    const path = 'lib/features/workspace3d/screens/workspace3d_screen.dart';
    sources[path] = sources[path]!.replaceAll(
      'FilePicker.platform',
      'filePickerFake',
    );
    final problems = dialogGuardViolations(sources);
    expect(problems.single, contains('ne trova 0'));
  });

  test('alla fine restano solo i selettori di file e il foglio della run', () {
    expect(allowedDialogSites.keys, {
      'lib/features/workspace3d/widgets/agent_card.dart',
      'lib/features/workspace3d/screens/workspace3d_screen.dart',
    });
    expect(
      [
        for (final rules in allowedDialogSites.values) ...rules.values,
      ].map((r) => r.pattern).toSet(),
      {r'showRunDetailSheet\(', r'FilePicker\.platform'},
    );
  });

  test('ogni selettore di file della stanza ha il suo titolo', () {
    final source = _withoutComments(
      File(
        'lib/features/workspace3d/screens/workspace3d_screen.dart',
      ).readAsStringSync(),
    );
    final calls = RegExp(r'FilePicker\.platform\.\w+\(').allMatches(source);
    expect(calls, hasLength(4));
    for (final call in calls) {
      final args = source.substring(call.end, source.indexOf(');', call.end));
      expect(args, contains('dialogTitle:'), reason: call[0]);
    }
  });

  test('gli altri modi di aprire un dialogo o un menu si trovano anche '
      'loro', () {
    final sources = _featureSources();
    const path = 'lib/features/workspace3d/widgets/edit_bar.dart';
    for (final extra in const [
      'void a(dynamic c) => showAdaptiveDialog(context: c, builder: b);',
      'final x = AlertDialog.adaptive();',
      'void b(dynamic c) => showCupertinoDialog(context: c, builder: b);',
      'void d(dynamic c) => showCupertinoModalPopup(context: c, builder: b);',
      'void e(dynamic n) => n.push(DialogRoute(context: c, builder: b));',
      'void f(dynamic n) => n.push(RawDialogRoute(pageBuilder: p));',
      'final g = MenuAnchor(menuChildren: const []);',
      'final h = DropdownMenu<int>(dropdownMenuEntries: const []);',
      'final open = showDialog;',
      'final i = Dialog.fullscreen(child: x);',
      'void j(dynamic c) => showModalBottomSheet(context: c, builder: b);',
    ]) {
      final copy = {...sources, path: '${sources[path]}\n$extra\n'};
      expect(dialogGuardViolations(copy), isNotEmpty, reason: extra);
    }
    // Il guscio e i suoi nomi non contano: RoomMenuAnchor, RoomDialog,
    // showRoomDialog.
    expect(
      dialogGuardViolations({
        path:
            'final a = RoomMenuAnchor(child: x); final b = RoomDialog(); '
            'void c(dynamic x) => showRoomDialog(x, builder: b);',
      }, allowed: const {}),
      isEmpty,
    );
  });

  test('i commenti non contano, il guscio sì è libero', () {
    final problems = dialogGuardViolations({
      'lib/features/workspace3d/widgets/x.dart':
          '// showDialog(context: c)\n/* PopupMenuButton<int> */\n',
      _shell: 'showDialog(context: c); Dialog(child: x);',
    }, allowed: const {});
    expect(problems, isEmpty);
  });
}
