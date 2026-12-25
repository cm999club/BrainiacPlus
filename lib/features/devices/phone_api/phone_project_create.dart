import '../../../core/l10n/l10n.dart';
import '../../../core/project_recipes/creative_recipes.dart';
import '../../../core/project_recipes/name_from_idea.dart';
import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../../core/widgets/outcomes/outcome_brief.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import '../../automation/services/automation_origin.dart' show hidesCharacters;
import '../../craft_apps/craft_suite.dart' show craftSuite;
import 'phone_session_api.dart' show PhoneApiError;

/// Un nome di progetto oltre questa lunghezza non è un nome.
const maxPhoneProjectName = 80;

/// Quanto può essere lunga la descrizione che arriva dal telefono.
const maxPhoneProjectDescription = 4000;

/// Quello che si crea da ogni telefono: cartelle e file, nessun comando da
/// eseguire e nessuno strumento da installare.
bool phoneMakesFiles(Recipe r) =>
    creativeRecipes.contains(r) && r.requires.isEmpty;

/// Le ricette di quei progetti, per un telefono che non conosce ancora la
/// galleria (`recipes` in `project.recipes`).
List<Recipe> get phoneProjectRecipes => [
  for (final r in creativeRecipes)
    if (phoneMakesFiles(r)) r,
];

/// Un progetto da creare per il telefono, letto e controllato.
class PhoneProjectAsk {
  final String name;

  /// Il nome l'ha proposto l'app: se la cartella c'è già ne prende uno
  /// libero.
  final bool autoName;

  /// Cosa si crea; null da un telefono di prima che ha detto solo la ricetta.
  final ProjectOutcome? outcome;
  final Recipe recipe;

  /// Di cosa parla, nelle parole della persona.
  final String description;

  /// Le scelte rapide (formato, durata, tono): scelta → opzione.
  final Map<String, String> choices;

  /// Le app ArtCraft da collegare.
  final List<String> apps;

  /// L'assistente comincia a costruire appena il progetto c'è.
  final bool start;

  const PhoneProjectAsk({
    required this.name,
    required this.recipe,
    this.autoName = false,
    this.outcome,
    this.description = '',
    this.choices = const {},
    this.apps = const [],
    this.start = false,
  });

  /// Il `brief.md` di un progetto fatto di file; vuoto per gli altri.
  String briefIn(AppLocalizations t) => switch (outcome) {
    final o? when o.creative => composeOutcomeBrief(
      t,
      o,
      description: description,
      picked: choices,
      points: o.pointsIn(t),
      // Quali file arrivano non si sa ancora: si dice dove.
      materials: const [''],
    ),
    _ => '',
  };
}

const _needsAgent = PhoneApiError(
  'refused',
  'Per creare questo il computer esegue dei comandi: accendi «Può far '
      'lavorare l\'agente» per questo telefono, nel pannello Telefoni del '
      'computer.',
);

/// La richiesta `project.create` del telefono, letta e controllata, o un
/// [PhoneApiError] con il motivo per la persona. [canRun]: questo telefono
/// può far lavorare l'agente, e allora crea anche ciò che esegue comandi.
///
/// Un telefono di prima manda `recipe` e `template`; uno nuovo `outcome`,
/// `description` e `choices`. Senza `apps` le app sono quelle di partenza.
PhoneProjectAsk readPhoneProjectCreate(
  Map<String, Object?> params, {
  AppLocalizations? l10n,
  bool canRun = false,
}) {
  final t = l10n ?? italianL10n;
  final outcome = _readOutcome(params);
  final recipe = outcome?.recipe ?? _readRecipe(params['recipe']);
  if (!phoneMakesFiles(recipe) && !canRun) throw _needsAgent;
  final description = _readDescription(params['description']);
  final named = _readName(params['name'], optional: outcome != null);
  return PhoneProjectAsk(
    name:
        named ??
        _short(titleFromIdea(description) ?? outcome?.labelIn(t) ?? ''),
    autoName: named == null || params['autoName'] == true,
    outcome: outcome,
    recipe: recipe,
    description: description,
    choices: _readChoices(params['choices'], outcome),
    apps: _readApps(params['apps'], outcome?.craftApps ?? recipe.craftApps),
    start:
        params['start'] == true &&
        canRun &&
        outcome != null &&
        !outcome.creative,
  );
}

String _short(String name) => name.length <= maxPhoneProjectName
    ? name
    : name.substring(0, maxPhoneProjectName);

String? _readName(Object? raw, {required bool optional}) {
  final name = raw is String ? raw.trim() : '';
  if (name.isEmpty) {
    if (optional) return null;
    throw const PhoneApiError('badName', 'Serve un nome per il progetto.');
  }
  if (name.length > maxPhoneProjectName) {
    throw const PhoneApiError(
      'badName',
      'Il nome è troppo lungo (massimo $maxPhoneProjectName caratteri).',
    );
  }
  if (hidesCharacters(name) || name.contains('/') || name.contains('\\')) {
    throw const PhoneApiError(
      'badName',
      'Il nome contiene caratteri che non vanno in un nome di cartella.',
    );
  }
  return name;
}

/// `outcome`, o `template`: è lo stesso elenco, con lo stesso id.
ProjectOutcome? _readOutcome(Map<String, Object?> params) {
  final said = params['outcome'];
  if (said != null) {
    return outcomeById(said is String ? said : null) ??
        (throw const PhoneApiError(
          'badOutcome',
          'Il computer non conosce questo tipo di progetto: aggiorna '
              'BrainiacPlus sul computer.',
        ));
  }
  final template = params['template'];
  if (template == null || template == '') return null;
  final recipe = _readRecipe(params['recipe']);
  final found = outcomeById(template is String ? template : null);
  if (found == null || found.recipeId != recipe.id) {
    throw const PhoneApiError(
      'badTemplate',
      'Questo modello non c\'è per questo tipo di progetto.',
    );
  }
  return found;
}

Recipe _readRecipe(Object? raw) {
  final id = raw is String ? raw : 'creative.video';
  return phoneProjectRecipes.where((r) => r.id == id).firstOrNull ??
      (throw const PhoneApiError(
        'badRecipe',
        'Questo telefono è di una versione di prima: aggiorna l\'app per '
            'creare progetti di questo tipo.',
      ));
}

String _readDescription(Object? raw) {
  if (raw == null) return '';
  if (raw is! String) {
    throw const PhoneApiError('badText', 'La descrizione non è testo.');
  }
  final text = raw.trim();
  if (text.length > maxPhoneProjectDescription) {
    throw const PhoneApiError(
      'badText',
      'La descrizione è troppo lunga (massimo $maxPhoneProjectDescription '
          'caratteri).',
    );
  }
  return text;
}

/// Ogni scelta sulla sua opzione: quella detta dal telefono se c'è, quella di
/// partenza altrimenti (un telefono più nuovo può averne una in più).
Map<String, String> _readChoices(Object? raw, ProjectOutcome? outcome) {
  if (outcome == null) return const {};
  final said = raw is Map ? raw : const {};
  return {
    for (final c in outcome.choices)
      c.id: switch (said[c.id]) {
        final String id when c.option(id) != null => id,
        _ => c.initial.id,
      },
  };
}

List<String> _readApps(Object? raw, List<String> start) {
  if (raw == null) return start;
  if (raw is! List) {
    throw const PhoneApiError('badApps', 'Le app scelte non sono un elenco.');
  }
  final known = {for (final a in craftSuite) a.id};
  final apps = <String>[];
  for (final a in raw) {
    if (a is! String || !known.contains(a)) {
      throw const PhoneApiError(
        'badApps',
        'Fra le app scelte ce n\'è una che il computer non conosce.',
      );
    }
    if (!apps.contains(a)) apps.add(a);
  }
  return apps;
}

/// Quello che il telefono può creare (`project.recipes`), nella lingua del
/// computer:
///
/// - `groups` e `outcomes`: la galleria del computer, con le scelte di ogni
///   voce e le parole che la trovano (`words`, per l'iPhone, che non ha
///   l'elenco dentro); `runs` è vero per ciò che esegue comandi, e
///   `canRunAgent` dice se questo telefono può crearlo;
/// - `recipes`: i soli progetti di file, coi modelli e le app, per un
///   telefono di prima.
Map<String, Object?> phoneProjectRecipesJson({
  AppLocalizations? l10n,
  bool canRun = false,
}) {
  final t = l10n ?? italianL10n;
  return {
    'canRunAgent': canRun,
    'groups': [
      for (final g in OutcomeGroup.values)
        {'id': g.name, 'label': g.labelIn(t)},
    ],
    'outcomes': [
      for (final o in projectOutcomes)
        {
          'id': o.id,
          'group': o.group.name,
          'label': o.labelIn(t),
          'blurb': o.blurbIn(t),
          'hint': o.hintIn(t),
          'words': [
            ...{...o.keywords, if (!o.creative) ...o.type.keywords},
          ],
          'files': o.creative,
          'runs': !phoneMakesFiles(o.recipe),
          'choices': [
            for (final c in o.choices)
              {
                'id': c.id,
                'label': c.labelIn(t),
                'start': c.initial.id,
                'options': [
                  for (final v in c.options)
                    {'id': v.id, 'label': v.labelIn(t, c)},
                ],
              },
          ],
          'requests': o.firstRequestsIn(t),
        },
    ],
    'recipes': [
      for (final r in phoneProjectRecipes)
        {
          'id': r.id,
          'label': r.label,
          'blurb': r.blurb,
          'templates': [
            for (final o in projectOutcomes)
              if (o.recipeId == r.id)
                {
                  'id': o.id,
                  'label': o.labelIn(t),
                  'blurb': o.blurbIn(t),
                  'format': _formatOf(o, t),
                },
          ],
          'apps': [
            for (final a in craftSuite)
              if (r.craftApps.isEmpty || r.craftApps.contains(a.id))
                {
                  'id': a.id,
                  'name': a.name,
                  'label': a.labelIt,
                  'on': r.craftApps.contains(a.id),
                },
          ],
        },
    ],
  };
}

/// Il formato in due parole, sull'anteprima («9:16 · 30 s»).
String _formatOf(ProjectOutcome o, AppLocalizations t) => [
  for (final c in o.choices)
    if (c.id == 'format' || c.id == 'length') c.initial.labelIn(t, c),
].join(' · ');
