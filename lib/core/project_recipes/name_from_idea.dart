import 'slug.dart';

/// A project name taken from the words of the idea, as a person would write
/// it: «come faccio il pane in casa» → «Pane in casa», «un sito per il mio
/// studio di tatuaggi» → «Studio di tatuaggi».
///
/// The first two words that say *what* the project is about, once the little
/// words (articles, prepositions, «mio», «che») and the words that only say
/// *which kind* («sito», «app», «bot») are gone; the little ones between the
/// two stay when they are one or two and nothing separates them. Null when
/// nothing is left: the caller has a name of its own to give.
String? titleFromIdea(String intent) {
  final words = RegExp(
    r"[\p{L}\p{N}]+",
    unicode: true,
  ).allMatches(intent).toList();
  int? first;
  for (final (i, m) in words.indexed) {
    final word = foldAccents(m.group(0)!.toLowerCase());
    if (!RegExp(r'^[a-z0-9]{3,}$').hasMatch(word) || _skip.contains(word)) {
      continue;
    }
    if (first == null) {
      first = i;
      continue;
    }
    if (_neverSecond.contains(word)) continue;
    final from = words[first], between = intent.substring(from.end, m.start);
    final joined = i - first <= 3 && !between.contains(RegExp(r'[.,;:!?()\n]'))
        ? intent.substring(from.start, m.end)
        : '${from.group(0)} ${m.group(0)}';
    return _capital(joined.replaceAll(RegExp(r'\s+'), ' '));
  }
  return first == null ? null : _capital(words[first].group(0)!);
}

String _capital(String s) => s[0].toUpperCase() + s.substring(1);

/// Words that may open a name («Cinque errori») but never close it
/// («Bollette tre»).
const _neverSecond = {
  'due', 'tre', 'quattro', 'cinque', 'sei', 'sette', 'otto', 'nove', 'dieci', //
  'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten',
  'tres', 'cuatro', 'cinco', 'dois', 'duas', 'quatro', 'giorni', 'giorno',
  'prima', 'dopo', 'days', 'before', 'after', 'quando', 'apre', 'chiama',
};

/// Words that never name a project: the little words of Italian, English,
/// Spanish and Portuguese (the languages of the examples), the verbs of
/// asking, and the kinds of project the type card already says.
const _skip = {
  // Italiano
  'una', 'uno', 'gli', 'del', 'dello', 'della', 'dei', 'degli', 'delle',
  'dal', 'dalla', 'dai', 'per', 'con', 'che', 'chi', 'mio', 'mia', 'miei',
  'mie', 'tuo', 'tua', 'suo', 'sua', 'nostro', 'nostra', 'nel', 'nella',
  'nei', 'sul', 'sulla', 'alla', 'allo', 'agli', 'alle', 'questo',
  'questa', 'tutto', 'tutti', 'tutte', 'come', 'dove', 'quando', 'anche',
  'piu', 'molto', 'voglio', 'vorrei', 'fare', 'crea', 'creare',
  'costruire', 'fammi', 'serve', 'tiene', 'ricorda', 'lancia',
  'lanciare', 'gestire', 'gestisce', 'piccolo', 'piccola', 'semplice',
  'nuovo', 'nuova', 'faccio', 'facciamo', 'spiega', 'spiego', 'racconta',
  'perche',
  // What a bot or an app does, before what it does it with: «che prende le
  // prenotazioni» is about bookings.
  'prende', 'raccoglie', 'manda', 'invia', 'risponde', 'avvisa', 'aiuta', //
  'mostra', 'calcola', 'controlla', 'salva', 'segna',
  // English
  'the', 'and', 'for', 'with', 'that', 'this', 'your', 'our', 'from',
  'into', 'want', 'make', 'build', 'create', 'simple', 'small', 'new',
  'keeps', 'reminds', 'which', 'who', 'about', 'takes', 'sends', 'shows',
  'helps', 'answers', 'tracks', 'collects',
  // Español / Português
  'unos', 'unas', 'los', 'las', 'para', 'por', 'que', 'mis',
  'tus', 'sus', 'uma', 'umas', 'uns', 'dos', 'das', 'nos', 'nas', 'meu',
  'minha', 'seu', 'pelo', 'pela', 'quiero', 'quero',
  'toma', 'envia', 'avisa', 'ayuda', 'ajuda', 'muestra', 'recuerda',
  'lembra', 'responde', 'recibe', 'recebe',
  // Kinds of project: the type says them already.
  'app', 'apps', 'applicazione', 'aplicacion', 'aplicativo', 'application',
  'sito', 'site', 'sitio', 'website', 'web', 'pagina', 'page', 'landing',
  'vetrina',
  'animato', 'animata', 'animated', 'animado', 'animada', 'scroll', //
  'portfolio',
  'blog',
  'bot',
  'telegram',
  'flutter',
  'gioco',
  'game',
  'juego',
  'jogo',
  'progetto', 'project', 'proyecto', 'projeto', 'programma', 'program',
  'strumento', 'tool', 'script', 'libreria', 'library', 'api', 'backend',
  'frontend', 'server', 'servizio', 'service', 'estensione', 'extension',
  'plugin', 'video', 'verticale', 'vertical', 'telefono', 'phone',
  'mobile', 'desktop', 'browser', 'terminale', 'terminal', 'cli',
  'dashboard', 'pannello', 'reel', 'reels', 'post', 'tiktok', 'instagram',
  'youtube', 'linkedin',
  // Kinds of work, in the words of the gallery.
  'locandina', 'volantino', 'poster', 'flyer', 'cartel', 'folleto', 'cartaz',
  'logo', 'marchio', 'spot', 'tutorial', 'carosello', 'carrusel', 'carousel',
  'presentazione', 'presentation', 'presentacion', 'apresentacao', 'slide',
  'slides', 'preventivo', 'quote', 'presupuesto', 'orcamento', 'report',
  'articolo', 'article', 'articulo', 'artigo', 'podcast', 'jingle', 'kit',
  'social',
};
