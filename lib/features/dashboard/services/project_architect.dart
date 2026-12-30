import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;

import '../../../core/model_params/model_params.dart';
import '../../../core/project_recipes/app_type.dart';
import '../../../core/project_recipes/catalogue.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../../core/services/ollama_service.dart';
import '../../../core/services/project_kind.dart';

/// Toglie il recinto ```json ... ``` che i modelli locali aggiungono spesso
/// attorno a un blocco che hanno comunque scritto come JSON puro.
String _stripCodeFence(String raw) {
  final trimmed = raw.trim();
  final fence = RegExp(r'^```(?:json)?\s*([\s\S]*?)\s*```$');
  final match = fence.firstMatch(trimmed);
  return match != null ? match.group(1)!.trim() : trimmed;
}

/// Il primo oggetto JSON bilanciato E valido nel testo — non solo la prima
/// graffa: un preambolo del modello può contenerne una civetta prima del
/// payload vero («Ecco un esempio di {"nota": "formato"}: {...}»
/// bilancerebbe e decodificherebbe pulito sulla prima, dando un JSON
/// valido ma sbagliato invece di quello vero). [accept] lascia a chi
/// chiama dire cosa riconosce come «il proprio» oggetto (es. una chiave
/// attesa) — senza, una civetta che decodifica come Map la spunterebbe
/// comunque. Un candidato scartato fa riprovare dalla graffa successiva.
String? _extractJsonObject(
  String raw, {
  bool Function(Map<String, dynamic>)? accept,
}) {
  final text = _stripCodeFence(raw);
  var searchFrom = 0;
  while (true) {
    final start = text.indexOf('{', searchFrom);
    if (start == -1) return null;
    final candidate = _balancedObjectAt(text, start);
    if (candidate != null) {
      final decoded = _tryDecodeMap(candidate);
      if (decoded != null && (accept == null || accept(decoded))) {
        return candidate;
      }
    }
    searchFrom = start + 1;
  }
}

/// La sotto-stringa bilanciata che inizia a [start] contando le parentesi
/// e ignorando quelle dentro le stringhe — a differenza di un regex «fino
/// alla prima `}`», non si rompe su un array o un oggetto annidato. Null
/// se il testo finisce prima che le parentesi tornino a zero.
String? _balancedObjectAt(String text, int start) {
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var i = start; i < text.length; i++) {
    final c = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (c == '\\') {
        escaped = true;
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    if (c == '"') {
      inString = true;
    } else if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) return text.substring(start, i + 1);
    }
  }
  return null;
}

Map<String, dynamic>? _tryDecodeMap(String candidate) {
  try {
    final decoded = jsonDecode(candidate);
    return decoded is Map ? decoded.cast<String, dynamic>() : null;
  } on FormatException {
    return null;
  }
}

/// What the assistant proposes for an intent: one call, already mapped onto
/// the catalogue. The brief is not here — [composeBuildBrief] builds it from
/// these fields, so changing the stack never needs another LLM call.
class ProjectProposal {
  final String name;
  final AppType type;
  final Recipe recipe;

  /// The model named no recipe, or one outside the offered list: the
  /// type's recommended one was used. Shown, never hidden.
  final bool recipeWasDefaulted;
  final String description;

  /// What the project should do, at most 6, one line each.
  final List<String> features;

  const ProjectProposal({
    required this.name,
    required this.type,
    required this.recipe,
    required this.recipeWasDefaulted,
    required this.description,
    required this.features,
  });
}

enum ProposeFailure {
  /// The backend is off, unreachable, or too slow.
  noAnswer,

  /// It answered with something that is not a proposal.
  unreadable,

  /// The user pressed «Annulla».
  cancelled,
}

class ProposeOutcome {
  final ProjectProposal? proposal;
  final ProposeFailure? failure;

  const ProposeOutcome.ok(ProjectProposal this.proposal) : failure = null;
  const ProposeOutcome.failed(ProposeFailure this.failure) : proposal = null;
}

/// The visible recipes, the default offer of [buildProposePrompt].
List<Recipe> get offeredRecipes => [
  for (final r in recipeCatalogue)
    if (!r.hidden) r,
];

/// One prompt: the intent, the recipes that can actually be built here,
/// and — when the user pinned a card — the type as a constraint.
String buildProposePrompt(
  String intent, {
  required List<Recipe> recipes,
  AppType? pinned,
}) {
  final list = [
    for (final r in recipes)
      if (pinned == null || r.type == pinned)
        '- ${r.id} (${r.type.label}): ${r.label} — ${r.blurb}',
  ].join('\n');
  return '''
Sei l'architetto di BrainiacPlus. Una persona descrive il progetto che vuole
creare; tu scegli come costruirlo tra gli stack disponibili qui sotto.
${pinned == null ? '' : 'La persona ha già scelto il tipo: ${pinned.label}. Scegli uno stack di quel tipo.\n'}
Stack disponibili (usa l'id esatto):
$list

Rispondi SOLO con un oggetto JSON, nessun altro testo, in questa forma:

{"name": "nome_breve", "recipe": "id dello stack", "description": "una frase su cosa fa", "features": ["funzione 1", "funzione 2"]}

Se la richiesta non è un programma da eseguire (note, documenti, raccolte di
file), scegli lo stack di tipo ${AppType.other.label}.
Al massimo 6 "features": cose concrete che l'utente potrà fare, in ordine di
costruzione, specifiche di QUESTO progetto. Niente setup, test o deploy.

Richiesta: "$intent"
''';
}

/// Reasoning models open with `<think>…</think>`: drop it, and an
/// unterminated one too (the answer was cut while still thinking).
String _stripThinking(String raw) {
  final closed = raw.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '');
  final open = closed.indexOf('<think>');
  return open == -1 ? closed : closed.substring(0, open);
}

/// Maps the model's answer onto the catalogue. Null when there is no
/// proposal in it. A recipe id outside [recipes] falls back to the type's
/// recommended one (the type from the answer, else [pinned], else the
/// intent's keywords, else «Altro»).
ProjectProposal? parseProposal(
  String raw, {
  required String intent,
  required List<Recipe> recipes,
  AppType? pinned,
}) {
  final jsonText = _extractJsonObject(
    _stripThinking(raw),
    accept: (m) =>
        m.containsKey('recipe') ||
        m.containsKey('features') ||
        m.containsKey('name'),
  );
  if (jsonText == null) return null;
  final m = _tryDecodeMap(jsonText)!;

  final id = m['recipe']?.toString().trim() ?? '';
  var recipe = recipes.where((r) => r.id == id).firstOrNull;
  if (recipe != null && pinned != null && recipe.type != pinned) recipe = null;
  final defaulted = recipe == null;
  if (recipe == null) {
    final typeWord = m['type']?.toString().toLowerCase();
    final type =
        pinned ??
        AppType.values.where((t) => t.name == typeWord).firstOrNull ??
        recipeById(id)?.type ??
        matchAppType(intent) ??
        AppType.other;
    recipe =
        recipes.where((r) => r.type == type && r.recommended).firstOrNull ??
        recipes.where((r) => r.type == type).firstOrNull ??
        recipes.where((r) => r.type == AppType.other).firstOrNull;
    if (recipe == null) return null;
  }

  final rawFeatures = m['features'];
  final seen = <String>{};
  final features = <String>[
    if (rawFeatures is List)
      for (final f in rawFeatures)
        if (f.toString().trim().isNotEmpty &&
            seen.add(f.toString().trim().toLowerCase()))
          f.toString().trim(),
  ].take(6).toList();

  return ProjectProposal(
    name: m['name']?.toString().trim() ?? '',
    type: recipe.type,
    recipe: recipe,
    recipeWasDefaulted: defaulted,
    description: m['description']?.toString().trim() ?? '',
    features: features,
  );
}

/// The agent's instructions, built from the plan the user sees — never
/// generated: changing the stack or a feature rebuilds it at once, and what
/// the user reads is exactly what gets queued.
String composeBuildBrief({
  required List<String> features,
  required Recipe recipe,
  String description = '',
}) {
  final items = [
    for (final f in features)
      if (f.trim().isNotEmpty) f.trim(),
  ];
  final what = description.trim();
  if (items.isEmpty && what.isEmpty) return '';
  return [
    'Costruisci ${what.isEmpty ? 'questo progetto' : what} '
        '(stack: ${recipe.label}).',
    '',
    if (items.isEmpty)
      'Comincia da una prima versione piccola che funziona, poi aggiungi il '
          'resto.'
    else ...[
      'Funzioni, in quest\'ordine:',
      for (var i = 0; i < items.length; i++) '${i + 1}. ${items[i]}',
    ],
    '',
    if (recipe.agentNotes.isNotEmpty) ...[
      'Note sullo stack: ${recipe.agentNotes}',
      '',
    ],
    'Spunta ogni funzione finita in .brainiac/plan.md. Prima di dire che '
        'hai finito, la verifica del progetto deve passare.',
  ].join('\n');
}

/// The agent's instructions for a project made of files (a reel, a deck):
/// the brief is where the choices are, so it is read first; the drafts and
/// what is ready have their folders. [made]: what it is, in the words the
/// user chose from («Reel o storia»).
String composeDraftBrief({
  required String made,
  required List<String> points,
  String description = '',
  bool hasMaterials = false,
}) {
  final items = [
    for (final p in points)
      if (p.trim().isNotEmpty) p.trim(),
  ];
  final what = description.trim();
  return [
    'Prepara la prima bozza: $made${what.isEmpty ? '' : '. $what'}'
        '${what.endsWith('.') ? '' : '.'}',
    '',
    'Prima leggi `brief.md`: dice formato, tono e cosa ci vuole.'
        '${hasMaterials ? ' Guarda anche il materiale in `inbox/`.' : ''}',
    if (items.isNotEmpty) ...[
      '',
      'Poi, in quest\'ordine:',
      for (var i = 0; i < items.length; i++) '${i + 1}. ${items[i]}',
    ],
    '',
    'Le bozze vanno in `assets/`, quello che è pronto in `exports/`. Se manca '
        'una scelta prendine una ragionevole e scrivila in `brief.md`.'
        '${items.isEmpty ? '' : ' Spunta ogni punto finito in '
                  '.brainiac/plan.md.'}',
  ].join('\n');
}

/// The local architect behind «Proponi un piano»: one call, mapped onto
/// the catalogue. It degrades honestly — no answer is a typed failure,
/// never an invented plan.
class ProjectArchitect {
  final OllamaService _ollama;

  /// How the call asks the model: the «Strumenti rapidi» profile's
  /// «Proponi un piano» row, read when [propose] starts — its length, its
  /// temperature, whether it reasons, and its time limit.
  final ModelParams Function() _params;

  ProjectArchitect({
    OllamaService? ollama,
    required ModelParams Function() params,
  }) : _ollama = ollama ?? OllamaService(),
       _params = params;

  /// One call: intent in, a proposal mapped onto [recipes] out. [cancel]
  /// aborts the request. Past the profile's time limit (90 s unless the user
  /// changed it, and no timer at all when there is none) the transport stops
  /// the call and it is reported as «no answer» — a model that slow is not
  /// usable from a wizard.
  Future<ProposeOutcome> propose(
    String intent, {
    List<Recipe>? recipes,
    AppType? pinned,
    CancelToken? cancel,
  }) async {
    // An experimental stack only for who names it.
    final offer = [
      for (final r in recipes ?? offeredRecipes)
        if (!r.experimental ||
            intent.toLowerCase().contains(r.kind.displayName.toLowerCase()))
          r,
    ];
    try {
      final reply = await _ollama.chat(
        [
          ChatMessage.user(
            buildProposePrompt(intent, recipes: offer, pinned: pinned),
          ),
        ],
        params: _params(),
        cancelToken: cancel,
      );
      final proposal = parseProposal(
        reply,
        intent: intent,
        recipes: offer,
        pinned: pinned,
      );
      return proposal == null
          ? const ProposeOutcome.failed(ProposeFailure.unreadable)
          : ProposeOutcome.ok(proposal);
    } on OllamaCancelledException {
      // Only the user's own «Annulla» ends a call this way: the time limit
      // has its own exception, which is «no answer» below.
      return const ProposeOutcome.failed(ProposeFailure.cancelled);
    } on OllamaException {
      return const ProposeOutcome.failed(ProposeFailure.noAnswer);
    }
  }
}
