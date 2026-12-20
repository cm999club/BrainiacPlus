import 'slug.dart';

/// A project name taken from the words of the idea, for a plan the
/// assistant did not write (the user skipped it, or chose a card after
/// typing): «Un sito per la mia pasticceria con il menu» → `pasticceria_menu`.
///
/// The first two words that say *what* the project is about, once the
/// little words (articles, prepositions, «mio», «che») and the words that
/// only say *which kind* («sito», «app», «bot») are gone. Accents are
/// folded, so «caffè» is `caffe`. Null when nothing is left: the name stays
/// empty and the user writes it.
String? nameFromIdea(String intent) {
  final words = _fold(intent.toLowerCase())
      .split(RegExp(r"[^a-z0-9]+"))
      .where((w) => w.length >= 3 && !_skip.contains(w))
      .take(2)
      .toList();
  if (words.isEmpty) return null;
  final slug = slugifyProjectName(words.join('_'));
  return slug.isEmpty ? null : slug;
}

String _fold(String s) {
  const from = 'àáâäãèéêëìíîïòóôöõùúûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final out = StringBuffer();
  for (final ch in s.split('')) {
    final i = from.indexOf(ch);
    out.write(i < 0 ? ch : to[i]);
  }
  return out.toString();
}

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
  'nuovo', 'nuova',
  // English
  'the', 'and', 'for', 'with', 'that', 'this', 'your', 'our', 'from',
  'into', 'want', 'make', 'build', 'create', 'simple', 'small', 'new',
  'keeps', 'reminds', 'which', 'who', 'about',
  // Español / Português
  'unos', 'unas', 'los', 'las', 'para', 'por', 'que', 'mis',
  'tus', 'sus', 'uma', 'umas', 'uns', 'dos', 'das', 'nos', 'nas', 'meu',
  'minha', 'seu', 'pelo', 'pela', 'quiero', 'quero',
  // Kinds of project: the type says them already.
  'app', 'apps', 'applicazione', 'aplicacion', 'aplicativo', 'application',
  'sito', 'site', 'sitio', 'website', 'web', 'pagina', 'page', 'landing',
  'vetrina', 'portfolio', 'blog', 'bot', 'gioco', 'game', 'juego', 'jogo',
  'progetto', 'project', 'proyecto', 'projeto', 'programma', 'program',
  'strumento', 'tool', 'script', 'libreria', 'library', 'api', 'backend',
  'frontend', 'server', 'servizio', 'service', 'estensione', 'extension',
  'plugin', 'video', 'verticale', 'vertical', 'telefono', 'phone',
  'mobile', 'desktop', 'browser', 'terminale', 'terminal', 'cli',
  'dashboard', 'pannello',
};
