/// What a person sets out to make — «un reel», «un logo», «un bot
/// Telegram» — in their own words, one step before the [Recipe] it is made
/// with. The first screen of «Nuovo progetto» (computer and phone) is this
/// list; the stack, the folders and the commands follow from the choice.
///
/// Pure Dart and Italian, like the recipes: the interface has these words
/// in the app's language (`core/widgets/outcomes/outcome_words.dart`), and
/// the ones here are the fallback.
library;

import 'app_type.dart';
import 'catalogue.dart';
import 'recipe.dart';

/// The shelves of the gallery, in the order they are shown.
enum OutcomeGroup {
  video('Video', ['video', 'vídeo', 'videos', 'vídeos', '视频']),
  graphics('Immagini e grafica', [
    'immagine', 'immagini', 'grafica', 'image', 'images', 'graphics', //
    'imagen', 'imágenes', 'imagem', 'imagens', '图片',
  ]),
  docs('Documenti', [
    'documento', 'documenti', 'document', 'documents', 'documentos', '文档', //
  ]),
  sound3d('Audio e 3D', ['audio', '3d', '音频']),
  apps('App e siti', ['app', 'apps', '应用']),
  bots('Bot e dati'),
  code('Per chi programma');

  final String label;

  /// The words that name the shelf and not one thing on it: «un video» can
  /// be any of its cards.
  final List<String> words;
  const OutcomeGroup(this.label, [this.words = const []]);
}

/// The drawing on an outcome's card (`core/widgets/outcomes/outcome_art.dart`).
enum OutcomeArt {
  reel,
  spot,
  video,
  tutorial,
  carousel,
  logo,
  kit,
  launch,
  poster,
  photo,
  product,
  deck,
  report,
  quote,
  article,
  podcast,
  music,
  scene3d,
  floorPlan,
  part,
  phoneApp,
  site,
  scrollSite,
  webApp,
  account,
  desktopApp,
  game,
  chat,
  data,
  extension,
  terminal,
  api,
  library,
  native,
  free,
  blank,
}

/// One value of a quick choice: «9:16», «30 s», «divertente».
class OutcomeOption {
  final String id;

  /// How it reads everywhere (a format, a length). An option made of words
  /// (a tone) has its own in every language.
  final String label;

  /// Width over height, for a format: the preview takes this shape.
  final double? aspect;

  const OutcomeOption(this.id, this.label, {this.aspect});
}

/// A choice made with a tap instead of a sentence: the format, the length,
/// the tone. What is chosen goes in the project's `brief.md`.
class OutcomeChoice {
  final String id;
  final String label;
  final List<OutcomeOption> options;

  /// The id it starts on; null = the first.
  final String? start;

  const OutcomeChoice(this.id, this.label, this.options, {this.start});

  OutcomeOption get initial => option(start) ?? options.first;

  OutcomeOption? option(String? id) {
    for (final o in options) {
      if (o.id == id) return o;
    }
    return null;
  }
}

/// One thing that can be made.
class ProjectOutcome {
  final String id;
  final OutcomeGroup group;
  final AppType type;

  /// The recipe it is made with. Null = the type's own: the wizard then
  /// lands on the first one this machine can build.
  final String? recipeId;
  final String label;
  final String blurb;
  final OutcomeArt art;

  /// The words that point here, in Italian and English: with the label in
  /// the app's language they are what [rankOutcomes] looks for.
  final List<String> keywords;

  /// The quick choices, each with the option it starts on.
  final List<OutcomeChoice> choices;

  /// The ArtCraft apps to link, when they are not the recipe's.
  final List<String>? apps;

  /// Stands for its recipe when nothing else says which outcome it was: the
  /// others made with it would be a guess («Podcast» for a tattoo).
  final bool plain;

  const ProjectOutcome({
    required this.id,
    required this.group,
    required this.type,
    this.recipeId,
    required this.label,
    required this.blurb,
    required this.art,
    this.keywords = const [],
    this.choices = const [],
    this.apps,
    this.plain = false,
  });

  bool get creative => type == AppType.creative;

  /// [recipeId]'s recipe, else the type's recommended one.
  Recipe get recipe =>
      (recipeId == null ? null : recipeById(recipeId!)) ??
      defaultRecipeFor(type)!;

  /// The apps it starts with.
  List<String> get craftApps => apps ?? recipe.craftApps;

  /// Every choice on the option it starts on.
  Map<String, String> get defaults => {
    for (final c in choices) c.id: c.initial.id,
  };

  /// The shape of what comes out with [picked], for the preview. Null when
  /// the outcome has no format to choose.
  double? aspectOf(Map<String, String> picked) {
    for (final c in choices) {
      final o = c.option(picked[c.id]) ?? c.initial;
      if (o.aspect != null) return o.aspect;
    }
    return null;
  }
}

const _vertical = OutcomeOption('9x16', '9:16', aspect: 9 / 16);
const _portrait = OutcomeOption('4x5', '4:5', aspect: 4 / 5);
const _square = OutcomeOption('1x1', '1:1', aspect: 1);
const _wide = OutcomeOption('16x9', '16:9', aspect: 16 / 9);
const _a3 = OutcomeOption('a3', 'A3', aspect: 297 / 420);
const _a4 = OutcomeOption('a4', 'A4', aspect: 210 / 297);
const _a5 = OutcomeOption('a5', 'A5', aspect: 148 / 210);

OutcomeChoice _format(List<OutcomeOption> options) =>
    OutcomeChoice('format', 'Formato', options);

/// Seconds under two minutes, minutes above; [start] is the usual one.
OutcomeChoice _length(int start, List<int> seconds) {
  OutcomeOption option(int s) => s < 120
      ? OutcomeOption('${s}s', '$s s')
      : OutcomeOption('${s ~/ 60}m', '${s ~/ 60} min');
  return OutcomeChoice('length', 'Durata', [
    for (final s in seconds) option(s),
  ], start: option(start).id);
}

OutcomeChoice _count(String id, String label, int start, List<int> values) =>
    OutcomeChoice(id, label, [
      for (final v in values) OutcomeOption('$v', '$v'),
    ], start: '$start');

const _tone = OutcomeChoice('tone', 'Tono', [
  OutcomeOption('direct', 'Diretto'),
  OutcomeOption('fun', 'Divertente'),
  OutcomeOption('elegant', 'Elegante'),
  OutcomeOption('moving', 'Emozionante'),
]);

const _style = OutcomeChoice('style', 'Stile', [
  OutcomeOption('minimal', 'Essenziale'),
  OutcomeOption('bold', 'Deciso'),
  OutcomeOption('classic', 'Classico'),
  OutcomeOption('playful', 'Giocoso'),
]);

/// Everything the gallery offers, shelf by shelf. The ids of the outcomes
/// the phone already knew as models (`reel`, `logo`, `deck`…) are theirs: an
/// app that has not been updated keeps creating them.
final List<ProjectOutcome> projectOutcomes = List.unmodifiable([
  // ─── Video ───────────────────────────────────────────────────────────
  ProjectOutcome(
    id: 'reel',
    group: OutcomeGroup.video,
    type: AppType.creative,
    recipeId: 'creative.video',
    label: 'Reel o storia',
    blurb: 'Un video verticale per i social.',
    art: OutcomeArt.reel,
    keywords: const [
      'reel',
      'storia instagram',
      'storie',
      'tiktok',
      'short',
      'shorts',
      'video verticale',
      'story',
      'stories',
      'instagram',
    ],
    choices: [
      _format(const [_vertical, _portrait, _square]),
      _length(30, const [15, 30, 60, 90]),
      _tone,
    ],
  ),
  ProjectOutcome(
    id: 'spot',
    group: OutcomeGroup.video,
    type: AppType.creative,
    recipeId: 'creative.video',
    label: 'Spot',
    blurb: 'Una pubblicità breve con un messaggio solo.',
    art: OutcomeArt.spot,
    keywords: const [
      'spot',
      'pubblicità',
      'inserzione',
      'inserzioni',
      'commercial',
      'advert',
      'trailer',
      'teaser',
    ],
    choices: [
      _format(const [_wide, _vertical, _square]),
      _length(30, const [15, 30, 60]),
      _tone,
    ],
  ),
  ProjectOutcome(
    id: 'tutorial',
    group: OutcomeGroup.video,
    type: AppType.creative,
    recipeId: 'creative.video',
    label: 'Tutorial',
    blurb: 'Una spiegazione passo per passo.',
    art: OutcomeArt.tutorial,
    keywords: const [
      'tutorial',
      'spiegazione',
      'videocorso',
      'corso',
      'lezione',
      'lesson',
      'course',
      'how to',
    ],
    choices: [
      _format(const [_wide, _vertical]),
      _length(300, const [60, 300, 600, 900]),
    ],
  ),
  ProjectOutcome(
    id: 'vlog',
    group: OutcomeGroup.video,
    type: AppType.creative,
    recipeId: 'creative.video',
    label: 'Video per YouTube',
    blurb: 'Un racconto più lungo, già montato.',
    art: OutcomeArt.video,
    keywords: const [
      'youtube',
      'vlog',
      'video',
      'montaggio',
      'documentario',
      'videointervista',
      'cortometraggio',
      'documentary',
    ],
    choices: [
      _format(const [_wide]),
      _length(600, const [300, 600, 900, 1800]),
      _tone,
    ],
  ),
  // ─── Immagini e grafica ──────────────────────────────────────────────
  ProjectOutcome(
    id: 'post',
    group: OutcomeGroup.graphics,
    type: AppType.creative,
    recipeId: 'creative.brand',
    label: 'Post o carosello',
    blurb: 'Una o più immagini da sfogliare sui social.',
    art: OutcomeArt.carousel,
    keywords: const [
      'post',
      'carosello',
      'carousel',
      'infografica',
      'infographic',
      'grafica',
      'illustrazione',
      'copertina',
      'cover',
      'thumbnail',
      'miniatura',
    ],
    apps: const ['designcraft', 'photocraft'],
    choices: [
      _format(const [_portrait, _square, _vertical]),
      _count('images', 'Immagini', 5, const [1, 3, 5, 10]),
      _style,
    ],
  ),
  ProjectOutcome(
    id: 'logo',
    group: OutcomeGroup.graphics,
    type: AppType.creative,
    recipeId: 'creative.brand',
    label: 'Logo e marchio',
    blurb: 'Il segno, i colori e i caratteri.',
    art: OutcomeArt.logo,
    keywords: const [
      'logo',
      'marchio',
      'brand',
      'identità visiva',
      'branding',
      'simbolo',
    ],
    choices: const [_style],
  ),
  ProjectOutcome(
    id: 'social-kit',
    group: OutcomeGroup.graphics,
    type: AppType.creative,
    recipeId: 'creative.brand',
    label: 'Kit social',
    blurb: 'Copertine, post e storie con lo stesso stile.',
    art: OutcomeArt.kit,
    keywords: const [
      'kit social',
      'social kit',
      'profilo social',
      'modelli social',
      'template social',
    ],
    choices: const [_style],
  ),
  ProjectOutcome(
    id: 'launch',
    group: OutcomeGroup.graphics,
    type: AppType.creative,
    recipeId: 'creative.brand',
    label: 'Lancio di un prodotto',
    blurb: 'Tutto per far conoscere una novità.',
    art: OutcomeArt.launch,
    keywords: const [
      'lancio',
      'lanciare',
      'inaugurazione',
      'campagna',
      'launch',
      'campaign',
    ],
    choices: const [_tone, _style],
  ),
  ProjectOutcome(
    id: 'poster',
    group: OutcomeGroup.graphics,
    type: AppType.creative,
    recipeId: 'creative.brand',
    label: 'Locandina o volantino',
    blurb: 'Una pagina da stampare o condividere.',
    art: OutcomeArt.poster,
    keywords: const [
      'locandina',
      'volantino',
      'menu',
      'menù',
      'manifesto',
      'poster',
      'flyer',
      'invito',
      'menù',
      'biglietto',
      'biglietti',
    ],
    apps: const ['designcraft', 'photocraft'],
    choices: [
      _format(const [_a4, _a5, _a3]),
      _style,
    ],
  ),
  ProjectOutcome(
    id: 'shoot',
    group: OutcomeGroup.graphics,
    type: AppType.creative,
    recipeId: 'creative.photo',
    label: 'Servizio fotografico',
    blurb: 'Dalla scelta degli scatti alla consegna.',
    art: OutcomeArt.photo,
    keywords: const [
      'servizio fotografico',
      'foto',
      'fotografia',
      'fotografie',
      'scatti',
      'ritratto',
      'ritratti',
      'matrimonio',
      'photo',
      'photos',
      'photography',
    ],
    choices: const [_style],
  ),
  ProjectOutcome(
    id: 'product',
    group: OutcomeGroup.graphics,
    type: AppType.creative,
    recipeId: 'creative.photo',
    label: 'Foto di prodotto',
    blurb: 'Prodotti puliti per un negozio o un catalogo.',
    art: OutcomeArt.product,
    keywords: const [
      'foto prodotto',
      'foto prodotti',
      'foto di prodotto',
      'catalogo',
      'product photo',
      'product photos',
    ],
    choices: [
      _format(const [_square, _portrait, _wide]),
    ],
  ),
  ProjectOutcome(
    id: 'free',
    group: OutcomeGroup.graphics,
    type: AppType.creative,
    recipeId: 'creative.custom',
    label: 'Idea libera',
    blurb: 'Un\'altra cosa da creare: scegli tu cosa esce.',
    art: OutcomeArt.free,
    plain: true,
  ),
  // ─── Documenti ───────────────────────────────────────────────────────
  ProjectOutcome(
    id: 'deck',
    group: OutcomeGroup.docs,
    type: AppType.creative,
    recipeId: 'creative.docs',
    label: 'Presentazione',
    blurb: 'Slide per raccontare un\'idea o un risultato.',
    art: OutcomeArt.deck,
    keywords: const [
      'presentazione',
      'slide',
      'slides',
      'pitch',
      'deck',
      'powerpoint',
      'presentation',
    ],
    choices: [
      _count('slides', 'Slide', 10, const [5, 10, 20]),
      _tone,
      _style,
    ],
  ),
  ProjectOutcome(
    id: 'report',
    group: OutcomeGroup.docs,
    type: AppType.creative,
    recipeId: 'creative.docs',
    label: 'Report',
    blurb: 'Un documento ordinato, da dati e appunti.',
    art: OutcomeArt.report,
    keywords: const [
      'report',
      'relazione',
      'documento',
      'resoconto',
      'tesi',
      'ricerca',
      'impaginazione',
      'document',
    ],
    choices: [
      _count('pages', 'Pagine', 5, const [2, 5, 10, 30]),
    ],
  ),
  ProjectOutcome(
    id: 'quote',
    group: OutcomeGroup.docs,
    type: AppType.creative,
    recipeId: 'creative.docs',
    label: 'Preventivo',
    blurb: 'Un\'offerta chiara per un cliente.',
    art: OutcomeArt.quote,
    keywords: const [
      'preventivo',
      'offerta',
      'proposta commerciale',
      'contratto',
      'quotation',
      'proposal',
    ],
  ),
  ProjectOutcome(
    id: 'article',
    group: OutcomeGroup.docs,
    type: AppType.creative,
    recipeId: 'creative.docs',
    label: 'Testo o articolo',
    blurb: 'Un articolo, una newsletter, un copione.',
    art: OutcomeArt.article,
    keywords: const [
      'articolo',
      'newsletter',
      'racconto',
      'copione',
      'sceneggiatura',
      'libro',
      'ebook',
      'testo',
      'article',
      'book',
      'script video',
    ],
    apps: const ['wordcraft', 'pdfcraft'],
    choices: [
      _count('pages', 'Pagine', 2, const [1, 2, 5, 30]),
      _tone,
    ],
  ),
  // ─── Audio e 3D ──────────────────────────────────────────────────────
  ProjectOutcome(
    id: 'podcast',
    group: OutcomeGroup.sound3d,
    type: AppType.creative,
    recipeId: 'creative.custom',
    label: 'Podcast',
    blurb: 'Scaletta, voce, musica e pulizia.',
    art: OutcomeArt.podcast,
    keywords: const [
      'podcast',
      'episodio',
      'puntata',
      'audiolibro',
      'voce narrante',
      'episode',
      'audiobook',
    ],
    apps: const ['soundcraft'],
    choices: [
      _length(1800, const [600, 1800, 3600]),
      _tone,
    ],
  ),
  ProjectOutcome(
    id: 'music',
    group: OutcomeGroup.sound3d,
    type: AppType.creative,
    recipeId: 'creative.custom',
    label: 'Brano o jingle',
    blurb: 'Musica, basi ed effetti sonori.',
    art: OutcomeArt.music,
    keywords: const [
      'musica',
      'canzone',
      'brano',
      'jingle',
      'colonna sonora',
      'ninna nanna',
      'effetti sonori',
      'music',
      'song',
      'soundtrack',
    ],
    apps: const ['soundcraft'],
    choices: [
      _length(180, const [15, 30, 60, 180]),
      _tone,
    ],
  ),
  ProjectOutcome(
    id: 'scene-3d',
    group: OutcomeGroup.sound3d,
    type: AppType.creative,
    recipeId: 'creative.3d',
    label: 'Scena o animazione 3D',
    blurb: 'Modelli, luci e movimento.',
    art: OutcomeArt.scene3d,
    keywords: const [
      '3d',
      'blender',
      'animazione 3d',
      'modello 3d',
      'rendering',
      'render',
      'animazione',
      'animation',
    ],
    choices: [
      _format(const [_wide, _vertical, _square]),
      _style,
    ],
  ),
  ProjectOutcome(
    id: 'floor-plan',
    group: OutcomeGroup.sound3d,
    type: AppType.creative,
    recipeId: 'creative.cad',
    label: 'Pianta di casa',
    blurb: 'Una stanza o una casa, con le misure.',
    art: OutcomeArt.floorPlan,
    keywords: const [
      'pianta',
      'planimetria',
      'arredamento',
      'ristrutturazione',
      'floor plan',
    ],
  ),
  ProjectOutcome(
    id: 'part',
    group: OutcomeGroup.sound3d,
    type: AppType.creative,
    recipeId: 'creative.cad',
    label: 'Pezzo da produrre',
    blurb: 'Un disegno quotato, da stampare o da far fare.',
    art: OutcomeArt.part,
    keywords: const [
      'pezzo',
      'disegno tecnico',
      'cad',
      'stampa 3d',
      'supporto',
      'ricambio',
      '3d print',
    ],
  ),
  // ─── App e siti ──────────────────────────────────────────────────────
  ProjectOutcome(
    id: 'phone-app',
    group: OutcomeGroup.apps,
    type: AppType.mobile,
    label: 'App per il telefono',
    blurb: 'Gira sul telefono e anche sul computer.',
    art: OutcomeArt.phoneApp,
    keywords: const ['app', 'flutter', 'ios', 'iphone', 'phone app'],
  ),
  ProjectOutcome(
    id: 'site',
    group: OutcomeGroup.apps,
    type: AppType.site,
    label: 'Sito',
    blurb: 'Una vetrina, un portfolio, un blog.',
    art: OutcomeArt.site,
    keywords: const ['sito web', 'pagina web', 'website', 'landing page'],
  ),
  ProjectOutcome(
    id: 'scroll-site',
    group: OutcomeGroup.apps,
    type: AppType.site,
    recipeId: 'site.scroll',
    label: 'Sito animato',
    blurb: 'Una storia che va avanti mentre scorri.',
    art: OutcomeArt.scrollSite,
    keywords: const [
      'sito animato',
      'pagina animata',
      'landing animata',
      'animazione allo scorrimento',
      'scroll cinematografico',
      'cinematic scroll',
      'parallasse',
      'parallax',
      'animated website',
      'scrollytelling',
    ],
  ),
  ProjectOutcome(
    id: 'web-app',
    group: OutcomeGroup.apps,
    type: AppType.web,
    label: 'Web app',
    blurb: 'Uno strumento da usare nel browser.',
    art: OutcomeArt.webApp,
    keywords: const ['web app', 'webapp', 'pannello', 'calcolatore'],
  ),
  ProjectOutcome(
    id: 'account-app',
    group: OutcomeGroup.apps,
    type: AppType.fullstack,
    label: 'App con accesso e dati',
    blurb: 'Le persone entrano e salvano le loro cose.',
    art: OutcomeArt.account,
    keywords: const [
      'prenotazioni',
      'negozio online',
      'e-commerce',
      'community',
      'utenti registrati',
      'marketplace',
    ],
  ),
  ProjectOutcome(
    id: 'desktop-app',
    group: OutcomeGroup.apps,
    type: AppType.desktop,
    label: 'Programma per computer',
    blurb: 'Una finestra tutta sua, anche senza Internet.',
    art: OutcomeArt.desktopApp,
    keywords: const ['programma per computer', 'desktop app'],
  ),
  ProjectOutcome(
    id: 'game',
    group: OutcomeGroup.apps,
    type: AppType.game,
    label: 'Gioco 2D',
    blurb: 'Un gioco per telefono, computer e browser.',
    art: OutcomeArt.game,
    keywords: const ['giochino', 'puzzle', 'quiz'],
  ),
  // ─── Bot e dati ──────────────────────────────────────────────────────
  ProjectOutcome(
    id: 'telegram-bot',
    group: OutcomeGroup.bots,
    type: AppType.bot,
    label: 'Bot Telegram',
    blurb: 'Risponde, ricorda e avvisa, in una chat.',
    art: OutcomeArt.chat,
    keywords: const ['bot telegram', 'telegram bot', 'automazione'],
  ),
  ProjectOutcome(
    id: 'data',
    group: OutcomeGroup.bots,
    type: AppType.data,
    label: 'Analisi di dati',
    blurb: 'Da una tabella a grafici e risposte.',
    art: OutcomeArt.data,
    keywords: const [
      'analizza',
      'analizzare',
      'statistiche',
      'tabella',
      'foglio di calcolo',
      'sondaggio',
    ],
  ),
  ProjectOutcome(
    id: 'extension',
    group: OutcomeGroup.bots,
    type: AppType.extension,
    label: 'Estensione del browser',
    blurb: 'Un pulsante in più per Chrome o Firefox.',
    art: OutcomeArt.extension,
    keywords: const ['chrome', 'firefox', 'browser extension'],
  ),
  // ─── Per chi programma ───────────────────────────────────────────────
  ProjectOutcome(
    id: 'terminal-tool',
    group: OutcomeGroup.code,
    type: AppType.cli,
    label: 'Strumento da terminale',
    blurb: 'Un comando per una cosa ripetitiva.',
    art: OutcomeArt.terminal,
    keywords: const ['script', 'shell', 'command line'],
  ),
  ProjectOutcome(
    id: 'api',
    group: OutcomeGroup.code,
    type: AppType.api,
    label: 'API',
    blurb: 'Un servizio a cui parlano altre app.',
    art: OutcomeArt.api,
    keywords: const ['microservizio', 'webhook'],
  ),
  ProjectOutcome(
    id: 'library',
    group: OutcomeGroup.code,
    type: AppType.library,
    label: 'Libreria',
    blurb: 'Codice da riusare in altri progetti.',
    art: OutcomeArt.library,
  ),
  ProjectOutcome(
    id: 'native',
    group: OutcomeGroup.code,
    type: AppType.native,
    label: 'Programma in C++',
    blurb: 'Compilato, veloce, vicino al sistema.',
    art: OutcomeArt.native,
  ),
  ProjectOutcome(
    id: 'blank',
    group: OutcomeGroup.code,
    type: AppType.other,
    label: 'Progetto vuoto',
    blurb: 'Una cartella e l\'assistente, si parte da qui.',
    art: OutcomeArt.blank,
    keywords: const ['altro', 'vuoto', 'da zero', 'empty'],
  ),
]);

/// The outcome with this [id]; null for one this version does not know.
ProjectOutcome? outcomeById(String? id) {
  for (final o in projectOutcomes) {
    if (o.id == id) return o;
  }
  return null;
}

/// The outcome that stands for [recipe] when all that is known is the
/// recipe (the assistant's proposal, a project made before outcomes): of
/// those made with it the one [said] points to, else the plain one, else the
/// first; else the first of its type.
ProjectOutcome? outcomeForRecipe(Recipe recipe, {String said = ''}) {
  for (final o in rankOutcomes(said)) {
    if (o.recipeId == recipe.id) return o;
  }
  ProjectOutcome? made, ofType;
  for (final o in projectOutcomes) {
    if (o.recipeId == recipe.id) {
      if (o.plain) return o;
      made ??= o;
    }
    if (o.type == recipe.type && o.recipeId == null) ofType ??= o;
  }
  return made ?? ofType;
}

/// What a project that already exists is: the [outcome] written in its
/// manifest, else the only one its [recipe] is made for. Null when several
/// share the recipe: a badge that guesses («Podcast» on a tattoo) is worse
/// than none.
ProjectOutcome? outcomeOfProject({String? outcome, required String recipe}) {
  if (outcomeById(outcome) case final said?) return said;
  final type = recipeById(recipe)?.type;
  if (type == null) return null;
  final made = [
    for (final o in projectOutcomes)
      if (o.recipeId == recipe || (o.recipeId == null && o.type == type)) o,
  ];
  for (final o in made) {
    if (o.plain) return o;
  }
  return made.length == 1 ? made.first : null;
}

/// Outcome for a bare [type].
ProjectOutcome? outcomeForType(AppType type) {
  for (final o in projectOutcomes) {
    if (o.type == type) return o;
  }
  return null;
}

/// The outcomes [text] points to, best first. What is named first counts
/// most: «un video per il mio sito» is a video, «un sito per il mio brand»
/// a site. At the same point the longer words win («video verticale» over
/// «video»), then the order of the gallery.
///
/// [words]: more words for an outcome, its label in the app's language. The
/// last word being typed also counts by its beginning («podc» is a podcast).
///
/// After them the other cards of a shelf [text] names whole: «un video per
/// il forno» can be a reel as well as a video for YouTube.
List<ProjectOutcome> rankOutcomes(
  String text, {
  Iterable<String> Function(ProjectOutcome o)? words,
}) {
  final said = text.toLowerCase();
  if (said.trim().isEmpty) return const [];
  final typing = RegExp(r'([^\s.,;:!?]{3,})$').firstMatch(said);
  final found = <ProjectOutcome, ({int at, int length})>{};
  for (final o in projectOutcomes) {
    ({int at, int length})? best;
    void take(int at, int length) {
      final b = best;
      if (b == null || at < b.at || (at == b.at && length > b.length)) {
        best = (at: at, length: length);
      }
    }

    final all = <String>{
      ...o.keywords,
      if (!o.creative) ...o.type.keywords,
      ...?words?.call(o),
    };
    for (final raw in all) {
      final k = raw.toLowerCase();
      if (k.isEmpty) continue;
      final m = _whole(k).firstMatch(said);
      if (m != null) take(m.start, k.length);
      if (typing != null && k.startsWith(typing.group(1)!)) {
        take(typing.start, typing.group(1)!.length);
      }
    }
    if (best case final b?) found[o] = b;
  }
  final order = {for (final (i, o) in projectOutcomes.indexed) o: i};
  final named = found.keys.toList()
    ..sort((a, b) {
      final x = found[a]!, y = found[b]!;
      if (x.at != y.at) return x.at.compareTo(y.at);
      if (x.length != y.length) return y.length.compareTo(x.length);
      return order[a]!.compareTo(order[b]!);
    });
  final shelves = {
    for (final g in OutcomeGroup.values)
      if (g.words.any((w) => _whole(w).hasMatch(said))) g,
  };
  return [
    ...named,
    for (final o in projectOutcomes)
      if (shelves.contains(o.group) && !found.containsKey(o)) o,
  ];
}

/// [word] on its own, not inside a longer one.
RegExp _whole(String word) => RegExp(
  '(?<![\\p{L}\\p{N}])${RegExp.escape(word)}(?![\\p{L}\\p{N}])',
  unicode: true,
);
