import 'legacy_command_guard.dart';

/// Result of a [CommandGuard] assessment.
class CommandCheck {
  final bool isDangerous;

  /// Human-readable explanation, null when the command is safe.
  final String? reason;

  const CommandCheck.safe() : isDangerous = false, reason = null;

  const CommandCheck.dangerous(this.reason) : isDangerous = true;
}

/// Pela i wrapper che eseguono un altro comando, e restituisce quello.
///
/// `sudo rm -rf /` era riconosciuto; `pkexec /usr/bin/rm -rf /home`,
/// `doas rm -rf /`, `nice -n 10 rm -rf /`, `env FOO=1 mkfs.ext4 /dev/sda`
/// passavano tutti come sicuri — il giudizio guardava la prima parola, e la
/// prima parola era il wrapper. In loop, perché i wrapper si annidano
/// (`sudo nice -n 5 rm …`). Si pela anche quello che la shell toglie prima
/// di eseguire: gli assegnamenti in testa (`FOO=1 rm -rf /`), le virgolette
/// attorno al wrapper (`"nice" …`) e le parole di sintassi (`{`, `!`,
/// `then`, `do`).
String unwrapCommand(String segment) {
  // Tokenizzazione consapevole delle virgolette: «env FOO="a b" rm …» è
  // QUATTRO parole shell, non cinque — spezzare sugli spazi e basta faceva
  // diventare «b"» la testa giudicata, e il comando passava per sicuro.
  final tokens = _shellTokens(segment.trim());
  return tokens.sublist(_commandStart(tokens)).join(' ');
}

/// Dove comincia il comando vero fra [tokens], dopo wrapper, assegnamenti e
/// parole di sintassi; `tokens.length` se non ne resta nessuno.
int _commandStart(List<String> tokens) => _parseStart(tokens).start;

/// Le opzioni che prendono un valore separato, per wrapper: «sudo -u root»
/// deve scartare anche «root», ma «env -i» non deve scartare il comando.
/// Le maiuscole contano: per xargs -P prende un valore, -p no.
const _wrapperValueOptions = <String, Set<String>>{
  'sudo': {'-u', '-g', '-p', '-h', '-C', '-R', '-D', '-U', '-r', '-t', '-T'},
  'doas': {'-u', '-C', '-a'},
  'pkexec': {'--user'},
  'run0': {'--user', '--unit', '--property'},
  'env': {
    '-u',
    '-S',
    '-C',
    '-P',
    '-a',
    '-f',
    '--unset',
    '--chdir',
    '--split-string',
    '--argv0',
    '--file',
  },
  'nice': {'-n', '--adjustment'},
  'ionice': {'-c', '-n', '-p'},
  'stdbuf': {'-i', '-o', '-e'},
  'exec': {'-a'},
  'timeout': {'-s', '--signal', '-k', '--kill-after'},
  'xargs': {'-a', '-d', '-E', '-I', '-L', '-n', '-P', '-s', '--arg-file'},
  'flock': {'-w', '--timeout', '-E', '--conflict-exit-code'},
  'nohup': <String>{},
  'command': <String>{},
  'builtin': <String>{},
  'time': {'-o', '-f', '--output', '--format'},
  'setsid': <String>{},
  'chronic': <String>{},
  'unbuffer': <String>{},
};

/// Le opzioni lunghe che non prendono mai un valore, per wrapper: non
/// spostano la testa. Solo il nome intero: un'abbreviazione, un'opzione col
/// valore facoltativo (`--replace[=R]`) o una che manca qui resta incerta.
const _wrapperFlagOptions = <String, Set<String>>{
  'env': {
    '--ignore-environment',
    '--null',
    '--debug',
    '--list-signal-handling',
    '--help',
    '--version',
  },
  'nice': {'--help', '--version'},
  'ionice': {'--ignore', '--help', '--version'},
  'stdbuf': {'--help', '--version'},
  'timeout': {
    '--foreground',
    '--preserve-status',
    '--verbose',
    '--help',
    '--version',
  },
  'xargs': {
    '--null',
    '--no-run-if-empty',
    '--open-tty',
    '--interactive',
    '--verbose',
    '--exit',
    '--show-limits',
    '--help',
    '--version',
  },
  'flock': {
    '--shared',
    '--exclusive',
    '--unlock',
    '--nonblock',
    '--nb',
    '--close',
    '--no-fork',
    '--fcntl',
    '--verbose',
    '--help',
    '--version',
  },
  'nohup': {'--help', '--version'},
  'time': {
    '--append',
    '--portability',
    '--quiet',
    '--verbose',
    '--help',
    '--version',
  },
  'setsid': {'--ctty', '--fork', '--wait', '--help', '--version'},
};

/// Le lettere di env che non prendono un valore; le altre che la tabella
/// non conosce (`-L utente` su BSD, quelle di domani) restano incerte.
const _envFlagLetters = {'i', '0', 'v', 'h', 'V'};

/// Come [_commandStart], da [from]; [unsure] conta le opzioni dei wrapper
/// che le tabelle non conoscono (le lunghe, e per env anche le corte):
/// ognuna può aver preso la parola dopo come valore.
///
/// [split] è il primo `-S` di env (`env -S PAROLA resto`, `-SPAROLA`, anche
/// in un gruppo: `-iS`), null se non c'è: qui PAROLA è scartata come un
/// valore, ma GNU env la spezza e la rilegge al posto di -S — altre opzioni,
/// assegnamenti o il comando stesso, col resto come argomenti. Chi giudica
/// legge anche [_afterSplit]. Le due letture servono tutte e due: con `-iS`
/// l'env di uutils scarta PAROLA ed esegue il resto.
({int start, int unsure, _EnvSplit? split}) _parseStart(
  List<String> tokens, [
  int from = 0,
]) {
  // Le parole fisse fra le opzioni e il comando: la durata di timeout, il
  // file di lock di flock.
  const positionals = <String, int>{'timeout': 1, 'flock': 1};
  // Le parole della sintassi shell davanti a un comando.
  const syntax = {
    '{',
    '!',
    'if',
    'then',
    'else',
    'elif',
    'do',
    'while',
    'until',
  };

  var i = from;
  var unsure = 0;
  _EnvSplit? split;
  while (i < tokens.length) {
    // Basename: «/usr/bin/sudo» è sudo — il percorso assoluto non è un
    // travestimento sufficiente nemmeno per il wrapper.
    final head = _commandName(tokens[i]);
    if (_assignment.hasMatch(tokens[i]) || syntax.contains(head)) {
      i++;
      continue;
    }
    final takesValue = _wrapperValueOptions[head];
    if (takesValue == null) break;
    // «command -v X» cerca X nel PATH, non lo esegue.
    if (head == 'command' &&
        i + 1 < tokens.length &&
        const {'-v', '-V'}.contains(_bareWord(tokens[i + 1]))) {
      return (start: tokens.length, unsure: 0, split: null);
    }
    i++;
    // Le opzioni del wrapper (e per env le VAR=val), coi loro valori.
    while (i < tokens.length) {
      // L'opzione come la legge il wrapper: bash ha già tolto virgolette e
      // barre (`'-S'`, `"-i"`, `\-n`).
      final token = _bareWord(tokens[i]);
      if (token.startsWith('-')) {
        i++;
        // «--user=root» porta il valore attaccato; «-u root» no.
        final bare = token.split('=').first;
        final long = token.startsWith('--') && token != '--';
        // L'opzione che prende come valore la parola dopo, se c'è, e il
        // payload di un -S attaccato all'opzione.
        String? takes;
        String? attached;
        if (long) {
          if (takesValue.contains(bare) && !token.contains('=')) {
            takes = bare;
          } else if (head == 'env' && token.startsWith('--split-string=')) {
            attached = token.substring('--split-string='.length);
          } else if (!takesValue.contains(bare) &&
              !token.contains('=') &&
              !(_wrapperFlagOptions[head]?.contains(bare) ?? false)) {
            unsure++;
          }
        } else {
          // Un gruppo (`-vk 1`, `-rn 1`, `-iS cmd`) come lo legge getopt: la
          // lettera che prende un valore, se è l'ultima, prende la parola
          // dopo; se no il valore è il resto del gruppo.
          final k = _shortValueAt(token, takesValue);
          if (head == 'env' && _envUnknownLetter(token, k)) {
            // Una lettera che env non ha può aver preso il resto del gruppo
            // come valore (`-rf $X`): la parola dopo resta la testa, e la
            // lettura che la scarta è una di quelle incerte.
            unsure++;
          } else if (k == token.length - 1) {
            takes = '-${token[k!]}';
          } else if (k != null && token[k] == 'S') {
            attached = token.substring(k + 1);
          }
        }
        final splits =
            head == 'env' &&
            split == null &&
            (attached != null || takes == '-S' || takes == '--split-string');
        if (takes != null && i < tokens.length) {
          if (splits) split = _EnvSplit(_unquote(tokens[i]), i + 1);
          i++;
        } else if (splits && attached != null) {
          split = _EnvSplit(attached, i);
        }
        // Un payload vuoto (`''`) non porta un comando.
        if (split != null && split.payload.trim().isEmpty) split = null;
      } else if (_assignment.hasMatch(token)) {
        // «env "A=b c" cmd»: per env è un assegnamento anche fra virgolette.
        i++;
      } else {
        break;
      }
    }
    i += positionals[head] ?? 0;
  }
  return (
    start: i < tokens.length ? i : tokens.length,
    unsure: unsure,
    split: split,
  );
}

/// Un `-S` di env: il suo [payload], e dove comincia il [rest] delle parole.
class _EnvSplit {
  const _EnvSplit(this.payload, this.rest);

  final String payload;
  final int rest;
}

/// Le parole che GNU env rilegge dopo [split]: il payload spezzato al posto
/// di -S, poi il resto (`env -S 'nice -n 5' git push` è `env nice -n 5 git
/// push`).
List<String> _afterSplit(List<String> tokens, _EnvSplit split) => [
  'env',
  ..._shellTokens(split.payload),
  ...tokens.sublist(split.rest),
];

/// True se nel gruppo di opzioni corte [token] di env, prima della lettera
/// in [valueAt] che prende il valore, ce n'è una che env non ha.
bool _envUnknownLetter(String token, int? valueAt) {
  if (token == '--') return false;
  final end = valueAt ?? token.length;
  for (var k = 1; k < end && token[k] != '='; k++) {
    if (!_envFlagLetters.contains(token[k])) return true;
  }
  return false;
}

/// In un gruppo di opzioni corte ([token] come `-iS`, `-n1`), dove sta la
/// prima lettera che prende un valore secondo [takesValue]; null se nessuna.
/// Il valore è il resto del gruppo, o la parola dopo se il resto è vuoto.
int? _shortValueAt(String token, Set<String> takesValue) {
  if (token.startsWith('--')) return null;
  // Un «=» non è una lettera: chiude il gruppo, ma dopo la lettera che
  // prende il valore fa parte del valore (`-S'FOO=1 sudo id'`).
  for (var k = 1; k < token.length && token[k] != '='; k++) {
    if (takesValue.contains('-${token[k]}')) return k;
  }
  return null;
}

/// True quando [command] chiede di uscire dal proprio account: un segmento
/// la cui testa è sudo/pkexec/doas/run0/su.
///
/// Domanda diversa da [CommandGuard.assess] («distrugge dati?»), e tenuta
/// separata di proposito: il terminale umano NON deve chiedere conferma per
/// «sudo apt install» — il dialogo di polkit è già la conferma. È la policy
/// delle run non presidiate a usare questa: nessuno è davanti al dialogo,
/// quindi l'escalation si rifiuta prima di partire.
bool escalatesPrivilege(String command) =>
    _escalates(command, 0, _JudgeBudget(_shiftedWork), false);

/// Come [_publishes]: la testa vera del segmento, dopo i wrapper e le
/// variabili (`env FOO=1 sudo`, `nice sudo`, `timeout 5 sudo`), dentro
/// `bash -c '…'` anche con flag raggruppati (`-lc`), dentro `eval` e
/// `flock FILE -c`, e dentro il payload di `env -S`. Una testa che è
/// un'espansione (`$S apt`, `"$S" apt`, `env $S apt`) non si può leggere: si
/// tratta come privilegio. Un privilegio è anche il wrapper senza comando
/// dopo (`sudo -i`).
///
/// [shifted]: dentro una lettura spostata, dove il lavoro si conta su
/// [budget]; fuori ogni segmento si legge una volta sola e non costa.
bool _escalates(String command, int depth, _JudgeBudget budget, bool shifted) {
  if (depth > 4) return true;
  if (shifted && !budget.spend(command.length)) return true;
  // La testa che è un'espansione, anche con la backtick che apre un blocco.
  final whole = command.trimLeft();
  if (whole.startsWith(r'$') || whole.startsWith('`')) return true;
  for (final rawSegment in _quotedSegments(command, backtickWord: r'$x')) {
    final lead = rawSegment.trimLeft();
    // Una testa che è un'espansione non si legge: non si sa che comando sia.
    if (lead.startsWith(r'$') || lead.startsWith('`')) return true;
    final tokens = _shellTokens(rawSegment.trim());
    if (tokens.isNotEmpty &&
        _segmentEscalates(tokens, 0, depth, budget, shifted)) {
      return true;
    }
  }
  return false;
}

/// Il lavoro concesso alle letture spostate di una chiamata di
/// [escalatesPrivilege], e alle riletture di `env -S` di una di
/// [publishesOutward], in caratteri: il resto è lineare e non si conta.
const _shiftedWork = 1 << 20;

/// Una parola letta costa più passate di regex: quanto 16 caratteri.
const _wordCost = 16;

/// Un segmento già in parole, letto da [from]. [budget] è il tetto del
/// lavoro delle letture spostate di tutta la chiamata: quelle delle opzioni
/// sconosciute si moltiplicano (`env --a --a A env …` ripetuto) e ognuna
/// rilegge la sua coda; passato il tetto il giudizio è privilegio
/// (fail-closed). [shifted] come in [_escalates].
bool _segmentEscalates(
  List<String> tokens,
  int from,
  int depth,
  _JudgeBudget budget,
  bool shifted,
) {
  const privileged = {'sudo', 'pkexec', 'doas', 'run0', 'su'};
  final (:start, :unsure, :split) = _parseStart(tokens, from);
  final atEnd = start >= tokens.length;
  final head = atEnd ? '' : _commandName(tokens[start]);
  final envAt = _wrapperEnv(tokens, start, unsure, from);
  final splitEnd = _splitScanEnd(tokens, start, unsure, envAt);
  if (shifted) {
    // Le parole che questa lettura guarda: fino alla testa, o fino in fondo
    // quando cerca oltre i payload di env, o il testo che una shell rilegge.
    // Una lettura che ne apre altre ([unsure] > 0, [split]) paga sempre fino
    // in fondo: il tetto ne ferma così anche la profondità.
    final toEnd =
        unsure > 0 ||
        split != null ||
        splitEnd > start ||
        _rereads.contains(head);
    final words = (toEnd ? tokens.length : start + 1) - from;
    if (!budget.spend(_wordCost * words)) return true;
  }
  // sudo, doas e gli altri sono anche wrapper: _commandStart li salta, quindi
  // il privilegio si cerca prima della testa vera, anche se non c'è comando.
  if (tokens
      .getRange(from, atEnd ? tokens.length : start + 1)
      .any((t) => privileged.contains(_commandName(t)))) {
    return true;
  }
  // env -S porta il comando come payload: _commandStart lo salta, quindi
  // si legge prima, anche quando non c'è altro dopo.
  if (_envSplitPayloads(
    tokens,
    envAt,
    splitEnd,
  ).any((payload) => _escalates(payload, depth + 1, budget, shifted))) {
    return true;
  }
  // `env -S PAROLA resto`: la lettura in cui env rilegge PAROLA. È una
  // lettura in più, e spezzare il payload costa la sua lunghezza.
  if (split != null &&
      ((shifted && !budget.spend(split.payload.length)) ||
          _segmentEscalates(
            _afterSplit(tokens, split),
            0,
            depth,
            budget,
            true,
          ))) {
    return true;
  }
  // Fail-closed: ogni opzione sconosciuta di un wrapper può aver preso
  // la parola dopo, quindi la testa vera può stare fino a [unsure] parole
  // più avanti — anche quelle letture si giudicano.
  for (var j = 1; j <= unsure && start + j < tokens.length; j++) {
    if (_segmentEscalates(tokens, start + j, depth, budget, true)) {
      return true;
    }
  }
  if (atEnd) return false;
  final first = tokens[start];
  // Una testa che è un'espansione (`$S`, `"$S"`, `$(…)`, anche dopo i
  // wrapper, e anche nelle letture spostate) non si legge: si tratta come
  // privilegio.
  if (first.startsWith(r'$') ||
      first.startsWith('`') ||
      first.startsWith(r'"$') ||
      first.startsWith('"`')) {
    return true;
  }
  // Il testo che la shell rilegge come comando: `bash -c`, `eval` (che
  // unisce i suoi argomenti con uno spazio), `flock FILE -c`.
  final body = switch (head) {
    'bash' || 'sh' || 'dash' || 'zsh' => _shellCBody(tokens, start),
    // Per scelta anche `eval "$(ssh-agent -s)"` è privilegio: il testo che
    // eval rilegge è un'espansione, e non si legge.
    'eval' => _evalBody(tokens.skip(start + 1).toList()),
    '-c' || '--command'
        when start + 1 < tokens.length &&
            tokens
                .getRange(from, start)
                .any((t) => _commandName(t) == 'flock') =>
      _unquote(tokens[start + 1]),
    _ => null,
  };
  return body != null && _escalates(body, depth + 1, budget, shifted);
}

/// Le teste che rileggono i propri argomenti come testo di un comando.
const _rereads = {'bash', 'sh', 'dash', 'zsh', 'eval'};

/// Il testo che `eval` rilegge: gli argomenti uniti con uno spazio, dopo un
/// `--` iniziale (`eval -- sudo id`).
String _evalBody(List<String> args) {
  final from = args.isNotEmpty && _bareWord(args.first) == '--' ? 1 : 0;
  return args.skip(from).map(_unquote).join(' ');
}

/// Il corpo di `bash -c 'corpo'`, anche con flag raggruppati (`-lc`, `-ec`).
String? _shellCBody(List<String> tokens, int start) {
  for (var i = start + 1; i < tokens.length - 1; i++) {
    final flag = _bareWord(tokens[i]);
    if (flag == '--') return null;
    if (RegExp(r'^-[a-zA-Z]*c[a-zA-Z]*$').hasMatch(flag)) {
      // «bash -c -- 'corpo'»: -- chiude le opzioni, il corpo è dopo.
      final at = _bareWord(tokens[i + 1]) == '--' ? i + 2 : i + 1;
      return at < tokens.length ? _unquote(tokens[at]) : null;
    }
  }
  return null;
}

/// Dove sta l'env che fa da wrapper, fra [from] e la testa [start]; -1 se
/// non c'è: in `echo env -S x` env è testo. Con una testa incerta
/// ([unsure] > 0) si cerca in tutto il segmento, com'era.
int _wrapperEnv(List<String> tokens, int start, int unsure, [int from = 0]) {
  final end = unsure > 0 ? tokens.length : start;
  for (var i = from; i < end; i++) {
    if (_commandName(tokens[i]) == 'env') return i;
  }
  return -1;
}

/// Fin dove si cercano i `-S` dell'env in [envAt]. Oltre una testa [start]
/// che si legge le opzioni sono del comando (`curl -sS "$URL"`, `sort -S
/// 2G`, `git log -S testo`), non di env. Fino in fondo quando la testa non è
/// sicura, perché env continua a leggere le sue opzioni: un'opzione che le
/// tabelle non conoscono ([unsure] > 0) può aver preso un valore;
/// un'espansione o un glob al posto della testa possono sparire o diventare
/// un'opzione (`env $X -S 'cmd'`); il valore di un'opzione che è
/// un'espansione può sparire, e allora il valore è la testa (`env -u $X foo
/// -S 'cmd'`).
int _splitScanEnd(List<String> tokens, int start, int unsure, int envAt) {
  if (envAt < 0 || start >= tokens.length) return start;
  if (unsure > 0 || _unreadable.hasMatch(tokens[start])) return tokens.length;
  for (var i = envAt + 1; i < start; i++) {
    // Un assegnamento (`FOO=$BAR`) comincia col nome: non sparisce.
    if (tokens[i].startsWith(r'$') || tokens[i].startsWith('`')) {
      return tokens.length;
    }
  }
  return start;
}

/// Una parola che la shell cambia prima di eseguire: espansioni, glob,
/// graffe.
final _unreadable = RegExp(r'[$`*?\[{]');

/// Quante riletture `env -S` in catena segue [CommandGuard.assess], che non
/// ha un tetto del lavoro.
const _splitHops = 4;

/// Le letture del comando in [tokens], ognuna con le sue parole e la sua
/// testa: quella di [_commandStart] e, per ogni `env -S` in catena, quella
/// di [_afterSplit].
List<(List<String>, int)> _commandReadings(List<String> tokens) {
  final readings = <(List<String>, int)>[];
  var words = tokens;
  for (var hop = 0; hop <= _splitHops; hop++) {
    final (:start, unsure: _, :split) = _parseStart(words);
    readings.add((words, start));
    if (split == null) break;
    words = _afterSplit(words, split);
  }
  return readings;
}

/// I payload di `env -S 'cmd args'`, `env -Scmd`, `env --split-string=cmd`
/// per l'env in [envAt], cercati fino a [end]; nessuno se [envAt] è -1.
/// Tutti, non il primo: il payload di un -S può essere a sua volta
/// un'opzione (`env -iS -S'cmd'`).
Iterable<String> _envSplitPayloads(
  List<String> tokens,
  int envAt,
  int end,
) sync* {
  if (envAt < 0) return;
  for (var i = envAt + 1; i < end; i++) {
    final t = _bareWord(tokens[i]);
    final next = i + 1 < tokens.length ? _unquote(tokens[i + 1]) : null;
    if (t == '--split-string') {
      if (next != null) yield next;
    } else if (t.startsWith('--split-string=')) {
      yield t.substring('--split-string='.length);
    } else {
      // -S anche in un gruppo (`-iS 'cmd'`, `-iScmd`), come lo legge getopt.
      final k = _shortValueAt(t, _wrapperValueOptions['env']!);
      if (k != null && t[k] == 'S') {
        if (k < t.length - 1) {
          yield t.substring(k + 1);
        } else if (next != null) {
          yield next;
        }
      }
    }
  }
}

String _unquote(String raw) =>
    raw.length >= 2 &&
        ((raw.startsWith("'") && raw.endsWith("'")) ||
            (raw.startsWith('"') && raw.endsWith('"')))
    ? raw.substring(1, raw.length - 1)
    : raw;

/// True quando [command] pubblica qualcosa fuori dalla macchina a nome
/// dell'utente (spec 2026-11-05 §4.4): `git push` (e `send-pack`,
/// `http-push`, o un alias in linea che li chiama), e i `gh` che scrivono —
/// `repo create`, `pr create|merge`, `release create`, `gh api` con un
/// metodo diverso da GET o con dei campi (gh allora usa POST), e ogni
/// azione di gh che non è una lettura nota.
///
/// Altra domanda di [CommandGuard.assess] («distrugge dati?») e di
/// [escalatesPrivilege]: una pubblicazione chiede una persona davanti, e
/// una run non presidiata la rifiuta prima di partire. Legge i segmenti
/// come bash e pela i wrapper; dentro `bash -c '…'` rilegge il testo, e
/// così il browser, l'editor e il pager che gh esegue da una variabile
/// d'ambiente. Una parola che gh non ha, anche sotto un suo gruppo, è un
/// alias o un'estensione, e pubblica.
///
/// È una difesa in più, per quando il sandbox del `run` è spento: dentro il
/// sandbox (B1c) il `run` non ha le credenziali di gh e git, e si pubblica
/// solo dalla card (scelta dell'utente, 2026-11-24). Per questo restano
/// fuori, di proposito, le altre vie di git (revisione di 7a8aa9c6, P5:
/// alias da `--config-env`, dall'ambiente o salvati, `git-push` chiamato da
/// solo, `find -exec`): senza credenziali `git push` non parte. Fuori
/// restano anche i comandi che la shell costruisce da sé (`eval "$X"`, `$G
/// push`), quelli che un interprete esegue (`python3 -c`) e
/// un'impostazione scritta a mano nel file di gh.
bool publishesOutward(String command) =>
    _publishes(command, 0, _JudgeBudget(_shiftedWork), false);

/// [reread]: dentro una rilettura di `env -S`, dove il lavoro si conta su
/// [budget] come nelle letture spostate di [_escalates]; passato il tetto
/// il giudizio è pubblicazione (fail-closed).
bool _publishes(String command, int depth, _JudgeBudget budget, bool reread) {
  if (depth > 4) return true;
  if (reread && !budget.spend(command.length)) return true;
  // Una testa che è un\'espansione non si legge: non si sa che comando sia.
  final whole = command.trimLeft();
  if (whole.startsWith(r'$') || whole.startsWith('`')) return true;
  // `$x` per le backtick: una sostituzione resta un'espansione anche dopo
  // env (``env `echo -i` -S 'git push'``).
  for (final rawSegment in _quotedSegments(command, backtickWord: r'$x')) {
    final lead = rawSegment.trimLeft();
    if (lead.startsWith(r'$') || lead.startsWith('`')) return true;
    final tokens = _shellTokens(rawSegment.trim());
    if (tokens.isNotEmpty && _segmentPublishes(tokens, depth, budget, reread)) {
      return true;
    }
  }
  return false;
}

/// Un segmento già in parole. [budget] e [reread] come in [_publishes].
bool _segmentPublishes(
  List<String> tokens,
  int depth,
  _JudgeBudget budget,
  bool reread,
) {
  if (reread && !budget.spend(_wordCost * tokens.length)) return true;
  final (:start, :unsure, :split) = _parseStart(tokens);
  // env -S porta il comando come payload, che _commandStart salta.
  final envAt = _wrapperEnv(tokens, start, unsure);
  if (_envSplitPayloads(
    tokens,
    envAt,
    _splitScanEnd(tokens, start, unsure, envAt),
  ).any((payload) => _publishes(payload, depth + 1, budget, reread))) {
    return true;
  }
  // La lettura in cui env rilegge il payload: una in più per ogni -S in
  // catena, e spezzare il payload costa la sua lunghezza.
  if (split != null &&
      ((reread && !budget.spend(split.payload.length)) ||
          _segmentPublishes(_afterSplit(tokens, split), depth, budget, true))) {
    return true;
  }
  if (_commandEnvPublishes(tokens, start, depth, budget, reread)) return true;
  if (start >= tokens.length) return false;
  final head = _commandName(tokens[start]);
  final raw = tokens.sublist(start + 1);
  final args = [for (final t in raw) _bareWord(t)];
  if (head == 'git' && _gitPublishes(args, budget, reread)) return true;
  if (head == 'gh' && _ghPublishes(raw, budget, reread)) return true;
  if (_forgeTools.contains(head) && _forgePublishes(args)) return true;
  if (const {'bash', 'sh', 'dash', 'zsh'}.contains(head)) {
    // La parola com'era, virgolette tolte una volta sola dalla shell; flag
    // raggruppati (-lc, -ec) contano come -c.
    final body = _shellCBody(tokens, start);
    if (body != null && _publishes(body, depth + 1, budget, reread)) {
      return true;
    }
  }
  return false;
}

const _gitPushLike = {'push', 'send-pack', 'http-push'};

/// I programmi da riga di comando degli altri servizi: GitLab, Gitea,
/// Forgejo e Codeberg.
const _forgeTools = {'glab', 'tea', 'fj', 'berg'};

/// Uno di [_forgeTools] con [args]: pubblica, salvo la guida, la versione e
/// `<cosa> list|view|…`. Un'opzione prima dell'azione si prende forse la
/// parola dopo (`glab mr -R list create`), e allora pubblica.
bool _forgePublishes(List<String> args) {
  if (args.isEmpty) return false;
  final first = args.first.toLowerCase();
  if (const {
    '-h',
    '--help',
    'help',
    '-v',
    '--version',
    'version',
    'completion',
    'check-update',
  }.contains(first)) {
    return false;
  }
  if (first.startsWith('-') || args.length < 2) return true;
  return !const {
    'list',
    'ls',
    'view',
    'show',
    'status',
    'diff',
  }.contains(args[1].toLowerCase());
}

/// Le variabili d'ambiente che gh esegue come comandi: il browser, l'editor
/// e il pager (revisione di 7a8aa9c6, merge-1).
const _commandEnv = {
  'BROWSER',
  'GH_BROWSER',
  'EDITOR',
  'VISUAL',
  'GH_EDITOR',
  'PAGER',
  'GH_PAGER',
};

/// Una virgoletta ANSI-C (`$'…'`).
final _ansiCQuote = RegExp(r"\$'((?:[^'\\]|\\.)*)'");

/// La parola come la shell la passa al programma: le virgolette tolte, il
/// loro contenuto tenuto com'è (`'sh -c "x"'` è `sh -c "x"`), le barre
/// lette. [_bareWord] toglie ogni virgoletta, anche quelle che sono testo:
/// per un valore che è a sua volta una riga di shell serve questa.
String _shellWord(String token) {
  final out = StringBuffer();
  var i = 0;
  while (i < token.length) {
    final c = token[i];
    if (c == r'\' && i + 1 < token.length) {
      out.write(token[i + 1]);
      i += 2;
    } else if (c == "'") {
      final end = token.indexOf("'", i + 1);
      out.write(token.substring(i + 1, end < 0 ? token.length : end));
      i = end < 0 ? token.length : end + 1;
    } else if (c == r'$' && _ansiCQuote.matchAsPrefix(token, i) != null) {
      final ansi = _ansiCQuote.matchAsPrefix(token, i)!;
      out.write(_ansiC(ansi[1]!));
      i = ansi.end;
    } else if (c == '"') {
      i++;
      while (i < token.length && token[i] != '"') {
        if (token[i] == r'\' &&
            i + 1 < token.length &&
            r'$`"\'.contains(token[i + 1])) {
          out.write(token[i + 1]);
          i += 2;
        } else {
          out.write(token[i]);
          i++;
        }
      }
      i++;
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

/// Un comando che gh o git eseguono, messo in una variabile d'ambiente
/// (`GH_BROWSER='sh -c …' gh browse`, `export GIT_EDITOR=…`): si giudica
/// come comando. Uno che la variabile prende da un file o da stdin (`read
/// BROWSER`) non si legge, e pubblica.
bool _commandEnvPublishes(
  List<String> tokens,
  int start,
  int depth,
  _JudgeBudget budget,
  bool reread,
) {
  for (final token in tokens) {
    final m = _assignment.firstMatch(token);
    if (m != null &&
        _commandEnv.contains(m[1]) &&
        _publishes(_shellWord(m[2]!), depth + 1, budget, reread)) {
      return true;
    }
  }
  return start < tokens.length &&
      const {
        'read',
        'printf',
        'mapfile',
        'readarray',
      }.contains(_commandName(tokens[start])) &&
      tokens.skip(start + 1).any((t) => _commandEnv.contains(_bareWord(t)));
}

bool _gitPublishes(List<String> args, _JudgeBudget budget, bool reread) {
  final aliases = <String, String>{};
  var i = 0;
  while (i < args.length) {
    final arg = args[i];
    if (arg == '-c' && i + 1 < args.length) {
      final pair = args[i + 1];
      final eq = pair.indexOf('=');
      if (eq > 0 && pair.toLowerCase().startsWith('alias.')) {
        aliases[pair.substring(6, eq).toLowerCase()] = pair.substring(eq + 1);
      }
      i += 2;
    } else if (const {
      '-C',
      '--git-dir',
      '--work-tree',
      '--namespace',
      '--attr-source',
      '--config-env',
    }.contains(arg)) {
      i += 2;
    } else if (arg.startsWith('-')) {
      i++;
    } else {
      break;
    }
  }
  if (i >= args.length) return false;
  final sub = args[i].toLowerCase();
  if (_gitPushLike.contains(sub)) return true;
  final alias = aliases[sub];
  if (alias == null) return false;
  final body = alias.startsWith('!') ? alias.substring(1) : 'git $alias';
  return _publishes(body, 1, budget, reread);
}

/// Le parole di gh 2.46 in cima, coi nomi brevi di cobra (`cs`, `ext`,
/// `rs`): il nome vero del comando.
const _ghTopNames = {
  'alias': 'alias',
  'api': 'api',
  'attestation': 'attestation',
  'auth': 'auth',
  'browse': 'browse',
  'cache': 'cache',
  'codespace': 'codespace',
  'cs': 'codespace',
  'completion': 'completion',
  'config': 'config',
  'extension': 'extension',
  'extensions': 'extension',
  'ext': 'extension',
  'gist': 'gist',
  'gpg-key': 'gpg-key',
  'help': 'help',
  'issue': 'issue',
  'label': 'label',
  'org': 'org',
  'pr': 'pr',
  'project': 'project',
  'release': 'release',
  'repo': 'repo',
  'ruleset': 'ruleset',
  'rs': 'ruleset',
  'run': 'run',
  'search': 'search',
  'secret': 'secret',
  'ssh-key': 'ssh-key',
  'status': 'status',
  'variable': 'variable',
  'version': 'version',
  'workflow': 'workflow',
  // Argomenti della guida: stampano testo.
  'actions': 'actions',
  'environment': 'environment',
  'exit-codes': 'exit-codes',
  'formatting': 'formatting',
  'mintty': 'mintty',
  'reference': 'reference',
};

/// I gruppi di gh 2.46 (`gh help reference`) e i loro sottocomandi, coi
/// nomi brevi di cobra (`ls`, `new`, `remove`). Un gruppo che da solo
/// stampa la guida accetta un alias col suo nome davanti (`gh alias set
/// 'auth x' gist`, revisione di 7a8aa9c6, P1): una parola che non è fra i
/// suoi sottocomandi è quindi un alias, e quello che esegue sta nella
/// configurazione di gh, che qui non si legge. `codespace ports` invece
/// gira anche da solo, e le altre parole sono suoi argomenti.
const _ghGroups = <String, Set<String>>{
  'alias': {'delete', 'import', 'list', 'ls', 'set'},
  'attestation': {'download', 'trusted-root', 'verify'},
  'auth': {
    'login',
    'logout',
    'refresh',
    'setup-git',
    'status',
    'switch',
    'token',
  },
  'cache': {'delete', 'list', 'ls'},
  'codespace': {
    'code',
    'cp',
    'create',
    'delete',
    'edit',
    'jupyter',
    'list',
    'ls',
    'logs',
    'ports',
    'rebuild',
    'ssh',
    'stop',
    'view',
  },
  'codespace ports': {'forward', 'visibility'},
  'config': {'clear-cache', 'get', 'list', 'ls', 'set'},
  'extension': {
    'browse',
    'create',
    'exec',
    'install',
    'list',
    'ls',
    'remove',
    'search',
    'upgrade',
  },
  'gist': {
    'clone',
    'create',
    'new',
    'delete',
    'edit',
    'list',
    'ls',
    'rename',
    'view',
  },
  'gpg-key': {'add', 'delete', 'list', 'ls'},
  'issue': {
    'close',
    'comment',
    'create',
    'new',
    'delete',
    'develop',
    'edit',
    'list',
    'ls',
    'lock',
    'pin',
    'reopen',
    'status',
    'transfer',
    'unlock',
    'unpin',
    'view',
  },
  'label': {'clone', 'create', 'delete', 'edit', 'list', 'ls'},
  'org': {'list', 'ls'},
  'pr': {
    'checkout',
    'checks',
    'close',
    'comment',
    'create',
    'new',
    'diff',
    'edit',
    'list',
    'ls',
    'lock',
    'merge',
    'ready',
    'reopen',
    'review',
    'status',
    'unlock',
    'view',
  },
  'project': {
    'close',
    'copy',
    'create',
    'delete',
    'edit',
    'field-create',
    'field-delete',
    'field-list',
    'item-add',
    'item-archive',
    'item-create',
    'item-delete',
    'item-edit',
    'item-list',
    'link',
    'list',
    'ls',
    'mark-template',
    'unlink',
    'view',
  },
  'release': {
    'create',
    'new',
    'delete',
    'delete-asset',
    'download',
    'edit',
    'list',
    'ls',
    'upload',
    'view',
  },
  'repo': {
    'archive',
    'clone',
    'create',
    'new',
    'delete',
    'deploy-key',
    'edit',
    'fork',
    'list',
    'ls',
    'rename',
    'set-default',
    'sync',
    'unarchive',
    'view',
  },
  'repo deploy-key': {'add', 'delete', 'list', 'ls'},
  'ruleset': {'check', 'list', 'ls', 'view'},
  'run': {
    'cancel',
    'delete',
    'download',
    'list',
    'ls',
    'rerun',
    'view',
    'watch',
  },
  'search': {'code', 'commits', 'issues', 'prs', 'repos'},
  'secret': {'delete', 'remove', 'list', 'ls', 'set'},
  'ssh-key': {'add', 'delete', 'list', 'ls'},
  'variable': {'delete', 'remove', 'list', 'ls', 'set'},
  'workflow': {'disable', 'enable', 'list', 'ls', 'run', 'view'},
};

/// I gruppi che girano anche da soli: le parole che non sono loro
/// sottocomandi sono argomenti.
const _ghRunnableGroups = {'codespace ports'};

/// I comandi di gh che leggono soltanto o lavorano in locale. `label
/// clone` no: copia le etichette in un repository su GitHub.
const _ghReads = {
  'browse',
  'status',
  'completion',
  'help',
  'version',
  'actions',
  'environment',
  'exit-codes',
  'formatting',
  'mintty',
  'reference',
  'alias delete',
  'alias list',
  'alias ls',
  'attestation download',
  'auth login',
  'auth logout',
  'auth refresh',
  'auth setup-git',
  'auth status',
  'auth switch',
  'auth token',
  'cache list',
  'cache ls',
  'codespace list',
  'codespace ls',
  'codespace ports',
  'codespace view',
  'config clear-cache',
  'config get',
  'config list',
  'config ls',
  'extension list',
  'extension ls',
  'extension search',
  'gist clone',
  'gist list',
  'gist ls',
  'gist view',
  'gpg-key list',
  'gpg-key ls',
  'issue list',
  'issue ls',
  'issue status',
  'issue view',
  'label list',
  'label ls',
  'org list',
  'org ls',
  'pr checkout',
  'pr checks',
  'pr diff',
  'pr list',
  'pr ls',
  'pr status',
  'pr view',
  'project list',
  'project ls',
  'project view',
  'release download',
  'release list',
  'release ls',
  'release view',
  'repo clone',
  'repo list',
  'repo ls',
  'repo view',
  'repo deploy-key list',
  'repo deploy-key ls',
  'ruleset list',
  'ruleset ls',
  'ruleset view',
  'run download',
  'run list',
  'run ls',
  'run view',
  'run watch',
  'search code',
  'search commits',
  'search issues',
  'search prs',
  'search repos',
  'secret list',
  'secret ls',
  'ssh-key list',
  'ssh-key ls',
  'variable list',
  'variable ls',
  'workflow list',
  'workflow ls',
  'workflow view',
};

bool _isGhHelp(String a) => a == '-h' || a == '--help';

/// `gh` con [raw], le parole dopo il nome come le ha scritte la shell.
/// [open]: sono le parole di un alias, a cui la chiamata aggiunge le sue
/// (revisione di 7a8aa9c6, P1): un gruppo senza azione, `api` o `config
/// set` ricevono dalla chiamata quello che fanno, e pubblicano.
bool _ghPublishes(
  List<String> raw,
  _JudgeBudget budget,
  bool reread, {
  bool open = false,
}) {
  final args = [for (final t in raw) _bareWord(t)];
  // Le parole, senza le opzioni né il valore di `-R`/`--repo` (`gh -R o/r
  // pr create`), e per ognuna se un'opzione la precede.
  final words = <String>[];
  final optionBefore = <bool>[];
  var option = false;
  // La guida vale solo se ogni opzione è la guida: in `gh gist create -d
  // -h .env` il -h è il valore di -d, e il gist parte.
  var help = false;
  var onlyHelp = true;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '-R' || a == '--repo') {
      i++;
    } else if (a.startsWith('--repo=')) {
      continue;
    } else if (a.startsWith('-')) {
      if (_isGhHelp(a)) {
        help = true;
      } else {
        onlyHelp = false;
        option = true;
      }
    } else {
      words.add(a.toLowerCase());
      optionBefore.add(option);
      option = false;
    }
  }
  if (words.isEmpty) return false;
  final top = _ghTopNames[words.first];
  // Un alias o un'estensione: anche con -h, che una riga di shell riceve
  // come argomento e può ignorare.
  if (top == null) return true;
  var path = top;
  for (var at = 1; _ghGroups.containsKey(path); at++) {
    // `gh repo` da solo stampa la guida; l'alias `repo` la completa la
    // chiamata.
    if (at >= words.length) return open;
    // Un'opzione fra il gruppo e l'azione si prende la parola dopo come suo
    // valore (cobra): in `gh variable -b list set X` l'azione è `set`.
    if (optionBefore[at]) return true;
    final word = words[at];
    if (_ghGroups[path]!.contains(word)) {
      path = '$path $word';
    } else if (_ghRunnableGroups.contains(path)) {
      break;
    } else {
      return true;
    }
  }
  switch (path) {
    case 'api':
      return open || _ghApiWrites(args);
    case 'alias set':
      return open || _ghAliasSetPublishes(raw, budget, reread);
    case 'alias import':
      return true;
    case 'config set':
      return open || _ghConfigSetPublishes(args);
  }
  if (help && onlyHelp) return false;
  return !_ghReads.contains(path);
}

/// `gh alias set NOME ESPANSIONE` (revisioni GH-4 e P1): pubblica quando
/// pubblica ciò che l'alias esegue, una riga di shell con `--shell` o una
/// `!` iniziale, altrimenti parole di gh a cui la chiamata aggiunge le sue.
/// Un'espansione letta da stdin (`-`) non si legge qui, e pubblica.
bool _ghAliasSetPublishes(List<String> raw, _JudgeBudget budget, bool reread) {
  final words = <String>[];
  var shell = false;
  for (final token in raw) {
    final a = _bareWord(token);
    if (_isGhHelp(a)) return false;
    if (a == '-') return true;
    if (a == '-s' || a == '--shell') {
      shell = true;
    } else if (!a.startsWith('-')) {
      words.add(_shellWord(token));
    }
  }
  // alias, set, NOME, ESPANSIONE.
  if (words.length < 4) return false;
  final expansion = words[3];
  if (shell || expansion.startsWith('!')) {
    final body = expansion.startsWith('!') ? expansion.substring(1) : expansion;
    return _publishes(body, 1, budget, reread);
  }
  return _ghPublishes(_shellTokens(expansion), budget, reread, open: true);
}

/// Le impostazioni di gh che non eseguono niente. browser, editor e pager
/// sono comandi che gh esegue (`gh config set browser 'sh -c …'` e poi `gh
/// browse`, revisione di 7a8aa9c6, merge-1), http_unix_socket gli porta il
/// traffico: pubblicano, come una chiave che gh non conosce.
const _ghConfigInert = {'git_protocol', 'prompt'};

/// `gh config set [-h HOST] CHIAVE VALORE`: qui `-h` è l'host, non la
/// guida.
bool _ghConfigSetPublishes(List<String> args) {
  final positional = <String>[];
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--help') return false;
    if (a == '-h' || a == '--host') {
      i++;
    } else if (!a.startsWith('-')) {
      positional.add(a.toLowerCase());
    }
  }
  final at = positional.indexOf('set');
  return at >= 0 &&
      at + 1 < positional.length &&
      !_ghConfigInert.contains(positional[at + 1]);
}

/// `gh api`: scrive con un metodo diverso da GET/HEAD, o con dei campi e
/// nessun metodo (gh passa a POST da solo). Le opzioni brevi si leggono come
/// le legge pflag (revisione di 7a8aa9c6, P6): `-fname=leak` è `-f
/// name=leak`, `-iXPOST` è `-i -X POST`; solo `-i` non prende un valore.
bool _ghApiWrites(List<String> args) {
  String? method;
  var fields = false;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--') break;
    if (a.startsWith('--')) {
      final eq = a.indexOf('=');
      final name = a.substring(2, eq < 0 ? a.length : eq);
      String? value() => eq >= 0
          ? a.substring(eq + 1)
          : (i + 1 < args.length ? args[++i] : null);
      switch (name) {
        case 'method':
          method = value();
        case 'field' || 'raw-field' || 'input':
          fields = true;
          value();
        case 'header' ||
            'hostname' ||
            'jq' ||
            'preview' ||
            'template' ||
            'cache':
          value();
      }
    } else if (a.startsWith('-') && a.length > 1) {
      for (var c = 1; c < a.length; c++) {
        final flag = a[c];
        if (flag == 'i') continue;
        var rest = a.substring(c + 1);
        if (rest.startsWith('=')) rest = rest.substring(1);
        final value = rest.isNotEmpty
            ? rest
            : (i + 1 < args.length ? args[++i] : null);
        if (flag == 'X') method = value;
        if (flag == 'f' || flag == 'F') fields = true;
        break;
      }
    }
  }
  if (method != null) {
    return !const {'GET', 'HEAD'}.contains(method.toUpperCase());
  }
  return fields;
}

/// `NOME=valore` in testa a un comando.
final _assignment = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*)=(.*)$', dotAll: true);

/// La parola come la vede il programma: senza virgolette né barre
/// (`"git"`, `\git`, `'+main'`).
String _bareWord(String token) => token
    .replaceAllMapped(RegExp(r"\$'((?:[^'\\]|\\.)*)'"), (m) => _ansiC(m[1]!))
    .replaceAll(r'$"', '"')
    .replaceAll(RegExp(r'''['"\\]'''), '');

/// Il testo di una virgoletta ANSI-C (`$'\x70ush'` è push).
String _ansiC(String body) => body.replaceAllMapped(
  RegExp(r'\\(x[0-9a-fA-F]{1,2}|u[0-9a-fA-F]{1,4}|[0-7]{1,3}|.)'),
  (m) {
    final escape = m[1]!;
    final code = switch (escape[0]) {
      'x' || 'u' => int.tryParse(escape.substring(1), radix: 16),
      final d when '01234567'.contains(d) => int.tryParse(escape, radix: 8),
      _ => null,
    };
    if (code != null) return String.fromCharCode(code);
    return const {'n': '\n', 't': '\t', 'r': '\r'}[escape] ?? escape;
  },
);

/// Il nome del comando in [token]: senza virgolette, senza percorso, in
/// minuscolo. Il minuscolo giudica di più, mai di meno: `RM` non esiste.
String _commandName(String token) =>
    _bareWord(token).split('/').last.toLowerCase();

/// Cosa è ogni carattere per la shell.
enum _Char {
  /// Codice: spazi, separatori e parole che la shell legge.
  code,

  /// Dentro virgolette, protetto da una barra, o parola di un array.
  quoted,

  /// Testo che la shell non esegue: un commento, il corpo di un heredoc
  /// (le sue sostituzioni sì, se il delimitatore non ha virgolette), un
  /// pattern di case, la barra con il ritorno a capo che unisce due righe.
  ignored,

  /// La «)» che chiude un pattern di case.
  patternEnd,
}

/// Le parole che lasciano il comando dopo al posto di comando.
const _keywordsBeforeCommand = {
  'if',
  'then',
  'else',
  'elif',
  'do',
  'while',
  'until',
  '!',
  '{',
  'time',
};

/// La parola che comincia a [at], se finisce in un separatore.
String? _wordAt(String input, int at) {
  var end = at;
  while (end < input.length && !' \t\n\r;&|()<>"\'`'.contains(input[end])) {
    end++;
  }
  return end == at ? null : input.substring(at, end);
}

/// Classifica ogni carattere di [input] come lo legge bash: virgolette
/// semplici, doppie e ANSI-C (`$'…'`), `${…}`, la barra, le sostituzioni
/// `$(…)` e `` `…` `` (codice anche dentro le doppie: `"$(git push -f)"`
/// gira), i commenti (`#` a inizio parola, fino a fine riga o all'apice che
/// chiude), la riga spezzata (`\` a fine riga, solo nel codice e nelle
/// doppie), i corpi degli heredoc, gli array (`x=(a b)`) e i pattern di
/// `case … in … esac`.
///
/// Dentro `$((…))` e `((…))` un `<<` è uno spostamento di bit, non un
/// heredoc; `<<<` è una here-string.
List<_Char> _classify(String input) {
  final kinds = List.filled(input.length, _Char.code);
  final heredocs = <_Heredoc>[];
  // I contesti aperti: «'», «"», «$'», «${», «$(» e «(», «$((» e «((»,
  // «`», «array», e per case «case» (prima di in), «pattern», «body».
  final open = <String>[];
  bool arithmetic() => open.any((o) => o.endsWith('(('));
  var wordStart = true;
  var command = true;
  for (var i = 0; i < input.length; i++) {
    final c = input[i];
    final context = open.isEmpty ? '' : open.last;
    final prev = i > 0 ? input[i - 1] : '';
    final next = i + 1 < input.length ? input[i + 1] : '';
    final substitution = prev.isNotEmpty && r'$<>'.contains(prev);
    if (context == "'") {
      kinds[i] = _Char.quoted;
      if (c == "'") open.removeLast();
    } else if (context == r"$'") {
      kinds[i] = _Char.quoted;
      if (c == r'\' && next.isNotEmpty) {
        kinds[++i] = _Char.quoted;
      } else if (c == "'") {
        open.removeLast();
      }
    } else if (c == r'\' && (next == '\n' || input.startsWith('\r\n', i + 1))) {
      kinds[i] = _Char.ignored;
      kinds[++i] = _Char.ignored;
      if (input[i] == '\r') kinds[++i] = _Char.ignored;
    } else if (context == 'pattern') {
      // Il pattern di case: testo fino alla «)» che lo chiude, virgolette
      // comprese; «esac» al posto del pattern chiude il case.
      final word = wordStart ? _wordAt(input, i) : null;
      if (c == '#' && wordStart) {
        // Un commento fra i pattern: fino a fine riga, e niente di quello
        // che c'è dentro (un apostrofo, una parentesi) conta.
        while (i < input.length && input[i] != '\n') {
          kinds[i++] = _Char.ignored;
        }
        i--;
      } else if (word == 'esac') {
        open.removeLast();
        i += word!.length - 1;
        wordStart = false;
        command = false;
      } else if (c == ')') {
        kinds[i] = _Char.patternEnd;
        open
          ..removeLast()
          ..add('body');
        wordStart = true;
        command = true;
      } else {
        kinds[i] = _Char.ignored;
        if (c == "'" || c == '"') open.add(c);
        if (c == r'\' && next.isNotEmpty) kinds[++i] = _Char.ignored;
        wordStart = ' \t\n\r('.contains(c);
      }
    } else if (c == r'\' && next.isNotEmpty) {
      kinds[i] = _Char.quoted;
      kinds[++i] = _Char.quoted;
      wordStart = false;
    } else if (context == '"' || context == r'${' || context == 'array') {
      // Dentro le doppie, ${…} e un array niente separa e niente commenta,
      // ma le sostituzioni girano.
      kinds[i] = _Char.quoted;
      if (context == 'array' && c == '#' && ' \t\n('.contains(prev)) {
        // Un commento in un array su più righe: fino a fine riga.
        while (i < input.length && input[i] != '\n') {
          kinds[i++] = _Char.ignored;
        }
        i--;
      } else if (context == '"' && c == '"' ||
          context == r'${' && c == '}' ||
          context == 'array' && c == ')') {
        open.removeLast();
      } else if (context != '"' && (c == "'" || c == '"')) {
        open.add(c);
      } else if (c == r'$' && input.startsWith(r'$((', i)) {
        open.add(r'$((');
        i += 2;
      } else if (c == r'$' && next == '(') {
        kinds[++i] = _Char.code;
        open.add(r'$(');
        wordStart = true;
        command = true;
      } else if (c == r'$' && next == '{') {
        kinds[++i] = _Char.quoted;
        open.add(r'${');
      } else if (c == '`') {
        kinds[i] = _Char.code;
        open.add('`');
        wordStart = true;
        command = true;
      }
    } else if (c == "'" || c == '"') {
      kinds[i] = _Char.quoted;
      open.add(c);
      wordStart = false;
      command = false;
    } else if (c == r'$' && next == "'" && _startsAnsiQuote(input, i)) {
      kinds[i] = _Char.quoted;
      kinds[++i] = _Char.quoted;
      open.add(r"$'");
      wordStart = false;
      command = false;
    } else if (c == r'$' && next == '{') {
      kinds[i] = _Char.quoted;
      kinds[++i] = _Char.quoted;
      open.add(r'${');
      wordStart = false;
      command = false;
    } else if (c == '#' && wordStart && !arithmetic()) {
      while (i < input.length &&
          input[i] != '\n' &&
          !(context == '`' && input[i] == '`')) {
        kinds[i++] = _Char.ignored;
      }
      i--;
    } else if (c == '\n' && heredocs.isNotEmpty && !arithmetic()) {
      i = _heredocBodies(input, i + 1, heredocs, kinds, open) - 1;
      heredocs.clear();
      wordStart = true;
      command = true;
    } else if (c == ';' &&
        (context == 'body') &&
        (next == ';' || next == '&')) {
      // «;;», «;&», «;;&»: il prossimo pattern.
      i += input.startsWith(';;&', i) ? 2 : 1;
      open
        ..removeLast()
        ..add('pattern');
      wordStart = true;
    } else {
      // Una parola che comincia al posto di comando: le parole chiave
      // lasciano il posto al comando dopo, «case» apre un case.
      if (wordStart && !' \t\n\r;&|()<>`'.contains(c)) {
        final word = _wordAt(input, i) ?? '';
        if (command && word == 'case') {
          open.add('case');
        } else if (context == 'case' && word == 'in') {
          open
            ..removeLast()
            ..add('pattern');
          i += 1;
          wordStart = true;
          continue;
        } else if (command && word == 'esac' && context == 'body') {
          open.removeLast();
        }
        command =
            _keywordsBeforeCommand.contains(word) ||
            RegExp(r'^[A-Za-z_][A-Za-z0-9_]*\+?=').hasMatch(word);
      }
      wordStart = ' \t\n\r;&|()<>`'.contains(c);
      if (';&|\n\r'.contains(c)) command = true;
      if (c == '`') {
        if (context == '`') {
          open.removeLast();
          wordStart = false;
        } else {
          open.add('`');
          command = true;
        }
      } else if (c == '(' &&
          prev == '=' &&
          RegExp(
            r'(^|[\s;&|(])[A-Za-z_][A-Za-z0-9_]*\+?=$',
          ).hasMatch(input.substring(0, i))) {
        // «x=(a b)»: un array, parole e non comandi.
        kinds[i] = _Char.quoted;
        open.add('array');
      } else if (c == '(' && next == '(' && !arithmetic()) {
        open.add(substitution ? r'$((' : '((');
        i++;
      } else if (c == '(') {
        open.add(substitution ? r'$(' : '(');
        command = true;
      } else if (c == ')') {
        // Un case lasciato aperto finisce con la parentesi che lo contiene.
        while (open.isNotEmpty &&
            const {'case', 'pattern', 'body'}.contains(open.last)) {
          open.removeLast();
        }
        if (open.isNotEmpty) {
          final closed = open.removeLast();
          // «))» chiude l'aritmetica in un colpo.
          if (closed.endsWith('((') && next == ')') i++;
          // Dopo una sostituzione la parola continua: «$(date)#» non apre
          // un commento; dopo un raggruppamento sì.
          wordStart = !closed.startsWith(r'$');
        }
      } else if (c == '<' && input.startsWith('<<<', i)) {
        i += 2;
      } else if (c == '<' && input.startsWith('<<', i) && !arithmetic()) {
        final heredoc = _heredocDelimiter(input, i + 2);
        if (heredoc != null) heredocs.add(heredoc);
        i++;
      }
    }
  }
  return kinds;
}

/// `$'` apre una virgoletta ANSI-C solo se il `$` non chiude un `$$` (il
/// pid): in `$$'x'` l'apice è un apice qualunque.
bool _startsAnsiQuote(String input, int at) {
  var start = at;
  while (start > 0 && input[start - 1] == r'$') {
    start--;
  }
  return (at - start).isEven;
}

/// Un heredoc in attesa del corpo.
class _Heredoc {
  final String delimiter;
  final bool stripTabs;

  /// Con virgolette nel delimitatore (`<<'EOF'`) il corpo è testo e basta;
  /// senza, bash espande `$(…)` e gli apici inversi.
  final bool quoted;

  const _Heredoc(this.delimiter, this.stripTabs, this.quoted);
}

/// Il delimitatore di un heredoc che comincia a [from] (dopo `<<`).
_Heredoc? _heredocDelimiter(String input, int from) {
  var i = from;
  final stripTabs = i < input.length && input[i] == '-';
  if (stripTabs) i++;
  while (i < input.length && (input[i] == ' ' || input[i] == '\t')) {
    i++;
  }
  final word = StringBuffer();
  var quoted = false;
  String? quote;
  for (; i < input.length; i++) {
    final c = input[i];
    if (quote != null) {
      if (c == quote) {
        quote = null;
      } else {
        word.write(c);
      }
    } else if (c == "'" || c == '"') {
      quote = c;
      quoted = true;
    } else if (c == r'\' && i + 1 < input.length) {
      word.write(input[++i]);
      quoted = true;
    } else if (' \t\n\r;&|()<>'.contains(c)) {
      break;
    } else {
      word.write(c);
    }
  }
  return word.isEmpty ? null : _Heredoc(word.toString(), stripTabs, quoted);
}

/// Classifica i corpi degli heredoc che cominciano a [from], uno dopo
/// l'altro, e restituisce dove riprende il codice.
///
/// Un corpo finisce alla riga col delimitatore; dentro `$(…)` anche a una
/// riga che comincia col delimitatore e una «)» (`EOF)`: bash chiude lì,
/// con un avviso). Senza nessuna delle due il corpo arriva alla fine, come
/// per bash.
int _heredocBodies(
  String input,
  int from,
  List<_Heredoc> heredocs,
  List<_Char> kinds,
  List<String> open,
) {
  final inSubstitution = open.contains(r'$(');
  var i = from;
  for (final heredoc in heredocs) {
    final bodyStart = i;
    int? bodyEnd;
    var resume = input.length;
    while (i < input.length) {
      var end = input.indexOf('\n', i);
      if (end < 0) end = input.length;
      var line = input.substring(i, end);
      var lineStart = i;
      if (heredoc.stripTabs) {
        final tabs =
            line.length - line.replaceFirst(RegExp(r'^\t+'), '').length;
        line = line.substring(tabs);
        lineStart += tabs;
      }
      if (line == heredoc.delimiter) {
        bodyEnd = i;
        for (var j = i; j < end; j++) {
          kinds[j] = _Char.ignored;
        }
        resume = end + 1;
        break;
      }
      if (inSubstitution && line.startsWith('${heredoc.delimiter})')) {
        bodyEnd = i;
        final close = lineStart + heredoc.delimiter.length;
        for (var j = i; j < close; j++) {
          kinds[j] = _Char.ignored;
        }
        resume = close;
        break;
      }
      i = end + 1;
    }
    if (bodyEnd == null) {
      // Senza la riga di chiusura bash prende tutto come corpo (con un
      // avviso): niente dopo gira.
      _classifyBody(input, bodyStart, input.length, heredoc.quoted, kinds);
      return input.length;
    }
    _classifyBody(input, bodyStart, bodyEnd, heredoc.quoted, kinds);
    i = resume;
  }
  return i > input.length ? input.length : i;
}

/// Il corpo di un heredoc fra [start] e [end]: testo, salvo le
/// sostituzioni quando il delimitatore non ha virgolette — le legge come
/// dentro le doppie.
void _classifyBody(
  String input,
  int start,
  int end,
  bool quoted,
  List<_Char> kinds,
) {
  if (quoted) {
    for (var j = start; j < end; j++) {
      kinds[j] = _Char.ignored;
    }
    return;
  }
  // Un «"» del corpo non chiude niente: al suo posto un carattere neutro,
  // della stessa lunghezza.
  final body = input.substring(start, end).replaceAll('"', '\u0001');
  final inner = _classify('"$body"');
  for (var j = start; j < end; j++) {
    final kind = inner[j - start + 1];
    kinds[j] = kind == _Char.code ? _Char.code : _Char.ignored;
  }
}

/// Parole shell: separano solo gli spazi e i ritorni a capo che sono
/// codice, e commenti e corpi degli heredoc spariscono.
List<String> _shellTokens(String input) {
  final kinds = _classify(input);
  final tokens = <String>[];
  final current = StringBuffer();
  for (var i = 0; i < input.length; i++) {
    if (kinds[i] == _Char.ignored || kinds[i] == _Char.patternEnd) continue;
    final c = input[i];
    if (kinds[i] == _Char.code && ' \t\n\r'.contains(c)) {
      if (current.isNotEmpty) {
        tokens.add(current.toString());
        current.clear();
      }
    } else {
      current.write(c);
    }
  }
  if (current.isNotEmpty) tokens.add(current.toString());
  return tokens;
}

/// I comandi di una riga come li separa bash: `;`, `&`, `|` e il ritorno a
/// capo, solo dove sono codice — il corpo di un alias «!»
/// (`'!git push -f; true'`) resta intero. Una sostituzione (`$(…)`,
/// `` `…` ``, `<(…)`) è un comando a sé e una parola `x` nel comando che la
/// contiene; una parentesi di raggruppamento (`(cmd)`) separa, e `nome()`
/// definisce una funzione, non esegue `nome`. `&` e `|` attaccati a una
/// redirezione (`2>&1`, `&>`, `>|`) non separano; dentro `[[ … ]]` separano
/// solo le sostituzioni, e un pattern di case non è un comando.
///
/// [backtickWord] è la parola che prende il posto di `` `…` ``: chi giudica
/// le teste passa `$x`, così la sostituzione resta un'espansione anche dopo
/// un wrapper (`` nice `which sudo` id ``).
List<String> _quotedSegments(String input, {String backtickWord = 'x'}) {
  final kinds = _classify(input);
  final segments = <String>[];
  final levels = [_SegmentLevel()];
  final markers = <String>[];
  for (var i = 0; i < input.length; i++) {
    final kind = kinds[i];
    if (kind == _Char.ignored) continue;
    final c = input[i];
    final level = levels.last;
    if (kind == _Char.patternEnd) {
      // La fine di un pattern di case: la testa «case x in» non è un
      // comando (il pattern è già testo); i pezzi di pipeline prima del
      // case sì.
      level
        ..hold()
        ..held.removeLast()
        ..flushHeld(segments);
      continue;
    }
    if (kind != _Char.code) {
      level.text.write(c);
      continue;
    }
    final prev = i > 0 ? input[i - 1] : '';
    final next = i + 1 < input.length ? input[i + 1] : '';
    final substitutionOpens =
        c == '`' && (markers.isEmpty || markers.last != '`') ||
        c == '(' && prev.isNotEmpty && r'$<>'.contains(prev);
    if (level.conditional) {
      if (c == ']' && next == ']') {
        level.conditional = false;
        level.text.write(']]');
        i++;
        continue;
      }
      if (!substitutionOpens) {
        level.text.write(c);
        continue;
      }
    } else if (c == '[' &&
        next == '[' &&
        i + 2 < input.length &&
        ' \t'.contains(input[i + 2]) &&
        level.atCommandStart) {
      level.conditional = true;
      level.text.write('[[');
      i++;
      continue;
    }
    if (substitutionOpens) {
      level.text.write(c == '`' ? backtickWord : 'x');
      levels.add(_SegmentLevel());
      markers.add(c);
    } else if (c == '(') {
      var j = i + 1;
      while (j < input.length && ' \t'.contains(input[j])) {
        j++;
      }
      if (j < input.length && input[j] == ')' && kinds[j] == _Char.code) {
        // «nome()»: una funzione si definisce, il nome non gira.
        level.discard();
        i = j;
        continue;
      }
      level.flush(segments);
      levels.add(_SegmentLevel());
      markers.add(c);
    } else if ((c == ')' || c == '`') && markers.isNotEmpty) {
      levels.removeLast().flush(segments);
      markers.removeLast();
    } else if (c == ')') {
      level.flush(segments);
    } else if (c == '|' && next != '|' && prev != '>' && prev != '|') {
      level.hold();
    } else if (';&|\n\r'.contains(c) &&
        !(c == '&' && (prev == '>' || prev == '<' || next == '>')) &&
        !(c == '|' && prev == '>')) {
      level.flush(segments);
    } else {
      level.text.write(c);
    }
  }
  for (final level in levels.reversed) {
    level.flush(segments);
  }
  return segments;
}

/// Un comando in costruzione, e i pezzi di pipeline chiusi da «|».
class _SegmentLevel {
  final text = StringBuffer();
  final held = <String>[];

  /// Dentro `[[ … ]]`.
  var conditional = false;

  /// Davanti c'è solo spazio o parole chiave: qui `[[` comincia un test.
  bool get atCommandStart => text
      .toString()
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .every(_keywordsBeforeCommand.contains);

  void hold() {
    held.add(text.toString());
    text.clear();
  }

  void flush(List<String> segments) {
    segments
      ..addAll(held)
      ..add(text.toString());
    discard();
  }

  void flushHeld(List<String> segments) {
    segments.addAll(held);
    held.clear();
  }

  void discard() {
    held.clear();
    text.clear();
    conditional = false;
  }
}

/// Il tetto del lavoro del giudizio git per un comando della riga (e per
/// gli alias che apre): un albero di alias «!» che si chiamano a due a due
/// raddoppia a ogni livello, e un comando costruito apposta non deve
/// fermare la guardia. Con [_shiftedWork] è il tetto delle letture spostate
/// di [escalatesPrivilege] e delle riletture di `env -S` di
/// [publishesOutward].
class _JudgeBudget {
  _JudgeBudget([this.left = 4096]);

  int left;

  /// Spende [cost]; false quando il tetto è passato.
  bool spend(int cost) => (left -= cost) >= 0;
}

/// Classifies shell commands that can destroy data or take the machine down,
/// so the embedded terminal can require an explicit confirmation before
/// executing them. Mirrors the red-flag list the AI SafetyAgent enforces for
/// chat-driven operations.
class CommandGuard {
  /// Assesses [command], considering each `;`/`&&`/`|`/newline segment
  /// separately so `ls; rm -rf /` is still caught.
  CommandCheck assess(String command) =>
      _assess(command.trim(), const [], 0, null);

  /// [gitConfig], [depth] e [budget] servono agli alias «!» di git: il
  /// comando shell dell'alias eredita la configurazione `-c` del git padre,
  /// e il giudizio ricorsivo deve fermarsi. [budget] null: un comando
  /// dell'utente, e ogni suo segmento ha il suo tetto.
  CommandCheck _assess(
    String command,
    List<_GitConfig> gitConfig,
    int depth,
    _JudgeBudget? budget,
  ) {
    if (command.isEmpty) return const CommandCheck.safe();
    final lower = command.toLowerCase();

    // Fork bomb — recognizable as a whole, before any segmentation.
    if (lower.contains(':(){')) {
      return const CommandCheck.dangerous('fork bomb');
    }
    // Writes straight to a block device, wherever they appear.
    if (RegExp(r'(>\s*|of=)/dev/(sd|nvme|hd|mmcblk)').hasMatch(lower)) {
      return const CommandCheck.dangerous('raw write to a block device');
    }

    // La lettura di bash: ogni regola, e il giudizio di git.
    var carried = gitConfig;
    for (final rawSegment in _quotedSegments(command)) {
      // `export GIT_CONFIG_PARAMETERS=…; git p`: la config passa ai
      // comandi dopo.
      carried = [...carried, ..._GitPushJudge.exported(rawSegment)];
      final tokens = _shellTokens(rawSegment.trim());
      final check =
          _rules(tokens) ??
          _GitPushJudge(
            this,
            budget ?? _JudgeBudget(),
          ).judge(tokens, carried, depth);
      if (check != null) return CommandCheck.dangerous(check);
    }

    // Il pavimento: la guardia di prima, parola per parola. Quello che
    // bloccava resta bloccato, anche dove la lettura qui sopra sbagliasse.
    final legacy = legacyCommandCheck(command);
    if (legacy.isDangerous) return legacy;
    return const CommandCheck.safe();
  }

  /// Le regole sulla prima parola del comando, dopo i wrapper.
  static String? _rules(List<String> tokens) {
    for (final (words, start) in _commandReadings(tokens)) {
      final reason = _rulesAt(words, start);
      if (reason != null) return reason;
    }
    return null;
  }

  static String? _rulesAt(List<String> tokens, int start) {
    if (start >= tokens.length) return null;
    final segment = tokens.sublist(start).join(' ').toLowerCase();
    // Il basename: `/usr/bin/rm` è `rm` — un percorso assoluto non è un
    // travestimento sufficiente.
    final word = _commandName(tokens[start]);

    // rm with recursive+force flags (combined -rf/-fr in any position).
    if (word == 'rm' &&
        RegExp(r'\s-[a-z]*(rf|fr)[a-z]*(\s|$)').hasMatch(segment)) {
      return 'recursive forced delete (rm)';
    }
    if (word == 'dd' && segment.contains('of=/dev/')) {
      return 'dd onto a device';
    }
    if (word.startsWith('mkfs')) return 'filesystem format (mkfs)';
    if (const {'shutdown', 'reboot', 'poweroff', 'halt'}.contains(word)) {
      return 'system power command';
    }
    if (RegExp(r'^chmod\s+-r\s+777\s+/\s*$').hasMatch(segment)) {
      return 'recursive 777 on root';
    }
    return null;
  }
}

/// Una voce di configurazione git vista nel comando. [value] null: c'è ma
/// da qui non si legge (`--config-env`). La chiave è in minuscolo: per git
/// sezione e nome non distinguono le maiuscole.
class _GitConfig {
  final String key;
  final String? value;
  final bool _unreadable;

  _GitConfig(String key, this.value)
    : key = key.toLowerCase(),
      _unreadable = false;

  /// Configurazione che la guardia non può leggere: un file indicato
  /// dall'ambiente (`GIT_CONFIG_GLOBAL=…`, `HOME=…`) o un
  /// GIT_CONFIG_PARAMETERS che non si decifra. Può definire alias e refspec
  /// che qui non si vedono.
  const _GitConfig.unreadable() : key = '', value = null, _unreadable = true;

  /// `name=value` come lo prende `git -c`: senza «=» vale true.
  factory _GitConfig.parse(String pair) {
    final eq = pair.indexOf('=');
    if (eq < 0) return _GitConfig(pair, 'true');
    return _GitConfig(pair.substring(0, eq), pair.substring(eq + 1));
  }

  /// Anche `include.path` e `includeIf.*.path` indicano un file.
  bool get isUnreadable => _unreadable || key.startsWith('include');
}

/// Il giudizio di `git push`, letto come lo legge git.
///
/// La regola di prima («comincia con git push e contiene -f») si aggirava
/// con quello che git stesso offre: opzioni globali prima del sottocomando
/// (`git -C . push -f`), il percorso dell'eseguibile, `--force-with-lease`,
/// le opzioni lunghe abbreviate (`--force-w`, `--mirr`), il «+» del refspec,
/// gli alias in linea o salvati con `git config`, la configurazione
/// dall'ambiente, l'autocorrezione. Tutto provato su git 2.53 contro un
/// remoto locale.
///
/// Quello che resta fuori: la configurazione già salvata nel repo o in
/// `~/.gitconfig` (un alias scritto con `git config` qui si blocca, uno
/// scritto a mano nel file no), e i comandi che la shell costruisce da sé
/// (`bash -c`, `eval`, `$G push`), che valgono per ogni regola della
/// guardia.
class _GitPushJudge {
  _GitPushJudge(this._guard, this._budget);

  final CommandGuard _guard;
  final _JudgeBudget _budget;

  static const _maxDepth = 16;
  static const _force = 'git force push';
  static const _delete = 'git push deleting remote refs';
  static const _forcedConfig = 'git config making every push forced';
  static const _mirrorRemote = 'git remote added as a push mirror';
  static const _tooDeep = 'git alias chain too deep to judge';
  static const _tooLarge = 'git alias tree too large to judge';
  static const _unreadablePush =
      'git push with configuration that cannot be read here '
      '(a config file from HOME, XDG_CONFIG_HOME, GIT_CONFIG_* or '
      'include.path: push without it)';
  static const _unreadableAlias =
      'git alias from configuration that cannot be read here';
  static const _environmentAlias = 'git alias from the environment';
  static const _sectionRename =
      'git config turning a section into aliases or remotes';
  static const _editedConfig = 'git config edited in an editor';

  /// I sottocomandi che git esegue prima di qualunque alias: un alias con
  /// lo stesso nome è ignorato (`git --list-cmds=builtins`, git 2.53).
  static final _builtins =
      ('add am annotate apply archive backfill bisect blame branch bugreport '
              'bundle cat-file check-attr check-ignore check-mailmap '
              'check-ref-format checkout checkout--worker checkout-index '
              'cherry cherry-pick clean clone column commit commit-graph '
              'commit-tree config count-objects credential credential-cache '
              'credential-cache--daemon credential-store describe diagnose '
              'diff diff-files diff-index diff-pairs diff-tree difftool '
              'fast-export fast-import fetch fetch-pack fmt-merge-msg '
              'for-each-ref for-each-repo format-patch fsck fsck-objects '
              'fsmonitor--daemon gc get-tar-commit-id grep hash-object help '
              'hook index-pack init init-db interpret-trailers last-modified '
              'log ls-files ls-remote ls-tree mailinfo mailsplit maintenance '
              'merge merge-base merge-file merge-index merge-ours '
              'merge-recursive merge-recursive-ours merge-recursive-theirs '
              'merge-subtree merge-tree mktag mktree multi-pack-index mv '
              'name-rev notes pack-objects pack-redundant pack-refs patch-id '
              'pickaxe prune prune-packed pull push range-diff read-tree '
              'rebase receive-pack reflog refs remote remote-ext remote-fd '
              'repack replace replay repo rerere reset restore rev-list '
              'rev-parse revert rm send-pack shortlog show show-branch '
              'show-index show-ref sparse-checkout stage stash status '
              'stripspace submodule--helper switch symbolic-ref tag '
              'unpack-file unpack-objects update-index update-ref '
              'update-server-info upload-archive upload-archive--writer '
              'upload-pack var verify-commit verify-pack verify-tag version '
              'whatchanged worktree write-tree')
          .split(' ')
          .toSet();

  /// I `git-*` eseguibili che git installa in `git --exec-path`: git li
  /// trova prima di guardare gli alias. Solo gli eseguibili — `sh-setup`,
  /// `mergetool--lib` sono librerie, `scalar` non ha il prefisso, e un alias
  /// con quei nomi gira (provato).
  static final _shipped =
      ('daemon difftool--helper filter-branch http-backend http-fetch '
              'http-push imap-send instaweb merge-octopus merge-one-file '
              'merge-resolve mergetool quiltimport remote-ftp remote-ftps '
              'remote-http remote-https request-pull shell sh-i18n--envsubst '
              'submodule subtree web--browse')
          .split(' ')
          .toSet();

  /// I sottocomandi che scrivono ref su un remoto.
  static const _pushLike = {'push', 'send-pack', 'http-push'};

  /// Le opzioni globali col valore separato (`--git-dir .git`).
  static const _globalValueOptions = {
    '-C',
    '--git-dir',
    '--work-tree',
    '--namespace',
    '--attr-source',
  };

  /// Le opzioni di push col valore separato: il valore non è un refspec.
  static const _pushValueOptions = {
    'push-option',
    'repo',
    'receive-pack',
    'exec',
  };

  /// git accetta un prefisso non ambiguo: «--force-w» è --force-with-lease.
  /// --force-if-includes manca di proposito: senza --force-with-lease non
  /// fa niente (provato).
  static const _forceOptions = ['force', 'force-with-lease', 'mirror'];
  static const _deleteOptions = ['delete', 'prune'];

  /// Le forme di `git config` che leggono o tolgono soltanto.
  static const _configReads = {
    '--get',
    '--get-all',
    '--get-regexp',
    '--get-urlmatch',
    '--get-color',
    '--get-colorbool',
    '--unset',
    '--unset-all',
    '--list',
    '-l',
    '--remove-section',
  };
  static const _configReadVerbs = {'get', 'unset', 'list', 'remove-section'};

  /// Il motivo per cui il comando in [rawTokens] pubblica forzando, cancella
  /// ref remoti o prepara un push forzato per dopo (alias, config), o null.
  String? judge(List<String> rawTokens, List<_GitConfig> inherited, int depth) {
    final tokens = _withoutRedirections(rawTokens);
    final env = _configFromAssignments(tokens.takeWhile((t) => !_isGit(t)));
    for (final (words, start) in _commandReadings(tokens)) {
      if (start >= words.length || !_isGit(words[start])) continue;
      final reason = _judgeGit(
        words.skip(start + 1).map(_bareWord).toList(),
        [...inherited, ...env],
        depth,
        const {},
      );
      if (reason != null) return reason;
    }
    return null;
  }

  /// La config che un segmento lascia ai comandi dopo: `export A=…`, o
  /// assegnamenti da soli (`HOME=/tmp/x` cambia una variabile già
  /// esportata).
  static List<_GitConfig> exported(String rawSegment) {
    final tokens = _shellTokens(rawSegment.trim());
    if (tokens.isEmpty) return const [];
    final head = _bareWord(tokens.first);
    if (const {'export', 'declare', 'typeset'}.contains(head)) {
      return _configFromAssignments(tokens.skip(1));
    }
    if (tokens.every(_assignment.hasMatch)) {
      return _configFromAssignments(tokens);
    }
    return const [];
  }

  /// [args] dopo `git`, con le maiuscole: `-C <dir>` non è `-c <chiave>`.
  String? _judgeGit(
    List<String> args,
    List<_GitConfig> config,
    int depth,
    Set<String> aliasesSeen,
  ) {
    if (depth > _maxDepth) return _tooDeep;
    if (!_budget.spend(1)) return _tooLarge;
    final local = [...config];
    var i = 0;
    while (i < args.length) {
      final arg = args[i];
      if (arg == '-c') {
        // «-c chiave» senza «=» vale chiave=true (provato con
        // remote.origin.mirror).
        if (i + 1 < args.length) local.add(_GitConfig.parse(args[i + 1]));
        i += 2;
      } else if (arg.startsWith('--config-env')) {
        // Il valore viene da una variabile d'ambiente: la chiave si vede,
        // il valore no.
        final String pair;
        if (arg.contains('=')) {
          pair = arg.substring(arg.indexOf('=') + 1);
        } else {
          pair = i + 1 < args.length ? args[++i] : '';
        }
        local.add(_GitConfig(pair.split('=').first, null));
        i++;
      } else if (_globalValueOptions.contains(arg)) {
        i += 2;
      } else if (arg.startsWith('-')) {
        i++;
      } else {
        break;
      }
    }
    if (i >= args.length) return null;

    final sub = args[i].toLowerCase();
    final rest = args.sublist(i + 1);
    final lowerRest = [for (final arg in rest) arg.toLowerCase()];
    if (_pushLike.contains(sub)) return _judgePush(lowerRest, local);
    if (sub == 'config') return _judgeConfigWrite(rest, local, depth);
    if (sub == 'remote') return _judgeRemote(lowerRest);
    // Un alias che ombreggia un comando git è ignorato: si giudica il
    // comando, e gli altri non pubblicano niente.
    if (_isCommand(sub)) return null;

    final alias = _last(local, 'alias.$sub');
    if (alias != null) {
      // git rifiuta i cicli di alias («alias loop detected»).
      if (aliasesSeen.contains(sub)) return null;
      final value = alias.value;
      if (value == null) return _environmentAlias;
      if (!_budget.spend(1)) return _tooLarge;
      if (value.startsWith('!')) {
        return _judgeShell(
          '${value.substring(1)} ${rest.join(' ')}',
          local,
          depth,
        );
      }
      return _judgeGit(
        [..._shellTokens(value).map(_bareWord), ...rest],
        local,
        depth + 1,
        {...aliasesSeen, sub},
      );
    }

    // Un nome sconosciuto con l'autocorrezione accesa gira come il comando
    // più simile: «psuh -f» è push -f. A pari merito git non corregge, ma
    // qui manca il punteggio zero che help.c dà ai prefissi dei comandi
    // comuni: un pari si giudica quindi come se girasse ciascuno.
    if (_autocorrects(local)) {
      for (final target in _autocorrectTargets(sub, local)) {
        if (!_budget.spend(16)) return _tooLarge;
        final reason = _judgeGit(
          [target, ...rest],
          local,
          depth + 1,
          aliasesSeen,
        );
        if (reason != null) return reason;
      }
    }
    // Un comando non installato (git lfs senza git-lfs) lo trova un alias
    // del file che non si legge: provato, forced update.
    if (local.any((c) => c.isUnreadable)) return _unreadableAlias;
    return null;
  }

  String? _judgePush(List<String> args, List<_GitConfig> config) {
    String? risk;
    for (final entry in config) {
      final key = entry.key;
      final value = entry.value;
      final refs =
          key.startsWith('remote.') &&
          (key.endsWith('.push') || key.endsWith('.mirror'));
      if (entry.isUnreadable || (refs && value == null)) {
        risk ??= _unreadablePush;
      } else if (value != null && _forcesEveryPush(key, value)) {
        risk ??= _force;
      }
    }

    // La prova a secco mostra la forzatura e non la applica; vale l'ultima
    // fra --dry-run e --no-dry-run.
    var dryRun = false;
    var afterDashDash = false;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (!afterDashDash && arg == '--') {
        afterDashDash = true;
      } else if (!afterDashDash && arg.startsWith('--')) {
        final name = arg.substring(2).split('=').first;
        if (name.length >= 2 && 'dry-run'.startsWith(name)) {
          dryRun = true;
        } else if (name.length >= 3 && 'no-dry-run'.startsWith(name)) {
          dryRun = false;
        } else if (_forceOptions.any((o) => o.startsWith(name))) {
          risk ??= _force;
        } else if (_deleteOptions.any((o) => o.startsWith(name))) {
          risk ??= _delete;
        } else if (!arg.contains('=') &&
            name.isNotEmpty &&
            _pushValueOptions.any((o) => o.startsWith(name))) {
          // «--push-opt +x»: anche le abbreviate prendono il valore.
          i++;
        }
      } else if (!afterDashDash && arg.startsWith('-') && arg.length > 1) {
        // «-fu», «-qf»: le corte si raggruppano; «-o» prende il resto del
        // gruppo, o la parola dopo. Un carattere che non è un'opzione
        // chiude il gruppo: niente «n» presa da quello che segue.
        for (var c = 1; c < arg.length; c++) {
          final flag = arg[c];
          if (!RegExp('[a-z0-9]').hasMatch(flag)) break;
          if (flag == 'n') dryRun = true;
          if (flag == 'f') risk ??= _force;
          if (flag == 'd') risk ??= _delete;
          if (flag == 'o') {
            if (c == arg.length - 1) i++;
            break;
          }
        }
      } else if (arg.startsWith('+')) {
        risk ??= _force;
      } else if (arg.startsWith(':') && arg.length > 1) {
        // «:feature» cancella feature sul remoto; «:» da solo è il push
        // dei rami corrispondenti.
        risk ??= _delete;
      }
    }
    return dryRun ? null : risk;
  }

  /// `git config` che salva un alias o un refspec forzato: oggi non forza
  /// niente, domani «git pf» sì, e lì la guardia non lo vede più.
  String? _judgeConfigWrite(
    List<String> args,
    List<_GitConfig> config,
    int depth,
  ) {
    final lower = [for (final arg in args) arg.toLowerCase()];
    if (lower.any(_configReads.contains)) return null;
    final positional = lower.where((a) => !a.startsWith('-')).toList();
    final verb = positional.isEmpty ? '' : positional.first;
    if (_configReadVerbs.contains(verb)) return null;

    // «--rename-section foo alias» trasforma foo.pf in alias.pf (provato).
    final renameAt = lower.indexOf('--rename-section');
    final renamed = renameAt >= 0 && renameAt + 2 < lower.length
        ? lower[renameAt + 2]
        : verb == 'rename-section' && positional.length > 2
        ? positional[2]
        : null;
    if (renamed != null) {
      return renamed == 'alias' || renamed.startsWith('remote')
          ? _sectionRename
          : null;
    }
    if (lower.contains('--edit') || lower.contains('-e') || verb == 'edit') {
      return _editedConfig;
    }

    for (var i = 0; i + 1 < args.length; i++) {
      final key = lower[i];
      final value = args[i + 1];
      if (key.startsWith('alias.')) {
        // Un alias che ombreggia un comando git non gira mai.
        if (_isCommand(key.substring('alias.'.length))) continue;
        final reason = value.startsWith('!')
            ? _judgeShell(value.substring(1), config, depth)
            : _judgeGit(
                _shellTokens(value).map(_bareWord).toList(),
                config,
                depth + 1,
                const {},
              );
        if (reason != null) return 'git alias: $reason';
      }
      if (_forcesEveryPush(key, value)) return _forcedConfig;
    }
    return null;
  }

  /// `git remote add --mirror=push` salva `remote.<nome>.mirror=true`, come
  /// `git config` (provato); `--mirror` da solo vale fetch e push.
  static String? _judgeRemote(List<String> args) {
    final positional = args.where((a) => !a.startsWith('-'));
    if (positional.isEmpty || positional.first != 'add') return null;
    for (final arg in args) {
      if (!arg.startsWith('--')) continue;
      final parts = arg.substring(2).split('=');
      if (parts.first.isNotEmpty && 'mirror'.startsWith(parts.first)) {
        if (parts.length == 1 || parts[1] != 'fetch') return _mirrorRemote;
      }
    }
    return null;
  }

  /// Un alias «!» è shell: lo giudica la guardia intera, con la config del
  /// git padre che i git figli ereditano.
  String? _judgeShell(String shell, List<_GitConfig> config, int depth) =>
      _guard._assess(shell.trim(), config, depth + 1, _budget).reason;

  /// La config che fa forzare ogni push: un refspec col «+» o mirror.
  static bool _forcesEveryPush(String key, String value) =>
      key.startsWith('remote.') &&
      ((key.endsWith('.push') && value.trimLeft().startsWith('+')) ||
          (key.endsWith('.mirror') && _gitBool(value)));

  static bool _isGit(String token) => _commandName(token) == 'git';

  static bool _isCommand(String name) =>
      _builtins.contains(name) || _shipped.contains(name);

  /// Le parole senza le redirezioni: «-q>/dev/null» è -q, «push>out» è push,
  /// «2>&1» sparisce, e «> out» si porta via anche out.
  static List<String> _withoutRedirections(List<String> tokens) {
    final words = <String>[];
    var targetNext = false;
    for (final token in tokens) {
      if (targetNext) {
        targetNext = false;
        continue;
      }
      final kinds = _classify(token);
      var at = -1;
      for (var i = 0; i < token.length && at < 0; i++) {
        if (kinds[i] == _Char.code && '<>'.contains(token[i])) at = i;
      }
      if (at < 0) {
        words.add(token);
        continue;
      }
      final word = token.substring(0, at);
      // «2>», «&>»: il numero è del redirect, non una parola.
      if (!RegExp(r'^[0-9]*&?$').hasMatch(word)) words.add(word);
      var end = at;
      while (end < token.length && '<>&|'.contains(token[end])) {
        end++;
      }
      targetNext = end == token.length;
    }
    return words;
  }

  /// I comandi in cui git corregge [typo] (help.c): i più vicini, o nessuno
  /// se nessuno è abbastanza vicino.
  static Set<String> _autocorrectTargets(String typo, List<_GitConfig> config) {
    final candidates = {
      ..._builtins,
      ..._shipped,
      for (final entry in config)
        if (entry.key.startsWith('alias.'))
          entry.key.substring('alias.'.length),
    };
    var best = 1 << 30;
    final winners = <String>{};
    for (final name in candidates) {
      final distance = _gitDistance(typo, name);
      if (distance < best) {
        best = distance;
        winners
          ..clear()
          ..add(name);
      } else if (distance == best) {
        winners.add(name);
      }
    }
    // SIMILAR_ENOUGH di help.c: distanza + 1 sotto 7.
    return best + 1 < 7 ? winners : const {};
  }

  /// La distanza di levenshtein.c coi pesi di help.c: scambio 0,
  /// sostituzione 2, inserimento 1, cancellazione 3.
  static int _gitDistance(String from, String to) {
    const swap = 0, substitution = 2, insertion = 1, deletion = 3;
    var row0 = List<int>.filled(to.length + 1, 0);
    var row1 = List<int>.generate(to.length + 1, (j) => j * insertion);
    var row2 = List<int>.filled(to.length + 1, 0);
    for (var i = 0; i < from.length; i++) {
      row2[0] = (i + 1) * deletion;
      for (var j = 0; j < to.length; j++) {
        var cost = row1[j] + (from[i] == to[j] ? 0 : substitution);
        if (i > 0 &&
            j > 0 &&
            from[i - 1] == to[j] &&
            from[i] == to[j - 1] &&
            cost > row0[j - 1] + swap) {
          cost = row0[j - 1] + swap;
        }
        if (cost > row1[j + 1] + deletion) cost = row1[j + 1] + deletion;
        if (cost > row2[j] + insertion) cost = row2[j] + insertion;
        row2[j + 1] = cost;
      }
      final spare = row0;
      row0 = row1;
      row1 = row2;
      row2 = spare;
    }
    return row1[to.length];
  }

  static bool _autocorrects(List<_GitConfig> config) {
    final setting = _last(config, 'help.autocorrect');
    if (setting == null) return false;
    final value = setting.value?.toLowerCase();
    return value == null ||
        !const {'0', 'false', 'no', 'off', 'never', 'show'}.contains(value);
  }

  /// L'ultima voce con [key]: in git vince l'ultima `-c`.
  static _GitConfig? _last(List<_GitConfig> config, String key) {
    for (final entry in config.reversed) {
      if (entry.key == key) return entry;
    }
    return null;
  }

  /// Il booleano di git (git_config_bool): false solo le parole del no e
  /// lo zero, in qualunque base; ogni altro valore è true. Un valore che
  /// git rifiuta conta true: git si ferma, e la guardia non sbaglia per
  /// difetto.
  static bool _gitBool(String value) {
    final lower = value.toLowerCase();
    return !const {'', 'false', 'no', 'off'}.contains(lower) &&
        !RegExp(r'^[+-]?(0x0+|0+)[kmg]?$').hasMatch(lower);
  }

  /// La config che arriva dall'ambiente, dagli assegnamenti prima di git:
  /// GIT_CONFIG_PARAMETERS è quello che `git -c` passa ai git figli.
  static List<_GitConfig> _configFromAssignments(Iterable<String> tokens) {
    final keys = <String, String>{};
    final values = <String, String>{};
    final config = <_GitConfig>[];
    for (final token in tokens) {
      final match = _assignment.firstMatch(token);
      if (match == null) continue;
      final name = match[1]!;
      final value = _unshell(match[2]!);
      if (name == 'GIT_CONFIG_PARAMETERS') {
        config.addAll(_configParameters(value));
      } else if (name.startsWith('GIT_CONFIG_KEY_')) {
        keys[name.substring('GIT_CONFIG_KEY_'.length)] = value;
      } else if (name.startsWith('GIT_CONFIG_VALUE_')) {
        values[name.substring('GIT_CONFIG_VALUE_'.length)] = value;
      } else if (const {
        'GIT_CONFIG_GLOBAL',
        'GIT_CONFIG_SYSTEM',
        'HOME',
        'XDG_CONFIG_HOME',
      }.contains(name)) {
        // /dev/null o vuoto: nessuna config, meno di un git qualunque; e
        // un HOME="$HOME" la lascia dov'è. GIT_CONFIG da solo lo legge
        // `git config`, non push (provato).
        if (value.isNotEmpty &&
            value != '/dev/null' &&
            !_staysPut(name, value)) {
          config.add(const _GitConfig.unreadable());
        }
      }
    }
    for (final entry in keys.entries) {
      config.add(_GitConfig(entry.value, values[entry.key]));
    }
    return config;
  }

  /// I valori che lasciano la configurazione dov'è già: `HOME="$HOME"`,
  /// `XDG_CONFIG_HOME="$HOME/.config"`, `GIT_CONFIG_GLOBAL=~/.gitconfig`.
  static bool _staysPut(String name, String value) {
    const home = r'(\$HOME|\$\{HOME(:?[-=][^}]*)?\})';
    return switch (name) {
      'HOME' => RegExp('^$home\$').hasMatch(value),
      'XDG_CONFIG_HOME' => RegExp('^($home|~)/\\.config/?\$').hasMatch(value),
      'GIT_CONFIG_GLOBAL' => RegExp(
        '^($home|~)/\\.gitconfig\$',
      ).hasMatch(value),
      _ => false,
    };
  }

  /// `'alias.p'='push -f' 'core.pager'='cat'`, e il vecchio `'k=v'`.
  static List<_GitConfig> _configParameters(String value) {
    final pairs = RegExp(r"'([^']*)'(?:='([^']*)')?").allMatches(value);
    if (pairs.isEmpty) {
      return value.trim().isEmpty ? const [] : const [_GitConfig.unreadable()];
    }
    return [
      for (final pair in pairs)
        pair[2] != null
            ? _GitConfig(pair[1]!, pair[2])
            : _GitConfig.parse(pair[1]!),
    ];
  }

  /// Toglie lo strato di virgolette shell attorno a un valore.
  static String _unshell(String value) {
    if (value.length >= 2) {
      final first = value[0];
      if ((first == '"' || first == "'") && value.endsWith(first)) {
        return value.substring(1, value.length - 1);
      }
    }
    return value;
  }
}
