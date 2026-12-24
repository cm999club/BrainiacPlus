import '../../../core/project_recipes/creative_recipes.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../automation/services/automation_origin.dart' show hidesCharacters;
import '../../craft_apps/craft_suite.dart' show craftSuite;
import 'phone_project_templates.dart';
import 'phone_session_api.dart' show PhoneApiError;

/// Un nome di progetto oltre questa lunghezza non è un nome.
const maxPhoneProjectName = 80;

/// I tipi di progetto che si creano dal telefono: solo i creativi (cartelle
/// e file, nessun comando da eseguire, nessuno strumento da installare).
/// Un'app o un servizio si creano dal computer, dove si vede cosa installa.
/// Per questo resta fuori anche `creative.3d`, che vuole Node e Blender.
List<Recipe> get phoneProjectRecipes => [
  for (final r in creativeRecipes)
    if (r.requires.isEmpty) r,
];

/// Un progetto da creare per il telefono: nome, ricetta, il brief del
/// modello scelto (vuoto senza modello) e le app ArtCraft da collegare.
typedef PhoneProjectAsk = ({
  String name,
  Recipe recipe,
  String brief,
  List<String> apps,
});

/// La richiesta `project.create` del telefono, letta e controllata: nome,
/// ricetta, modello e app, o un [PhoneApiError] con il motivo per la
/// persona. Senza `apps` le app sono quelle della ricetta.
PhoneProjectAsk readPhoneProjectCreate(Map<String, Object?> params) {
  final rawName = params['name'];
  final name = rawName is String ? rawName.trim() : '';
  if (name.isEmpty) {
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
  final rawRecipe = params['recipe'];
  final id = rawRecipe is String ? rawRecipe : 'creative.video';
  final recipe = phoneProjectRecipes.where((r) => r.id == id).firstOrNull;
  if (recipe == null) {
    throw const PhoneApiError(
      'badRecipe',
      'Dal telefono si creano solo progetti creativi.',
    );
  }
  return (
    name: name,
    recipe: recipe,
    brief: _readTemplate(params['template'], recipe)?.brief() ?? '',
    apps: _readApps(params['apps'], recipe),
  );
}

PhoneProjectTemplate? _readTemplate(Object? raw, Recipe recipe) {
  if (raw == null || raw == '') return null;
  final found = (phoneProjectTemplates[recipe.id] ?? const [])
      .where((t) => t.id == raw)
      .firstOrNull;
  if (found == null) {
    throw const PhoneApiError(
      'badTemplate',
      'Questo modello non c\'è per questo tipo di progetto.',
    );
  }
  return found;
}

List<String> _readApps(Object? raw, Recipe recipe) {
  if (raw == null) return recipe.craftApps;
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

/// I tipi che il telefono offre (`project.recipes`): id, nome, una riga,
/// i modelli d'esempio e le app che si possono collegare (`on`: quelle
/// della ricetta; «Scegli tu le app» le offre tutte, spente).
Map<String, Object?> phoneProjectRecipesJson() => {
  'recipes': [
    for (final r in phoneProjectRecipes)
      {
        'id': r.id,
        'label': r.label,
        'blurb': r.blurb,
        'templates': [
          for (final t in phoneProjectTemplates[r.id] ?? const []) t.toJson(),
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
