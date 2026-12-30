import '../../../core/services/project_kind.dart';
import '../services/project_rules_model.dart';

/// Rule packs: rules already written, ready to add to a project's
/// `.brainiac/rules.md` from the Regole panel («Pacchetti»).
///
/// The rule texts go to the model, so they stay in Italian like the rest of
/// the rules file (see «Lingue» in CLAUDE.md). A pack adds only the rules the
/// project does not have yet ([RulesDoc.addAll]), each in its group, and they
/// stay the person's to change or switch off. Pure Dart.

/// The group a pack's rules land in, as a `##` heading of the file.
abstract final class RuleGroups {
  static const answers = 'Come risponde';
  static const code = 'Codice';
  static const tests = 'Test';
  static const security = 'Sicurezza';
  static const git = 'Git e pubblicazione';
  static const ui = 'Interfaccia';
  static const data = 'Dati';
  static const content = 'Contenuti';
}

/// The shelves of the pack gallery, in order.
enum RulePackCategory { stack, quality, security, interface, answers, creative }

/// One rule of a pack.
class PackRule {
  final String group;
  final String text;
  final bool must;
  final Set<RuleScope> scopes;

  const PackRule(
    this.group,
    this.text, {
    this.must = false,
    this.scopes = const {},
  });

  RuleItem get item => RuleItem(
    text,
    strength: must ? RuleStrength.must : RuleStrength.preference,
    scopes: scopes,
  );
}

class RulePack {
  final String id;
  final String name;

  /// What the rules are about, in a few words.
  final String summary;
  final RulePackCategory category;

  /// The two letters of its tile.
  final String mark;

  /// ARGB of its tile.
  final int color;

  /// Project kinds it suits: the gallery marks it «Consigliato» there.
  final Set<ProjectKind> kinds;

  /// Marked «Consigliato» for every project with a toolchain.
  final bool forEveryProject;
  final List<PackRule> rules;

  const RulePack({
    required this.id,
    required this.name,
    required this.summary,
    required this.category,
    required this.mark,
    required this.color,
    required this.rules,
    this.kinds = const {},
    this.forEveryProject = false,
  });

  bool recommendedFor(ProjectKind kind) =>
      kinds.contains(kind) ||
      (forEveryProject &&
          kind != ProjectKind.unknown &&
          kind != ProjectKind.generic);

  /// How many of its rules [doc] has already.
  int presentIn(RulesDoc doc) {
    final have = doc.rules;
    return rules.where((r) => have.any((h) => h.sameTextAs(r.text))).length;
  }
}

const _code = RuleGroups.code;
const _tests = RuleGroups.tests;
const _sec = RuleGroups.security;
const _git = RuleGroups.git;
const _ui = RuleGroups.ui;
const _data = RuleGroups.data;
const _ans = RuleGroups.answers;
const _content = RuleGroups.content;
const _agentWork = {RuleScope.agent, RuleScope.background, RuleScope.thread};

const List<RulePack> kRulePacks = [
  // ── Stack ──────────────────────────────────────────────────────────────
  RulePack(
    id: 'flutter',
    name: 'Flutter',
    summary: 'stato, test di widget, temi, testi tradotti',
    category: RulePackCategory.stack,
    mark: 'F',
    color: 0xFF0EA5E9,
    kinds: {ProjectKind.flutter},
    rules: [
      PackRule(
        _code,
        'Usa Riverpod per lo stato, mai setState nelle pagine.',
        must: true,
      ),
      PackRule(_tests, 'Ogni schermata nuova ha il suo test di widget.'),
      PackRule(
        _code,
        'Componenti grafici dal design system del progetto, non widget rifatti a mano.',
        must: true,
      ),
      PackRule(
        _code,
        "Testi dell'interfaccia nei file .arb, mai scritti nel codice.",
        must: true,
      ),
      PackRule(_code, 'Niente pacchetti nuovi senza chiedere.'),
      PackRule(
        _tests,
        'dart format e flutter analyze puliti prima di dire fatto.',
        must: true,
      ),
    ],
  ),
  RulePack(
    id: 'dart',
    name: 'Dart puro',
    summary: 'servizi senza interfaccia, test unitari',
    category: RulePackCategory.stack,
    mark: 'D',
    color: 0xFF0284C7,
    kinds: {ProjectKind.dart, ProjectKind.flutter},
    rules: [
      PackRule(
        _code,
        'I servizi e i modelli non importano dart:ui né Flutter.',
        must: true,
      ),
      PackRule(_tests, 'Ogni funzione pura nuova ha un test unitario.'),
      PackRule(_code, 'Tipi espliciti nelle API pubbliche, niente dynamic.'),
      PackRule(_code, 'Gli errori attesi si restituiscono, non si lanciano.'),
    ],
  ),
  RulePack(
    id: 'python',
    name: 'Python',
    summary: 'venv, type hint, pytest, ruff',
    category: RulePackCategory.stack,
    mark: 'Py',
    color: 0xFF3B82F6,
    kinds: {ProjectKind.python},
    rules: [
      PackRule(
        _code,
        'Lavora sempre nel venv del progetto, mai con pip di sistema.',
        must: true,
      ),
      PackRule(_code, 'Type hint su ogni funzione pubblica.'),
      PackRule(
        _tests,
        'I test sono con pytest e girano verdi prima di dire fatto.',
        must: true,
      ),
      PackRule(_code, 'ruff check e ruff format puliti.'),
      PackRule(
        _code,
        'Dipendenze nuove solo in requirements o pyproject, con la versione.',
      ),
    ],
  ),
  RulePack(
    id: 'typescript-react',
    name: 'TypeScript e React',
    summary: 'tipi stretti, hook, componenti piccoli',
    category: RulePackCategory.stack,
    mark: 'TS',
    color: 0xFF2563EB,
    kinds: {ProjectKind.node, ProjectKind.web},
    rules: [
      PackRule(_code, 'TypeScript in modalità strict, mai any.', must: true),
      PackRule(_code, 'Componenti piccoli: uno per file, sotto le 200 righe.'),
      PackRule(
        _code,
        'Lo stato condiviso passa dagli hook, non da variabili globali.',
      ),
      PackRule(_tests, 'Ogni componente nuovo ha un test con Testing Library.'),
      PackRule(
        _code,
        'Niente stili scritti dentro i componenti se il progetto ha un sistema di stili.',
      ),
      PackRule(_tests, 'lint e build verdi prima di dire fatto.', must: true),
    ],
  ),
  RulePack(
    id: 'nextjs',
    name: 'Next.js',
    summary: 'server components, route, variabili d\'ambiente',
    category: RulePackCategory.stack,
    mark: 'N',
    color: 0xFF111827,
    kinds: {ProjectKind.node},
    rules: [
      PackRule(
        _code,
        'Server components di default; "use client" solo dove serve.',
      ),
      PackRule(
        _code,
        'Le chiavi segrete solo lato server, mai con NEXT_PUBLIC_.',
        must: true,
      ),
      PackRule(_code, 'Le route API validano ogni input.', must: true),
      PackRule(_code, 'Immagini con next/image e dimensioni dichiarate.'),
      PackRule(_tests, 'next build verde prima di dire fatto.'),
    ],
  ),
  RulePack(
    id: 'node-api',
    name: 'Node API',
    summary: 'validazione, errori, log',
    category: RulePackCategory.stack,
    mark: 'JS',
    color: 0xFF16A34A,
    kinds: {ProjectKind.node},
    rules: [
      PackRule(
        _code,
        'Ogni richiesta viene validata prima di usarla.',
        must: true,
      ),
      PackRule(
        _code,
        'Gli errori rispondono con un codice HTTP giusto e un messaggio chiaro.',
      ),
      PackRule(
        _code,
        'I log non contengono mai dati personali né chiavi.',
        must: true,
      ),
      PackRule(_code, 'Async/await, niente callback annidate.'),
    ],
  ),
  RulePack(
    id: 'go',
    name: 'Go',
    summary: 'gofmt, errori espliciti, test -race',
    category: RulePackCategory.stack,
    mark: 'Go',
    color: 0xFF06B6D4,
    kinds: {ProjectKind.go},
    rules: [
      PackRule(_code, 'gofmt e go vet puliti.', must: true),
      PackRule(
        _code,
        'Ogni errore si controlla o si restituisce con il contesto.',
        must: true,
      ),
      PackRule(_tests, 'go test -race verde prima di dire fatto.'),
      PackRule(_code, 'Niente dipendenze nuove senza chiedere.'),
    ],
  ),
  RulePack(
    id: 'rust',
    name: 'Rust',
    summary: 'clippy, niente unwrap, cargo test',
    category: RulePackCategory.stack,
    mark: 'Rs',
    color: 0xFFC2410C,
    kinds: {ProjectKind.rust},
    rules: [
      PackRule(_code, 'cargo clippy senza avvisi.', must: true),
      PackRule(_code, 'Niente unwrap né expect fuori dai test: errori con ?.'),
      PackRule(_tests, 'cargo test verde prima di dire fatto.', must: true),
      PackRule(
        _code,
        'unsafe solo con un commento che spiega perché è sicuro.',
      ),
    ],
  ),
  RulePack(
    id: 'blood',
    name: 'Blood',
    summary: 'blood check, lint e test; versione ferma',
    category: RulePackCategory.stack,
    mark: 'Bl',
    color: 0xFFB91C1C,
    kinds: {ProjectKind.blood},
    rules: [
      PackRule(
        _code,
        'Leggi la skill «blood» prima di scrivere: non è Rust.',
        must: true,
      ),
      PackRule(_code, 'blood check e blood lint senza avvisi.', must: true),
      PackRule(_tests, 'blood test verde prima di dire fatto.', must: true),
      PackRule(
        _code,
        'Non cambiare «toolchain» in package.blood senza chiedere.',
      ),
    ],
  ),
  // ── Qualità ────────────────────────────────────────────────────────────
  RulePack(
    id: 'tests-first',
    name: 'Test prima di dire fatto',
    summary: 'esegui i test, niente test rossi',
    category: RulePackCategory.quality,
    mark: '✓',
    color: 0xFF22C55E,
    forEveryProject: true,
    rules: [
      PackRule(
        _tests,
        'Esegui i test prima di dire che un lavoro è finito.',
        must: true,
        scopes: _agentWork,
      ),
      PackRule(
        _tests,
        'Mai saltare o spegnere un test per farlo passare.',
        must: true,
      ),
      PackRule(_tests, 'Un bug corretto ha un test che lo avrebbe trovato.'),
    ],
  ),
  RulePack(
    id: 'semantic-commits',
    name: 'Commit semantici',
    summary: 'feat/fix in inglese, un commit per cosa',
    category: RulePackCategory.quality,
    mark: '⎇',
    color: 0xFFA855F7,
    rules: [
      PackRule(
        _git,
        'Messaggi di commit semantici in inglese (feat:, fix:, docs:, test:).',
      ),
      PackRule(_git, 'Un commit per una cosa sola, col perché nel messaggio.'),
      PackRule(_git, 'Mai push né force push senza chiedere.', must: true),
    ],
  ),
  RulePack(
    id: 'small-steps',
    name: 'Piccoli passi',
    summary: 'una modifica per volta, niente refactor nascosti',
    category: RulePackCategory.quality,
    mark: '↘',
    color: 0xFFF59E0B,
    rules: [
      PackRule(
        _code,
        'Una modifica per volta: niente refactor che nessuno ha chiesto.',
      ),
      PackRule(
        _code,
        'Lavoro in più trovato per strada: lo segnali, non lo fai.',
      ),
      PackRule(_code, 'Cambia il minimo di file che serve.'),
    ],
  ),
  RulePack(
    id: 'docs',
    name: 'Documentazione',
    summary: 'README aggiornato, commenti sul perché',
    category: RulePackCategory.quality,
    mark: '¶',
    color: 0xFF64748B,
    rules: [
      PackRule(
        _code,
        'Il README dice come si avvia il progetto, ed è aggiornato.',
      ),
      PackRule(_code, 'I commenti spiegano il perché, non il cosa.'),
      PackRule(
        _code,
        'Una funzione pubblica nuova ha il suo commento di documentazione.',
      ),
    ],
  ),
  // ── Sicurezza e dati ───────────────────────────────────────────────────
  RulePack(
    id: 'security',
    name: 'Sicurezza',
    summary: 'segreti, dipendenze, comandi distruttivi',
    category: RulePackCategory.security,
    mark: 'S',
    color: 0xFFEF4444,
    forEveryProject: true,
    rules: [
      PackRule(_sec, 'Mai toccare .env e chiavi senza chiedere.', must: true),
      PackRule(
        _sec,
        'Mai scrivere una chiave o una password nel codice.',
        must: true,
      ),
      PackRule(
        _sec,
        'Niente comandi distruttivi (rm -rf, drop, reset --hard) senza chiedere.',
        must: true,
      ),
      PackRule(_sec, 'Niente dipendenze nuove senza approvazione.'),
    ],
  ),
  RulePack(
    id: 'privacy',
    name: 'Privacy e GDPR',
    summary: 'dati personali, consenso, log puliti',
    category: RulePackCategory.security,
    mark: '§',
    color: 0xFFDC2626,
    rules: [
      PackRule(
        _data,
        'Raccogli solo i dati personali che servono davvero.',
        must: true,
      ),
      PackRule(
        _data,
        'Niente dati personali nei log né nei messaggi di errore.',
        must: true,
      ),
      PackRule(_data, 'Niente tracciamento o statistiche senza consenso.'),
      PackRule(
        _data,
        'Ogni dato personale nuovo va scritto nella informativa privacy.',
      ),
    ],
  ),
  RulePack(
    id: 'database',
    name: 'Database',
    summary: 'migrazioni, mai drop, backup prima',
    category: RulePackCategory.security,
    mark: 'DB',
    color: 0xFF0D9488,
    rules: [
      PackRule(
        _data,
        'Ogni cambio allo schema è una migrazione, mai a mano.',
        must: true,
      ),
      PackRule(
        _data,
        'Mai DROP né DELETE senza WHERE senza chiedere.',
        must: true,
      ),
      PackRule(_data, 'Prima di una migrazione rischiosa, un backup.'),
      PackRule(
        _data,
        'Query con parametri, mai stringhe concatenate.',
        must: true,
      ),
    ],
  ),
  // ── Interfaccia ────────────────────────────────────────────────────────
  RulePack(
    id: 'accessibility',
    name: 'Accessibilità AA',
    summary: 'contrasto, etichette, tastiera',
    category: RulePackCategory.interface,
    mark: 'A',
    color: 0xFF22C55E,
    rules: [
      PackRule(_ui, 'Contrasto del testo almeno 4,5:1.'),
      PackRule(
        _ui,
        'Ogni pulsante con sola icona ha una etichetta per i lettori di schermo.',
        must: true,
      ),
      PackRule(_ui, 'Tutto si usa anche con la tastiera.'),
    ],
  ),
  RulePack(
    id: 'design-system',
    name: 'Design system',
    summary: 'componenti e colori del brand del Kit',
    category: RulePackCategory.interface,
    mark: '◆',
    color: 0xFFF4634E,
    kinds: {ProjectKind.flutter, ProjectKind.web, ProjectKind.node},
    rules: [
      PackRule(
        _ui,
        'Colori e font solo dal brand del Kit, mai valori scritti a mano.',
        must: true,
      ),
      PackRule(_ui, 'Usa i componenti esistenti prima di crearne di nuovi.'),
      PackRule(_ui, 'Spaziature su una griglia di 8 px.'),
      PackRule(
        _ui,
        'Uno stato vuoto, uno di caricamento e uno di errore per ogni schermata.',
      ),
    ],
  ),
  RulePack(
    id: 'languages',
    name: 'Più lingue',
    summary: 'nessun testo fisso, tutte le lingue insieme',
    category: RulePackCategory.interface,
    mark: 'Lg',
    color: 0xFF8B5CF6,
    kinds: {ProjectKind.flutter},
    rules: [
      PackRule(
        _ui,
        "Nessun testo dell'interfaccia scritto nel codice.",
        must: true,
      ),
      PackRule(
        _ui,
        'Una chiave nuova si aggiunge in tutte le lingue insieme.',
        must: true,
      ),
      PackRule(_ui, 'Date, numeri e valute nel formato della lingua scelta.'),
    ],
  ),
  RulePack(
    id: 'mobile-first',
    name: 'Mobile prima',
    summary: 'schermi stretti, tocchi da 44 px',
    category: RulePackCategory.interface,
    mark: 'Mb',
    color: 0xFFEC4899,
    rules: [
      PackRule(_ui, 'Ogni schermata funziona da 360 px di larghezza.'),
      PackRule(_ui, 'Aree da toccare di almeno 44 px.'),
      PackRule(_ui, 'Niente che dipenda dal passaggio del mouse.'),
    ],
  ),
  // ── Come ti risponde ───────────────────────────────────────────────────
  RulePack(
    id: 'short-italian',
    name: 'Italiano breve',
    summary: 'frasi brevi, niente gergo, risultato prima',
    category: RulePackCategory.answers,
    mark: 'IT',
    color: 0xFFF4634E,
    rules: [
      PackRule(_ans, 'Rispondi breve, in italiano.', must: true),
      PackRule(_ans, 'Prima il risultato, poi i dettagli.'),
      PackRule(_ans, 'Niente gergo tecnico se non serve.'),
    ],
  ),
  RulePack(
    id: 'explain-changes',
    name: 'Spiega cosa cambi',
    summary: 'elenco dei file e perché',
    category: RulePackCategory.answers,
    mark: '?',
    color: 0xFFA78BFA,
    rules: [
      PackRule(
        _ans,
        'Alla fine elenca i file cambiati, con una riga sul perché.',
        scopes: _agentWork,
      ),
      PackRule(
        _ans,
        'Prima di modificare un file spiega cosa cambi.',
        scopes: {RuleScope.agent},
      ),
    ],
  ),
  RulePack(
    id: 'ask-first',
    name: 'Chiedi prima',
    summary: 'domande se ambiguo, conferme per i passi irreversibili',
    category: RulePackCategory.answers,
    mark: '!',
    color: 0xFFF59E0B,
    rules: [
      PackRule(
        _ans,
        'Se la richiesta si può leggere in più modi, chiedi quale.',
      ),
      PackRule(
        _ans,
        'Chiedi conferma prima di ogni passo che non si può annullare.',
        must: true,
      ),
      PackRule(_ans, 'Non inventare: se non sai, dillo.', must: true),
    ],
  ),
  // ── Creativo e contenuti ───────────────────────────────────────────────
  RulePack(
    id: 'brand-voice',
    name: 'Tono del brand',
    summary: 'voce del Kit, parole sì e no',
    category: RulePackCategory.creative,
    mark: 'Br',
    color: 0xFFE11D48,
    rules: [
      PackRule(_content, 'Scrivi con la voce del brand del Kit.', must: true),
      PackRule(_content, 'Usa le parole del progetto, sempre le stesse.'),
      PackRule(_content, 'Niente parole che il brand dice di evitare.'),
    ],
  ),
  RulePack(
    id: 'social',
    name: 'Social e campagne',
    summary: 'formati, invito all\'azione, niente nomi veri',
    category: RulePackCategory.creative,
    mark: '#',
    color: 0xFFD946EF,
    rules: [
      PackRule(_content, 'Ogni post ha un invito all\'azione chiaro.'),
      PackRule(
        _content,
        'Formati giusti per ogni social (4:5 feed, 9:16 storie e reel).',
      ),
      PackRule(
        _content,
        'Mai nomi o volti di persone vere senza il loro permesso.',
        must: true,
      ),
      PackRule(
        _content,
        'Niente pubblicazione senza la mia conferma.',
        must: true,
      ),
    ],
  ),
  RulePack(
    id: 'seo',
    name: 'SEO',
    summary: 'title, meta, alt, link interni',
    category: RulePackCategory.creative,
    mark: '↗',
    color: 0xFF84CC16,
    kinds: {ProjectKind.web},
    rules: [
      PackRule(_content, 'Ogni pagina ha title e meta description suoi.'),
      PackRule(_content, 'Ogni immagine ha un testo alternativo.'),
      PackRule(_content, 'Un solo h1 per pagina.'),
      PackRule(
        _content,
        'Link interni fra le pagine che parlano della stessa cosa.',
      ),
    ],
  ),
];

/// The pack with [id], or null.
RulePack? rulePackById(String id) {
  for (final p in kRulePacks) {
    if (p.id == id) return p;
  }
  return null;
}
