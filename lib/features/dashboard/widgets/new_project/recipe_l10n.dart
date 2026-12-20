// Nomi e descrizioni dei tipi e delle ricette nella lingua dell'app. Il
// catalogo (`core/project_recipes/`) resta italiano: è Dart puro, lo legge
// anche `tool/recipe_smoke.dart`, e le sue parole sono il ripiego.
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/project_recipes/app_type.dart';
import '../../../../core/project_recipes/recipe.dart';
import 'type_families.dart';

extension AppTypeL10n on AppType {
  String get _key => this == AppType.other ? 'otherType' : name;
  String labelIn(AppLocalizations t) => t.npTypeLabel(_key, label);
  String blurbIn(AppLocalizations t) => t.npTypeBlurb(_key, blurb);
}

extension RecipeL10n on Recipe {
  String get _key => id.replaceAll('.', '_').replaceAll('-', '_');
  String labelIn(AppLocalizations t) => t.npRecipeLabel(_key, label);
  String blurbIn(AppLocalizations t) => t.npRecipeBlurb(_key, blurb);
}

extension TypeFamilyL10n on TypeFamily {
  String labelIn(AppLocalizations t) => t.npFamilyLabel(name, label);
  String blurbIn(AppLocalizations t) => t.npFamilyBlurb(name, blurb);
}

/// [ideaExamples] in the app's language (the Italian list is the fallback).
List<String> ideaExamplesIn(AppLocalizations t) => [
  t.npiExample0,
  t.npiExample1,
  t.npiExample2,
  t.npiExample3,
];
