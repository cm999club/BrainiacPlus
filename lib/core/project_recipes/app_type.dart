/// What a project IS, as the person thinks of it — independent of the
/// language toolchain ([ProjectKind]) it is built with. «Un'API» can be
/// FastAPI or Go; «un'app mobile» is Flutter today and could be something
/// else tomorrow. The wizard starts from this.
///
/// A type is listed only once the catalogue has at least one recipe for it
/// (an invariant test enforces it): new types arrive with their recipes.
enum AppType {
  mobile(
    'App mobile',
    'Un\'app per telefono Android, che gira anche sul desktop.',
    ['mobile', 'telefono', 'android', 'smartphone', 'app per il telefono'],
  ),
  desktop('App desktop', 'Un programma con finestre per Linux.', [
    'desktop',
    'finestra',
    'programma',
    'linux',
    'gestionale',
  ]),
  web(
    'Web app',
    'Un\'interfaccia nel browser che parla con il server o con le API.',
    ['web', 'browser', 'sito interattivo', 'dashboard', 'spa', 'react'],
  ),
  fullstack(
    'Full-stack',
    'Pagine e server nello stesso progetto: login, dati, API.',
    [
      'full-stack',
      'fullstack',
      'next',
      'next.js',
      'nextjs',
      'login',
      'area riservata',
      'saas',
      'server e interfaccia',
    ],
  ),
  site(
    'Sito / landing',
    'Pagine da leggere: una vetrina, un portfolio, una landing, un blog.',
    ['sito', 'landing', 'vetrina', 'portfolio', 'blog', 'pagina statica'],
  ),
  native(
    'Nativo C/C++',
    'Un programma compilato in C++, veloce e vicino al sistema.',
    [
      'programma in c++',
      'c++',
      'cpp',
      'nativo',
      'compilato',
      'cmake',
      'prestazioni',
    ],
  ),
  game('Gioco 2D', 'Un gioco 2D che gira su desktop, Android e nel browser.', [
    'gioco',
    'videogioco',
    'game',
    'arcade',
    'platform',
    'punteggio',
  ]),
  bot('Bot', 'Un bot che risponde su Telegram: comandi, promemoria, avvisi.', [
    'bot',
    'telegram',
    'chatbot',
    'promemoria su telegram',
  ]),
  data(
    'Dati / notebook',
    'Esplorare dati: tabelle, grafici e analisi in un notebook.',
    ['dati', 'notebook', 'analisi', 'csv', 'grafici', 'statistiche', 'excel'],
  ),
  library(
    'Libreria',
    'Codice da riusare in altri progetti: un pacchetto con i suoi test.',
    ['libreria', 'pacchetto', 'package', 'sdk', 'da riusare'],
  ),
  extension(
    'Estensione del browser',
    'Aggiunge funzioni a Chrome o Firefox: un popup, script nelle pagine.',
    ['estensione', 'estensione del browser', 'plugin del browser', 'add-on'],
  ),
  cli(
    'Strumento da terminale',
    'Un comando da lanciare nel terminale: utility, automazioni, script.',
    ['cli', 'terminale', 'riga di comando', 'comando', 'utility', 'tool'],
  ),
  api(
    'API / backend',
    'Un servizio che risponde in HTTP: dati, logica, integrazioni.',
    ['api', 'backend', 'server', 'rest', 'endpoint', 'servizio', 'database'],
  ),
  creative(
    'Progetto creativo',
    'Immagini, video, documenti e disegni fatti con le app ArtCraft.',
    [
      'creativo',
      'artcraft',
      'logo',
      'grafica',
      'locandina',
      'poster',
      'volantino',
      'identità visiva',
      'brand',
      'illustrazione',
      'fotografia',
      'foto',
      'video',
      'montaggio',
      'presentazione',
      'slide',
      'impaginazione',
      'disegno tecnico',
      'cad',
      '3d',
      'blender',
    ],
  ),
  other(
    'Altro',
    'Una cartella con le regole del progetto: il resto lo decidiamo dopo.',
    ['altro', 'vuoto', 'cartella', 'note', 'idea'],
  );

  final String label;
  final String blurb;

  /// Words that, in a free-text intent, point to this type — for the local
  /// (no-LLM) match that lights up a card while the user types.
  final List<String> keywords;

  const AppType(this.label, this.blurb, this.keywords);
}

/// How much of [intent] each type's keywords cover: the summed length of
/// the keywords found (a longer keyword says more). Only types that score.
Map<AppType, int> _scoreTypes(String intent) {
  final text = intent.toLowerCase();
  final scores = <AppType, int>{};
  for (final type in AppType.values) {
    var score = 0;
    for (final k in type.keywords) {
      // Delimitatori espliciti, non \b: «c++» e «next.js» finiscono con
      // un carattere che non è di parola, e \b non li faceva mai
      // combaciare.
      if (RegExp(
        '(?<![a-z0-9])${RegExp.escape(k)}(?![a-z0-9])',
      ).hasMatch(text)) {
        score += k.length;
      }
    }
    if (score > 0) scores[type] = score;
  }
  return scores;
}

/// The types [intent] points to, best first — those whose keywords it
/// contains, by how much they cover. A tie keeps the order of [AppType]
/// (not of the words); words that mean nothing rank nothing. Pure: the
/// gallery fades the cards that are not in this list.
List<AppType> rankTypes(String intent) {
  final scores = _scoreTypes(intent);
  // «Progetto creativo» names what a thing shows (a logo, photos, a
  // video), the software types what it is: «un sito per il mio brand» is a
  // site. Creative comes after any software type the words name, and still
  // comes (the card stays lit).
  final software = scores.keys.any(
    (t) => t != AppType.creative && t != AppType.other,
  );
  int group(AppType t) => software && t == AppType.creative ? 1 : 0;
  return [
    for (final t in AppType.values)
      if (scores.containsKey(t)) t,
  ]..sort((a, b) {
    final byGroup = group(a).compareTo(group(b));
    if (byGroup != 0) return byGroup;
    final byScore = scores[b]!.compareTo(scores[a]!);
    // [List.sort] is not stable: the tie is broken on purpose.
    return byScore != 0 ? byScore : a.index.compareTo(b.index);
  });
}

/// The type whose keywords best match [intent], or null when none does.
/// Longest keyword wins a tie («app per il telefono» over «app»).
AppType? matchAppType(String intent) => rankTypes(intent).firstOrNull;
