// La mappa dei documenti e il controllo delle guide del codice.
//
//   dart run tool/docs_map.dart            # controlla e basta (uscita 1 se qualcosa non torna)
//   dart run tool/docs_map.dart --write    # riscrive il catalogo in docs/MAPPA.md
//   dart run tool/docs_map.dart --report   # in più elenca i riferimenti rotti di ogni .md
//
// Quattro controlli:
//   1. il catalogo fra i marcatori di `docs/MAPPA.md` è quello che uscirebbe
//      adesso (ogni .md del repository c'è, nessuno in più);
//   2. ogni guida del codice (un README.md che comincia con «# Guida:») nomina
//      fra apici inversi ogni file sorgente della sua cartella: un file nuovo
//      senza la sua riga fa fallire il controllo;
//   3. ogni percorso fra apici inversi nelle guide e nella mappa esiste;
//   4. le istruzioni per Claude: `.claude/CLAUDE.md` sta sotto le 200 righe,
//      ogni regola di `.claude/rules/` è nella sua «Mappa» e ogni glob di
//      `paths:` trova almeno un file (una cartella rinominata, altrimenti,
//      spegnerebbe la regola in silenzio).
//
// Dart puro, solo `dart:io`; si lancia dalla radice del repository.
// Quando lanciarlo: `docs/GUIDE_DEL_CODICE.md`.

import 'dart:io';

const _mapPath = 'docs/MAPPA.md';
const _instructions = '.claude/CLAUDE.md';
const _rulesDir = '.claude/rules/';

/// Oltre, il file costa contesto a ogni sessione e viene seguito peggio
/// (https://code.claude.com/docs/en/memory).
const _maxInstructionLines = 200;
const _begin =
    '<!-- BEGIN catalogo: generato da tool/docs_map.dart, non modificare a mano -->';
const _end = '<!-- END catalogo -->';

/// Cartelle che non si guardano mai.
const _skipDirs = {
  '.git',
  '.dart_tool',
  'build',
  'node_modules',
  '.idea',
  '.gradle',
  'Pods',
  '.build',
};

/// Radici dei percorsi che il controllo 3 sa verificare.
const _roots = [
  'lib/',
  'test/',
  'tool/',
  'docs/',
  'gateway/',
  'scripts/',
  'linux/',
  'mobile/',
  'relay/',
  'android/',
  'macos/',
  'assets/',
  '.claude/',
  '.github/',
];

/// Le aree in cui si raggruppano spec e piani, provate in ordine sul nome del
/// file: la prima che combacia vince.
const _areas = <(String, List<String>)>[
  ('Workspace V.3D', ['workspace']),
  (
    'Telefoni e collegamento',
    ['device', 'phone', 'mobile', 'vox', 'mic', 'store-testing'],
  ),
  (
    'Gateway, MCP e sicurezza',
    ['gateway', 'go-', 'mcp', 'sandbox', 'app-control', 'github', 'env-'],
  ),
  (
    'Browser e web',
    ['browser', 'webview', 'chrome', 'seo', 'local-services', 'whatsapp'],
  ),
  (
    'Grafi e osservabilità',
    [
      'graph',
      'observability',
      'telemetry',
      'prometheus',
      'otlp',
      'cost-ledger',
    ],
  ),
  ('Automazioni', ['automation']),
  (
    'Motori AI e modelli',
    [
      'engine',
      'model',
      'qwen',
      'ds4',
      'cloud',
      'heretic',
      'lophius',
      'image',
      'native-tool',
      'ai-settings',
      'routing',
      'unsloth',
    ],
  ),
  (
    'Impostazioni e finestra',
    ['settings', 'title-bar', 'tray', 'onboarding', 'flutter-3'],
  ),
  (
    'Chat, agente e thread',
    [
      'chat',
      'agent',
      'thread',
      'artifact',
      'skill',
      'craft',
      'research',
      'memory',
      'remember',
      'team',
      'rules',
      'jarvis',
      'ide-editor',
      'voice',
      'blender',
    ],
  ),
  (
    'Progetti e plancia',
    [
      'project',
      'dashboard',
      'board',
      'machine',
      'kit',
      'brand',
      'wizard',
      'polyglot',
      'shell',
      'emulator',
      'history',
    ],
  ),
];

void main(List<String> args) {
  if (!File('pubspec.yaml').existsSync() ||
      !Directory('gateway').existsSync()) {
    stderr.writeln('Lancia dalla radice del repository BrainiacPlus.');
    exit(2);
  }
  final write = args.contains('--write');
  final report = args.contains('--report');

  final mdFiles = _walk('.').where((p) => p.endsWith('.md')).toList()..sort();
  final problems = <String>[];

  // 1. Il catalogo.
  final catalogue = _catalogue(mdFiles);
  final mapFile = File(_mapPath);
  final current = mapFile.existsSync() ? mapFile.readAsStringSync() : '';
  final a = current.indexOf(_begin);
  final b = current.indexOf(_end);
  if (a < 0 || b < a) {
    problems.add('$_mapPath: mancano i marcatori del catalogo');
  } else {
    final fresh =
        '${current.substring(0, a + _begin.length)}\n\n$catalogue\n${current.substring(b)}';
    if (fresh != current) {
      if (write) {
        mapFile.writeAsStringSync(fresh);
        stdout.writeln('$_mapPath riscritto.');
      } else {
        problems.add(
          '$_mapPath non è aggiornato: dart run tool/docs_map.dart --write',
        );
      }
    }
  }

  // 2 e 3. Le guide.
  final guides = mdFiles.where(_isGuide).toList();
  for (final guide in guides) {
    final text = File(guide).readAsStringSync();
    final dir = _dirOf(guide);
    final named = _codeSpans(text).toSet();
    final namedBase = named.map(_baseName).toSet();
    for (final src in _walk(dir).where(_isSource)) {
      final rel = src.substring(dir.length + 1);
      if (!named.contains(rel) && !namedBase.contains(_baseName(rel))) {
        problems.add('$guide: non nomina `$rel`');
      }
    }
    for (final p in _brokenPaths(text, dir)) {
      problems.add('$guide: percorso che non esiste: `$p`');
    }
  }
  for (final p in _brokenPaths(File(_mapPath).readAsStringSync(), 'docs')) {
    problems.add('$_mapPath: percorso che non esiste: `$p`');
  }

  // 4. Le istruzioni per Claude.
  problems.addAll(_instructionProblems(mdFiles));

  if (report) {
    stdout.writeln('Riferimenti rotti per documento (storici compresi):');
    for (final md in mdFiles) {
      final broken = _brokenPaths(
        File(md).readAsStringSync(),
        _dirOf(md),
        relative: _isGuide(md),
      );
      if (broken.isNotEmpty) stdout.writeln('  $md: ${broken.join(', ')}');
    }
  }

  stdout.writeln(
    '${mdFiles.length} documenti, ${guides.length} guide del codice.',
  );
  if (problems.isEmpty) {
    stdout.writeln('Tutto in ordine.');
    return;
  }
  for (final p in problems) {
    stderr.writeln('✗ $p');
  }
  exit(1);
}

/// Cosa non torna in `.claude/CLAUDE.md` e nelle regole per area.
List<String> _instructionProblems(List<String> md) {
  final problems = <String>[];
  final core = File(_instructions).readAsStringSync();
  final lines = '\n'.allMatches(core).length;
  if (lines > _maxInstructionLines) {
    problems.add(
      '$_instructions: $lines righe, il massimo è $_maxInstructionLines; '
      'sposta in $_rulesDir ciò che vale per una sola area',
    );
  }
  final rules = md.where((p) => p.startsWith(_rulesDir)).toList();
  final listed = RegExp(
    r'\| `([\w-]+\.md)` \|',
  ).allMatches(core).map((m) => m.group(1)!).toSet();
  for (final name in listed) {
    if (!rules.contains('$_rulesDir$name')) {
      problems.add('$_instructions: la regola `$name` non esiste');
    }
  }
  final files = _walk('.').toList();
  for (final rule in rules) {
    if (!listed.contains(_baseName(rule))) {
      problems.add('$rule: manca nella «Mappa» di $_instructions');
    }
    final text = File(rule).readAsStringSync();
    final front = RegExp(r'^---\npaths:\n((?:  - ".+"\n)+)---\n');
    final globs = front.firstMatch(text)?.group(1);
    if (globs == null) {
      problems.add('$rule: manca `paths:`, si caricherebbe in ogni sessione');
      continue;
    }
    for (final m in RegExp(r'- "(.+)"').allMatches(globs)) {
      final glob = m.group(1)!;
      for (final one in _expandBraces(glob)) {
        final re = _globRegExp(one);
        if (!files.any(re.hasMatch)) {
          problems.add('$rule: `$one` non trova nessun file');
        }
      }
    }
  }
  for (final p in [_instructions, ...rules]) {
    for (final broken in _brokenPaths(
      File(p).readAsStringSync(),
      '.claude',
      relative: false,
    )) {
      problems.add('$p: percorso che non esiste: `$broken`');
    }
  }
  return problems;
}

/// `a/{b,c}.dart` → `a/b.dart`, `a/c.dart`.
Iterable<String> _expandBraces(String glob) sync* {
  final m = RegExp(r'\{([^{}]*)\}').firstMatch(glob);
  if (m == null) {
    yield glob;
    return;
  }
  for (final option in m.group(1)!.split(',')) {
    yield* _expandBraces(glob.replaceRange(m.start, m.end, option));
  }
}

/// `**/` = quante cartelle si vuole, `**` = tutto, `*` = dentro un nome.
RegExp _globRegExp(String glob) {
  final body = glob.splitMapJoin(
    RegExp(r'\*\*/|\*\*|\*'),
    onMatch: (m) => switch (m[0]) {
      '**/' => '(?:.*/)?',
      '**' => '.*',
      _ => '[^/]*',
    },
    onNonMatch: RegExp.escape,
  );
  return RegExp('^$body\$');
}

/// Tutti i file sotto [dir], percorsi relativi alla radice, senza `./`.
Iterable<String> _walk(String dir) sync* {
  final entries = Directory(dir).listSync(followLinks: false)
    ..sort((x, y) => x.path.compareTo(y.path));
  for (final e in entries) {
    final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final path = e.path.startsWith('./') ? e.path.substring(2) : e.path;
    if (e is Directory) {
      if (_skipDirs.contains(name) || name == 'ephemeral') continue;
      yield* _walk(path);
    } else if (e is File) {
      yield path;
    }
  }
}

bool _isGuide(String md) {
  if (!md.endsWith('README.md')) return false;
  final lines = File(md).readAsLinesSync();
  return lines.isNotEmpty && lines.first.startsWith('# Guida:');
}

/// Un file che una guida deve nominare: sorgenti Dart e Go (test Go
/// compresi, stanno accanto al codice) e le fixture del contratto.
bool _isSource(String p) {
  if (p.endsWith('.g.dart') || p.endsWith('.freezed.dart')) return false;
  if (p.endsWith('.dart') || p.endsWith('.go')) return true;
  return p.contains('/contract/') && p.endsWith('.json');
}

String _dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '.' : path.substring(0, i);
}

String _baseName(String path) => path.substring(path.lastIndexOf('/') + 1);

final _span = RegExp(r'`([^`\n]+)`');

Iterable<String> _codeSpans(String text) sync* {
  for (final m in _span.allMatches(text)) {
    yield m.group(1)!.trim();
  }
}

/// I percorsi fra apici inversi che non esistono: quelli che partono da una
/// radice nota si cercano dalla radice del repository (o dalla cartella del
/// documento); con [relative] anche quelli con una barra e un'estensione nota,
/// dalla cartella del documento. Solo le guide li scrivono così di sicuro: negli
/// altri documenti un percorso relativo può partire da una cartella qualsiasi.
List<String> _brokenPaths(String text, String dir, {bool relative = true}) {
  final broken = <String>{};
  final relExt = RegExp(r'\.(dart|go|md|json|sh|ts|yaml)$');
  for (final span in _codeSpans(text)) {
    if (span.contains(' ') ||
        RegExp(r'[<>*{}$|]').hasMatch(span) ||
        span.contains('…')) {
      continue;
    }
    final path = span
        .replaceAll(RegExp(r':[0-9][0-9,:-]*$'), '')
        .replaceAll(RegExp(r'/+$'), '');
    final fromRoot = _roots.any(span.startsWith);
    if (fromRoot) {
      if (!_exists(path) && !_exists('$dir/$path')) broken.add(span);
    } else if (relative &&
        !span.contains(':') &&
        span.contains('/') &&
        relExt.hasMatch(span) &&
        !span.startsWith('~') &&
        !span.startsWith('/')) {
      if (!_exists('$dir/$path') && !_exists(path)) broken.add(span);
    }
  }
  return broken.toList()..sort();
}

bool _exists(String p) =>
    FileSystemEntity.typeSync(p, followLinks: false) !=
    FileSystemEntityType.notFound;

String _titleOf(String md) {
  for (final line in File(md).readAsLinesSync()) {
    if (line.startsWith('# ')) {
      return line.substring(2).trim().replaceAll('|', '\\|');
    }
  }
  return '—';
}

/// Link relativo da `docs/` a [path].
String _link(String path) =>
    path.startsWith('docs/') ? path.substring(5) : '../$path';

String _row(String path) => '| [`$path`](${_link(path)}) | ${_titleOf(path)} |';

String _catalogue(List<String> md) {
  final cited =
      File(_instructions).readAsStringSync() +
      md
          .where((p) => p.startsWith(_rulesDir))
          .map((p) => File(p).readAsStringSync())
          .join() +
      File('docs/README.md').readAsStringSync();
  bool isCited(String p) {
    final stem = RegExp.escape(_baseName(p).replaceAll('.md', ''));
    return RegExp('$stem(?![\\w-])').hasMatch(cited);
  }

  final out = StringBuffer();
  void table(String title, Iterable<String> rows, {String? note}) {
    final list = rows.toList();
    if (list.isEmpty) return;
    out.writeln('### $title (${list.length})\n');
    if (note != null) out.writeln('$note\n');
    out.writeln('| Documento | Titolo |\n|---|---|');
    for (final p in list) {
      out.writeln(_row(p));
    }
    out.writeln();
  }

  final taken = <String>{};
  Iterable<String> pick(bool Function(String) test) {
    final r = md.where((p) => !taken.contains(p) && test(p)).toList();
    taken.addAll(r);
    return r;
  }

  out.writeln('## Catalogo (${md.length} documenti)\n');
  table(
    'Istruzioni e indici',
    pick(
      (p) =>
          !p.contains('/') ||
          p == _instructions ||
          p == 'docs/README.md' ||
          p == _mapPath ||
          p == 'docs/GUIDE_DEL_CODICE.md',
    ),
  );
  table(
    'Regole per area',
    pick((p) => p.startsWith(_rulesDir)),
    note:
        'Claude Code le carica quando legge un file della loro area; le elenca la «Mappa» di `.claude/CLAUDE.md`.',
  );
  table(
    'Guide del codice',
    pick(_isGuide),
    note:
        'Una per cartella, con la riga di ogni file: vedi [GUIDE_DEL_CODICE.md](GUIDE_DEL_CODICE.md).',
  );
  table(
    'Agenti di dominio e reparti (`.github/`)',
    pick((p) => p.startsWith('.github/')),
    note:
        'Le istruzioni dei domain agent e l\'organigramma dei reparti; `UpdateRecords/` è la loro storia.',
  );
  table(
    'Altri README di cartella',
    pick(
      (p) =>
          p.endsWith('/README.md') &&
          !p.startsWith('docs/superpowers/') &&
          !p.startsWith('test/fixtures/'),
    ),
  );
  table(
    'Documentazione d\'uso e architettura',
    pick(
      (p) =>
          p.startsWith('docs/') &&
          !p.startsWith('docs/superpowers/') &&
          !p.startsWith('docs/dev-loop/nightly/'),
    ),
  );

  for (final kind in ['specs', 'plans']) {
    final all = pick((p) => p.startsWith('docs/superpowers/$kind/')).toList();
    out.writeln(
      '## ${kind == 'specs' ? 'Spec (design)' : 'Piani'} per area (${all.length})\n',
    );
    out.writeln(
      '● = citato in `.claude/` o in `docs/README.md` (riferimento vivo); '
      'senza pallino = storico: dice perché il codice è così, non com\'è oggi.\n',
    );
    final byArea = <String, List<String>>{};
    for (final p in all) {
      final name = _baseName(p);
      final area = _areas
          .firstWhere(
            (a) => a.$2.any(name.contains),
            orElse: () => ('Altro', const []),
          )
          .$1;
      byArea.putIfAbsent(area, () => []).add(p);
    }
    for (final area in [..._areas.map((a) => a.$1), 'Altro']) {
      final list = byArea[area];
      if (list == null) continue;
      out.writeln('### $area (${list.length})\n');
      out.writeln('| | Data | Documento | Titolo |\n|---|---|---|---|');
      for (final p in list) {
        final name = _baseName(p);
        final date = name.length >= 10 ? name.substring(0, 10) : '';
        out.writeln(
          '| ${isCited(p) ? '●' : ''} | $date | [`${name.substring(date.isEmpty ? 0 : 11)}`](${_link(p)}) | ${_titleOf(p)} |',
        );
      }
      out.writeln();
    }
  }

  out.writeln('## Archivio e materiali\n');
  table(
    'Report notturni del dev-loop',
    pick((p) => p.startsWith('docs/dev-loop/nightly/')),
  );
  table(
    'Fixture dei test',
    pick((p) => p.startsWith('test/fixtures/')),
    note: 'Non sono documentazione: sono dati che i test leggono.',
  );
  table('Il resto', pick((_) => true));
  return out.toString().trimRight();
}
