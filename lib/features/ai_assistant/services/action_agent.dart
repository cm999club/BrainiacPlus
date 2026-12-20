import '../../automation/services/schedule_parser.dart';
import '../models/agent_task.dart';

/// Maps user intents to concrete [AgentAction]s executable within the app.
class ActionAgent {
  static const String id = 'action';
  // Intent keyword → (domain, action-id, label)
  static const _actionMap = <String, List<List<String>>>{
    'dashboard': [
      ['dashboard', 'open_dashboard', 'Open Dashboard'],
      ['dashboard', 'refresh_metrics', 'Refresh System Metrics'],
    ],
    'metrics': [
      ['dashboard', 'refresh_metrics', 'Refresh System Metrics'],
    ],
    'cpu': [
      ['dashboard', 'show_cpu', 'Show CPU Details'],
    ],
    'processore': [
      ['dashboard', 'show_cpu', 'Show CPU Details'],
    ],
    'ram': [
      ['dashboard', 'show_ram', 'Show RAM Details'],
    ],
    'memoria': [
      ['dashboard', 'show_ram', 'Show RAM Details'],
    ],
    'disk': [
      ['dashboard', 'show_disk', 'Show Disk Details'],
    ],
    'disco': [
      ['dashboard', 'show_disk', 'Show Disk Details'],
    ],
    'gpu': [
      ['dashboard', 'show_gpu', 'Show GPU Metrics'],
    ],
    'terminal': [
      ['terminal', 'open_terminal', 'Open Terminal'],
    ],
    'shell': [
      ['terminal', 'open_terminal', 'Open Terminal'],
    ],
    'install': [
      ['packages', 'open_packages', 'Open Package Manager'],
    ],
    'package': [
      ['packages', 'open_packages', 'Open Package Manager'],
    ],
    'apt': [
      ['packages', 'open_packages', 'Open Package Manager'],
    ],
    'pacchett': [
      ['packages', 'open_packages', 'Open Package Manager'],
    ],
    // La suite ArtCraft. Non i nomi delle singole app: aprirne una è un
    // lavoro per l'agente, il chip serve a chi cerca la pagina.
    'app creativ': [
      ['craft_apps', 'open_craft_apps', 'Apri le app creative'],
    ],
    'craft': [
      ['craft_apps', 'open_craft_apps', 'Apri le app creative'],
    ],
    'automation': [
      ['automation', 'open_automation', 'Apri le automazioni'],
      ['automation', 'new_task', 'Nuova automazione'],
    ],
    'automazion': [
      ['automation', 'open_automation', 'Apri le automazioni'],
      ['automation', 'new_task', 'Nuova automazione'],
    ],
    'schedule': [
      ['automation', 'new_task', 'Nuova automazione'],
    ],
    'pianifica': [
      ['automation', 'new_task', 'Nuova automazione'],
    ],
    'file': [
      ['file_manager', 'open_file_manager', 'Open File Manager'],
    ],
    'folder': [
      ['file_manager', 'open_file_manager', 'Open File Manager'],
    ],
    'cartella': [
      ['file_manager', 'open_file_manager', 'Open File Manager'],
    ],
    'settings': [
      ['settings', 'open_settings', 'Open Settings'],
    ],
    'impostazion': [
      ['settings', 'open_settings', 'Open Settings'],
    ],
    'ollama': [
      ['settings', 'open_ai_settings', 'Configure Ollama Settings'],
    ],
    'ai': [
      ['ai_assistant', 'open_chat', 'Open AI Assistant Chat'],
    ],
    'chat': [
      ['ai_assistant', 'open_chat', 'Open AI Assistant Chat'],
    ],
    'backup': [
      ['automation', 'new_backup_task', 'Automazione di backup'],
    ],
    // «instagram» e «facebook» proponevano «Open Instagram/Facebook
    // Automation», che portava alle automazioni: nessuna delle due esiste.
  };

  /// L'istruzione che il chip «Automazione di backup» mette nell'editor:
  /// concreta, e senza cancellare niente. L'editor la mostra prima di
  /// creare, e si cambia lì.
  ///
  /// Dice dove vanno gli archivi e quanti sono troppi: pianificata ogni
  /// giorno, prima ne aggiungeva uno a progetto per sempre, senza un posto
  /// e senza un limite. Il limite non si applica da solo (sarebbe
  /// cancellare): lo segnala, e decidi tu.
  static const backupInstruction =
      'Fai un backup dei progetti nel workspace: per ognuno crea un archivio '
      '.tar.gz con la data di oggi nel nome, nella cartella backups del '
      'workspace, senza le cartelle che si rigenerano (build, node_modules, '
      '.dart_tool). Se l\'archivio di oggi c\'è già, non rifarlo. Dimmi dove '
      'sono, quanto pesano e quanto occupa in tutto la cartella backups. Non '
      'cancellare niente: se un progetto ha più di 7 archivi, dimmi quali '
      'toglieresti.';

  /// Il nome che va con [backupInstruction].
  static const backupName = 'Backup dei progetti';

  /// Cosa deve fare, quando la richiesta chiede di crearne una e lo dice
  /// dopo «automazione che…» o «automazione per…» («crea un'automazione che
  /// ogni sera mi riassume le email» → «Mi riassume le email»); null
  /// altrimenti.
  ///
  /// Prudente apposta. Conta solo chi chiede di crearla: un imperativo che
  /// regge direttamente l'automazione («crea un'automazione che…», «fammi
  /// un'automazione per…»), «puoi»/«potresti» seguiti da un verbo che crea,
  /// «vorrei»/«mi serve» seguiti dall'automazione. Prima bastava cominciare
  /// con «puoi» o «voglio» e dire «automazione che» più avanti: «voglio
  /// cancellare l'automazione che controlla il disco» apriva l'editor con
  /// l'istruzione «Controlla il disco». E la frase intera non si consegna
  /// mai: «crea un'automazione…» data all'agente gli farebbe creare
  /// un'automazione.
  ///
  /// Il quando che lo [ScheduleParser] capisce esce dall'istruzione, perché
  /// sta nel cron: prima «ogni mattina alle 8 controlla i test» arrivava
  /// così all'agente che parte alle 8, come se toccasse a lui pianificarla.
  /// Un quando che il parser non capisce resta dov'è, o si perderebbe; e se
  /// resta solo un quando («per ogni lunedì alle 9»), l'istruzione non c'è
  /// e l'editor la chiede.
  static String? instructionFrom(String input) =>
      _createRequestOf(input)?.instruction;

  /// Il nome, quando la richiesta che ne crea una lo dice («crea
  /// un'automazione chiamata «Guardia del disco» che…»); null altrimenti, e
  /// lo propone l'editor dall'istruzione.
  static String? nameFrom(String input) => _createRequestOf(input)?.name;

  static ({String? instruction, String? name})? _createRequestOf(String input) {
    final match = _createRequest.firstMatch(input.trim());
    if (match == null) return null;
    final quoted = match.namedGroup('quoted') ?? match.namedGroup('name');
    final name = quoted == null ? null : _tidy(quoted);

    var via = match.namedGroup('via')!.toLowerCase();
    var text = match.namedGroup('what')!;
    final cron = ScheduleParser().tryParse(input);
    if (cron != null) {
      // L'ora esce solo se il cron l'ha presa: «ogni ora … alle 15» parte
      // ogni ora, e «alle 15» resta a dire cosa fare.
      final fixedHour = RegExp(r'^\d+$').hasMatch(cron.split(' ')[1]);
      text = _withoutSchedule(text, clock: fixedHour);
    }
    text = _tidy(text);
    // «per ogni lunedì alle 9 che controlla i test»: tolto il quando, è
    // «che» a reggere quello che resta.
    final che = RegExp(r'^che\s+', caseSensitive: false).firstMatch(text);
    if (che != null) {
      via = 'che';
      text = text.substring(che.end);
    }

    final String? instruction;
    if (text.length < 3 || _isOnlyWhen(text)) {
      instruction = null;
    } else if (via == 'per' && !_startsWithInfinitive(text)) {
      // «Per» con un nome («un'automazione per il backup») dice di cosa si
      // occupa, non cosa fare: «Il backup» non è un'istruzione.
      instruction = null;
    } else {
      instruction = '${text[0].toUpperCase()}${text.substring(1)}';
    }
    return (
      instruction: instruction,
      name: name == null || name.isEmpty ? null : name,
    );
  }

  /// Una richiesta di crearne una: chi chiede, l'automazione (con il nome,
  /// se lo dice), e dopo «che»/«per» cosa deve fare.
  static final _createRequest = RegExp(
    // Un saluto o una cortesia davanti non cambia la richiesta.
    r'^(?:(?:per\s+favore|ehi|ciao|senti|allora|ok|okay)[\s,!.]+)*'
    r'(?:'
    // L'imperativo che regge l'automazione: «crea», «fammi», «imposta»…
    r'(?:crea|creami|fa|fai|fammi|imposta|impostami|programma|programmami|'
    r'pianifica|pianificami|aggiungi|aggiungimi|prepara|preparami)'
    // Una domanda che chiede di crearla: «puoi creare», «mi potresti fare».
    r'|(?:mi\s+)?(?:puoi|potresti|riesci\s+a|sapresti)\s+(?:mi\s+)?'
    r'(?:creare|crearmi|fare|farmi|impostare|impostarmi|programmare|'
    r'programmarmi|pianificare|pianificarmi|aggiungere|aggiungermi|'
    r'preparare|prepararmi)'
    // Un desiderio con l'automazione subito dopo: «vorrei un'automazione»,
    // «voglio creare un'automazione».
    r'|(?:vorrei|voglio|mi\s+serve|mi\s+servirebbe|ho\s+bisogno\s+di|'
    r'avrei\s+bisogno\s+di)'
    r'(?:\s+(?:creare|fare|impostare|programmare|pianificare|aggiungere|'
    r'preparare))?'
    // E in inglese, come le chiavi qui sopra.
    r'|(?:(?:can|could|would)\s+you\s+)?(?:please\s+)?'
    r'(?:create|make|set\s+up|add|schedule)(?:\s+me)?'
    r')\s+'
    // Un'automazione sola: «le automazioni che…» parla di quelle che ci
    // sono già.
    r"(?:(?:un['’]|una\s+|un\s+|l['’]|an\s+|a\s+|the\s+)\s*)?"
    r'(?:(?:nuova|altra|new)\s+)?'
    r'(?:automazione|automation)'
    r'(?:\s+(?:chiamata|di\s+nome|dal\s+nome|named|called)\s+'
    r'(?:[«"“](?<quoted>[^»"”]+)[»"”]|(?<name>\S+(?:\s+\S+){0,4}?)))?'
    r'\s*,?\s+(?<via>che|per|that|to|which)[\s,]+(?<what>.+)$',
    caseSensitive: false,
    dotAll: true,
    unicode: true,
  );

  /// I quando che lo [ScheduleParser] capisce, scritti come li legge lui:
  /// quello che dicono è già nel cron. Un quando nuovo nel parser va
  /// aggiunto anche qui (lo controlla il test «ogni quando che lo
  /// ScheduleParser capisce esce dall'istruzione»).
  ///
  /// Con la preposizione che li lega, se c'è: «alle 7 di ogni mattina
  /// scarica le notizie» lasciava «Di scarica le notizie».
  static final _scheduleWords = <RegExp>[
    for (final pattern in const [
      r'(?:ogni|every)\s+\d{1,2}\s+(?:minut[oi]|minutes?|min)',
      r'(?:ogni|every)\s+\d{1,2}\s+(?:ore|hours?)',
      r'ogni\s+ora|every\s+hour',
      r'ogni\s+minuto|every\s+minute',
      r'due\s+volte\s+al\s+giorno|twice\s+a\s+day',
      r'(?:ogni|every)\s+(?:luned[iì]|marted[iì]|mercoled[iì]|gioved[iì]|'
          r'venerd[iì]|sabato|domenica|monday|tuesday|wednesday|thursday|'
          r'friday|saturday|sunday)',
      r'ogni\s+giorno|tutti\s+i\s+giorni|every\s+day|daily',
      r'ogni\s+mattina|tutte\s+le\s+mattine|every\s+morning|'
          r'ogni\s+pomeriggio|every\s+afternoon|ogni\s+sera|'
          r'tutte\s+le\s+sere|every\s+evening|every\s+night|ogni\s+notte|'
          r'tutte\s+le\s+notti',
    ])
      _scheduleWord(pattern),
  ];

  /// L'ora del quando: il parser prende la prima.
  static final _clockWords = _scheduleWord(
    r'(?:alle(?:\s+ore)?|at)\s+\d{1,2}(?:[:.]\d{2})?(?:\s*(?:am|pm))?',
  );

  static RegExp _scheduleWord(String pattern) => _words(
    r'(?:(?:di|del|della|dei|delle|a|al|alla|ad|per|on)\s+)?'
    '(?:$pattern)',
  );

  /// Parole del tempo, e quelle che le legano: tolte tutte, se non resta
  /// niente la frase diceva solo quando («stasera alle 21», «domani
  /// mattina», «parte ogni mattina alle 8»).
  static final _whenOnlyWords = _words(
    r'ogni|tutti|tutte|i|il|lo|la|le|l|di|del|della|dei|delle|al|alla|alle|'
    r'allo|ai|a|ad|da|dal|dalla|dalle|in|nel|nella|per|e|poi|verso|'
    r'circa|ore|ora|oggi|domani|dopodomani|stasera|stamattina|stamani|'
    r'stanotte|adesso|subito|mattina|mattine|mattino|pomeriggio|sera|sere|'
    r'serata|notte|notti|giorno|giorni|giornata|settimana|settimane|mese|'
    r'mesi|minuto|minuti|min|volta|volte|due|tre|mezzanotte|mezzogiorno|'
    r'luned[iì]|marted[iì]|mercoled[iì]|gioved[iì]|venerd[iì]|sabato|'
    r'sabati|domenica|domeniche|weekend|parte|partire|parta|gira|girare|'
    r'scatta|scattare|si|avvia|attiva|quotidianamente|settimanalmente|'
    r'mensilmente|giornalmente|every|day|days|daily|hour|hours|minute|'
    r'minutes|morning|evening|night|afternoon|at|am|pm|on|the|week|weekly|'
    r'monthly|today|tonight|tomorrow|now|monday|tuesday|wednesday|'
    r'thursday|friday|saturday|sunday|runs?|starts?',
  );

  /// [pattern] come parole intere, anche quando finiscono con una lettera
  /// accentata (`\b` di Dart conosce solo le lettere ASCII: «lunedì\b» non
  /// trovava mai la fine della parola).
  static RegExp _words(String pattern) => RegExp(
    '(?<![\\p{L}\\d])(?:$pattern)(?![\\p{L}\\d])',
    caseSensitive: false,
    unicode: true,
  );

  /// [text] senza i quando che il cron ha già preso: il primo di ognuno,
  /// come li prende il parser, e l'ora con loro se [clock].
  static String _withoutSchedule(String text, {required bool clock}) {
    var result = text;
    for (final words in [..._scheduleWords, if (clock) _clockWords]) {
      result = result.replaceFirst(words, ' ');
    }
    return result;
  }

  static bool _isOnlyWhen(String text) => !RegExp(
    r'\p{L}',
    unicode: true,
  ).hasMatch(text.replaceAll(_whenOnlyWords, ' '));

  /// Il primo verbo è all'infinito («guardare», «ricordarmi», «dirmelo»):
  /// dopo «per», è il segno che segue cosa fare e non di cosa si tratta.
  static bool _startsWithInfinitive(String text) {
    final first = RegExp(r'^\p{L}+', unicode: true).stringMatch(text);
    return first != null && _infinitive.hasMatch(first);
  }

  static final _infinitive = RegExp(
    r'^\p{L}+(?:are|ere|ire|rre|(?:ar|er|ir|r)'
    r'(?:mi|ti|ci|vi|si|lo|la|li|le|ne|gli|'
    r'(?:me|te|ce|ve|se|glie)(?:lo|la|li|le|ne)))$',
    caseSensitive: false,
    unicode: true,
  );

  /// Spazi, virgole e legami rimasti orfani dal quando tolto, e la cortesia
  /// in fondo: «, e poi controlla i test, per favore.» → «controlla i
  /// test».
  static String _tidy(String text) {
    var result = text
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAllMapped(RegExp(r'\s+([,;:.!?…])'), (m) => m[1]!)
        .replaceAllMapped(RegExp(r'([,;:])(?:\s*[,;:])+'), (m) => m[1]!);
    String previous;
    do {
      previous = result;
      result = result
          .trim()
          .replaceFirst(
            RegExp(
              r'^(?:[,;:.\-–—]+|(?:e|poi|and|then)(?=\s)|'
              r'(?:parte|gira|scatta|si\s+avvia|si\s+attiva)\s+e(?=\s))\s*',
              caseSensitive: false,
            ),
            '',
          )
          .replaceFirst(
            RegExp(
              // La cortesia solo come parola intera: «elenca le disgrazie»
              // resta com'è.
              r'(?:[\s,;:]+(?:e|poi|and|then)|(?<!\p{L})(?:per\s+favore|'
              r'per\s+piacere|grazie|please|thanks)|[\s,;:.!?…]+)$',
              caseSensitive: false,
              unicode: true,
            ),
            '',
          );
    } while (result != previous);
    return result;
  }

  /// Whether [key] occurs in [input] as a word (or word stem).
  ///
  /// Keys of up to 3 characters must match a whole word ('ai' must not fire
  /// on Italian 'hai'/'mai'); longer keys match as prefixes at a word start,
  /// so 'terminal' also covers Italian 'terminale' and 'install' covers
  /// 'installa' — but 'file' no longer fires inside 'profile'.
  static bool _matches(String input, String key) {
    final escaped = RegExp.escape(key);
    final pattern = key.length <= 3 ? '\\b$escaped\\b' : '\\b$escaped';
    return RegExp(pattern).hasMatch(input);
  }

  AgentTask evaluate(AgentTask task) {
    final lower = task.userInput.toLowerCase();
    final actions = <AgentAction>[];
    final seen = <String>{};
    final newFindings = <AgentFinding>[...task.findings];
    // A schedule phrased in the request ("ogni giorno alle 9") becomes a
    // cron param on scheduling actions, so the create screen can prefill it.
    final cron = ScheduleParser().tryParse(task.userInput);
    // L'editor si apre precompilato: quando, e cosa deve fare e come si
    // chiama se la richiesta lo dice. Il backup porta la sua istruzione e
    // il suo nome.
    final request = _createRequestOf(task.userInput);
    Map<String, String> paramsFor(String actionId) => switch (actionId) {
      'new_task' => {
        'cron': ?cron,
        'prompt': ?request?.instruction,
        'name': ?request?.name,
      },
      'new_backup_task' => {
        'cron': ?cron,
        'prompt': backupInstruction,
        'name': backupName,
      },
      _ => const {},
    };

    for (final entry in _actionMap.entries) {
      if (_matches(lower, entry.key)) {
        for (final actionDef in entry.value) {
          final actionId = actionDef[1];
          if (seen.add(actionId)) {
            actions.add(
              AgentAction(
                id: actionId,
                label: actionDef[2],
                domain: actionDef[0],
                params: paramsFor(actionId),
              ),
            );
          }
        }
      }
    }
    if (actions.isNotEmpty) {
      newFindings.add(
        AgentFinding(
          agentId: id,
          severity: FindingSeverity.info,
          message:
              'Suggested ${actions.length} action(s): ${actions.map((a) => a.label).join(', ')}.',
        ),
      );
    }
    return task.copyWith(
      findings: newFindings,
      suggestedActions: [...task.suggestedActions, ...actions],
    );
  }
}
