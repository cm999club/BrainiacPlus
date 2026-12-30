import '../models/agent_tool_call.dart';

/// Che cosa ha detto una `verify`, in quattro casi. Prima esistevano solo
/// «ok» e «non ok»: «nessun controllo automatico» contava come verde, e una
/// verifica andata in timeout sembrava un errore nel codice.
enum VerifyKind {
  /// Il toolchain ha girato e non ha trovato errori.
  passed,

  /// Il toolchain ha girato e ha trovato errori nel codice.
  failed,

  /// Per questo tipo di progetto non esiste un controllo automatico: il
  /// lavoro resta non verificato, e va detto.
  noGate,

  /// La verifica non è riuscita a girare (nessun progetto riconosciuto,
  /// timeout, comando bloccato): il codice non c'entra.
  couldNotRun,
}

/// Il primo errore di una verifica rossa: dove e cosa.
class VerifyError {
  final String file;
  final int line;
  final String message;
  const VerifyError(this.file, this.line, this.message);
}

/// I fatti di una `verify`, letti dal suo output.
class VerifyFact {
  final VerifyKind kind;

  /// Identità degli errori, senza numeri di riga: due verifiche con la
  /// stessa firma falliscono per le stesse ragioni anche se il codice si è
  /// spostato. Vuota quando non c'è niente da confrontare.
  final String signature;
  final int errorCount;

  /// Fino a cinque righe d'errore, così come le ha scritte il toolchain.
  final List<String> errorLines;
  final VerifyError? first;

  /// Il toolchain nominato dall'output («VERIFY (Assembly): …»), se c'è.
  final String? toolchain;

  const VerifyFact({
    required this.kind,
    this.signature = '',
    this.errorCount = 0,
    this.errorLines = const [],
    this.first,
    this.toolchain,
  });

  bool get isRed => kind == VerifyKind.failed || kind == VerifyKind.couldNotRun;
}

/// Le frasi con cui l'esecutore dice che la verifica non ha girato. Una
/// lista fissa, accanto alle frasi che le producono: leggere il testo è
/// fragile, quindi si fa in un posto solo.
/// Precise, non generiche: un test che stampa «timed out» è un errore nel
/// codice, non una verifica che non ha girato.
const _couldNotRunMarkers = [
  'verify: no recognizable project',
  'verify timed out after',
  '): timed out.',
  'verify: blocked a command',
  '): failed to run:',
  'verify failed:',
];

/// Gli inizi con cui l'esecutore risponde a una `verify` che non è mai
/// partita: il perimetro della run l'ha rifiutata («Rifiutato dal perimetro
/// della run: Questo agente non ha lo strumento «verify»…»,
/// `AgentToolExecutor.execute`) o lo strumento ha lanciato («tool crashed:
/// …»). Sono prefissi, non frasi cercate nel testo: un test che stampa
/// «tool crashed:» è un errore nel codice. Senza, finivano tra le rosse, e
/// «verifica di nuovo» chiedeva una cosa che non poteva mai girare.
const _neverRanPrefixes = ['Rifiutato dal perimetro', 'tool crashed:'];

/// `error • messaggio • file:riga:col • codice` (flutter analyze), e la
/// forma corta `error • file:riga:col • messaggio` dei test.
final _analyzerLine = RegExp(r'^\s*error • (.*)$');
final _location = RegExp(r'(\S+\.[A-Za-z0-9]+):(\d+)(?::(\d+))?');

/// `file:riga[:col]: messaggio` — gcc, go, rustc, dart run, i compilatori.
final _compilerLine = RegExp(
  r'(?:^|\s)(\S+\.[A-Za-z0-9]+):(\d+)(?::\d+)?:\s+(.+)$',
);

/// `00:02 +3 -1: nome [E]` — la riga di avanzamento di `flutter test` per un
/// test fallito (`~N` per i saltati). Il nome è tutto ciò che sta tra i due
/// punti e il marcatore.
final testFailureLine = RegExp(r'^\d\d:\d\d \+\d+(?: ~\d+)? -\d+: (.+) \[E\]$');

/// `<percorso>.dart: <nome>` — con più file di test (o una cartella `test/`)
/// `flutter test` mette il file davanti al nome, sulla riga `[E]` come nel
/// blocco «Failing tests:». Il percorso è assoluto o senza spazi: un nome che
/// nomina un file («parses main.dart: the entry») non è un percorso.
final _pathPrefixedName = RegExp(
  r'^((?:/|[A-Za-z]:[\\/])\S.*?\.dart|\S+\.dart): (.+)$',
);

/// Il file e il nome di un test dalla riga `[E]`: [file] è null quando il
/// nome non ha il percorso davanti (un solo file di test).
({String? file, String name}) splitTestName(String captured) {
  final m = _pathPrefixedName.firstMatch(captured);
  if (m == null) return (file: null, name: captured);
  return (file: m.group(1), name: m.group(2)!);
}

/// La riga con cui il digest di una verify conta i test falliti che non
/// mostra (al più dieci): [classifyVerify] la rilegge, così `errorCount` è il
/// numero dei test falliti e non quello dei test mostrati.
String moreFailingTestsLine(int hidden) => '…and $hidden more failing tests';

final _moreFailingTests = RegExp(r'^…and (\d+) more failing tests$');

/// How the check of a creative project says that `exports/` is empty: the
/// closing line of the run reads it back.
const nothingDeliveredLine = 'exports/ has no finished file';

VerifyFact classifyVerify(ToolResult result) {
  final out = result.output;
  final toolchain = RegExp(r'VERIFY \(([^)]+)\)').firstMatch(out)?.group(1);
  if (out.startsWith('PLAN:') ||
      out.contains('no automated toolchain gate exists')) {
    return VerifyFact(kind: VerifyKind.noGate, toolchain: toolchain);
  }
  if (result.ok) {
    return VerifyFact(kind: VerifyKind.passed, toolchain: toolchain);
  }
  final lower = out.toLowerCase();
  if (_neverRanPrefixes.any(out.startsWith) ||
      _couldNotRunMarkers.any(lower.contains)) {
    return VerifyFact(
      kind: VerifyKind.couldNotRun,
      signature: _tailSignature(out),
      toolchain: toolchain,
    );
  }

  final lines = <String>[];
  final keys = <String>{};
  VerifyError? first;
  var count = 0;
  // Un test che non si carica (`loading …`) ha già i suoi errori di
  // compilazione, righe `file:riga: messaggio`: contarli due volte li
  // raddoppierebbe. Vale solo se niente altro spiega il fallimento.
  var located = false;
  final loadFailures = <(String, String?)>[];
  final testFiles = _failingTestFiles(out);
  var hidden = 0;
  final all = out.split('\n');
  for (var row = 0; row < all.length; row++) {
    final raw = all[row];
    final more = _moreFailingTests.firstMatch(raw.trim());
    if (more != null) {
      hidden += int.parse(more.group(1)!);
      continue;
    }
    final test = testFailureLine.firstMatch(raw.trimRight());
    if (test != null) {
      // Il file davanti al nome è il file; il nome resta quello corto, così
      // la firma e le righe non cambiano con il percorso.
      final (:file, :name) = splitTestName(test.group(1)!);
      final detail = _testDetail(all, row + 1);
      if (name.startsWith('loading ')) {
        loadFailures.add((name, detail));
        continue;
      }
      count++;
      keys.add('test|$name');
      lines.addAll(['$name [E]', ?detail]);
      first ??= VerifyError(file ?? testFiles[name] ?? '', 0, name);
      continue;
    }
    final analyzer = _analyzerLine.firstMatch(raw);
    if (analyzer != null) {
      final parts = analyzer.group(1)!.split(' • ');
      final locIndex = parts.indexWhere(
        (p) => _location.matchAsPrefix(p.trim()) != null,
      );
      final at = locIndex < 0
          ? null
          : _location.matchAsPrefix(parts[locIndex].trim());
      final file = at?.group(1) ?? '';
      final lineNo = int.tryParse(at?.group(2) ?? '') ?? 0;
      final message = [
        for (var i = 0; i < parts.length; i++)
          if (i != locIndex && !_isCode(parts, i)) parts[i],
      ].join(' • ');
      final code = parts.length > 2 && _isCode(parts, parts.length - 1)
          ? parts.last
          : _stripDigits(message);
      keys.add('$file|$code');
      lines.add(raw.trim());
      count++;
      located = true;
      first ??= VerifyError(file, lineNo, message);
      continue;
    }
    final compiler = _compilerLine.firstMatch(raw);
    if (compiler != null && !raw.toLowerCase().contains('warning')) {
      final file = compiler.group(1)!;
      final message = compiler.group(3)!.trim();
      keys.add('$file|${_stripDigits(message)}');
      lines.add(raw.trim());
      count++;
      located = true;
      first ??= VerifyError(file, int.parse(compiler.group(2)!), message);
    }
  }
  if (!located) {
    for (final (name, detail) in loadFailures) {
      count++;
      keys.add('test|$name');
      lines.addAll(['$name [E]', ?detail]);
      first ??= VerifyError(
        name.substring('loading '.length),
        0,
        detail ?? name,
      );
    }
  }
  if (hidden > 0) {
    // I test che il digest non mostra: contano come errori, e il loro
    // numero entra nella firma — averne sistemato uno è un passo avanti,
    // non gli stessi errori di prima.
    count += hidden;
    keys.add('more failing tests|$hidden');
  }
  return VerifyFact(
    kind: VerifyKind.failed,
    signature: keys.isEmpty
        ? _tailSignature(out)
        : (keys.toList()..sort()).join('\n'),
    errorCount: count,
    errorLines: lines.take(5).toList(),
    first: first,
    toolchain: toolchain,
  );
}

/// Il file di ogni test del blocco «Failing tests:» di `flutter test`
/// (`  <percorso>.dart: <nome>`), per nome: la riga `[E]` ha il nome, non il
/// file.
Map<String, String> _failingTestFiles(String out) {
  final files = <String, String>{};
  var inBlock = false;
  for (final raw in out.split('\n')) {
    final line = raw.trimRight();
    if (line == 'Failing tests:') {
      inBlock = true;
      continue;
    }
    if (!inBlock || line.trim().isEmpty) continue;
    if (!line.startsWith(' ')) break;
    final m = RegExp(r'^\s+(\S.*?\.dart): (.+)$').firstMatch(line);
    if (m != null) files.putIfAbsent(m.group(2)!, () => m.group(1)!);
  }
  return files;
}

/// La riga che dice perché un test è fallito: la prima `Expected:` del suo
/// blocco indentato, altrimenti la riga dopo «The following … was thrown»
/// (l'eccezione di un `testWidgets`: «Bad state: No element»), altrimenti la
/// prima riga del messaggio. Il blocco comincia sotto la riga `[E]` e finisce
/// alla prima riga non indentata. «Test failed. See exception logs above.» e
/// la descrizione del test non dicono perché: non sono mai il motivo.
String? _testDetail(List<String> all, int from) {
  String? firstLine;
  String? thrown;
  var afterThrown = false;
  for (var j = from; j < all.length; j++) {
    final line = all[j].trimRight();
    if (line.trim().isEmpty) continue;
    if (!line.startsWith(' ')) break;
    final t = line.trim();
    if (_notAReason.hasMatch(t)) continue;
    if (t.startsWith('Expected:')) return t;
    if (afterThrown) thrown ??= t;
    afterThrown = _wasThrown.hasMatch(t);
    firstLine ??= t;
  }
  return thrown ?? firstLine;
}

final _notAReason = RegExp(
  r'^(?:Test failed\. See exception logs above\.|The test description was)',
);
final _wasThrown = RegExp(r'^The following .+ was thrown\b');

/// L'ultimo pezzo di un analyzer è il codice della regola: minuscole e
/// trattini bassi.
bool _isCode(List<String> parts, int i) =>
    i == parts.length - 1 &&
    parts.length > 2 &&
    RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(parts[i].trim());

String _stripDigits(String s) =>
    s.replaceAll(RegExp(r'\d+'), '#').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Senza righe d'errore riconoscibili, la coda dell'output senza numeri.
String _tailSignature(String out) {
  final t = _stripDigits(out);
  return t.length <= 300 ? t : t.substring(t.length - 300);
}
