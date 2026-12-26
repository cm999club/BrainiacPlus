import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/project_recipes/catalogue.dart';
import '../../../core/project_recipes/recipe.dart';

/// The stack and folder of the last project created, so the wizard can
/// offer «Come l'ultima volta» — one click for the user who always makes
/// the same kind of thing.
class LastCreation {
  static const prefsKey = 'new_project.last';

  final Recipe recipe;
  final String root;

  /// What was made with it (a `ProjectOutcome` id), when it was chosen.
  final String? outcome;

  const LastCreation(this.recipe, this.root, {this.outcome});

  /// Null for anything unreadable or a recipe the catalogue no longer has.
  static LastCreation? tryParse(String? raw) {
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return null;
      final recipe = recipeById('${m['recipe']}');
      final root = m['root'];
      if (recipe == null || recipe.hidden || root is! String) return null;
      final outcome = m['outcome'];
      return LastCreation(
        recipe,
        root,
        outcome: outcome is String ? outcome : null,
      );
    } on FormatException {
      return null;
    }
  }

  String encode() =>
      jsonEncode({'recipe': recipe.id, 'root': root, 'outcome': ?outcome});

  static Future<LastCreation?> load() async =>
      tryParse((await SharedPreferences.getInstance()).getString(prefsKey));

  Future<void> save() async =>
      (await SharedPreferences.getInstance()).setString(prefsKey, encode());
}

final lastCreationProvider = FutureProvider<LastCreation?>(
  (ref) => LastCreation.load(),
);

/// The folder last chosen with «Altra cartella…», kept on its own. It is not
/// a [LastCreation]: that is a project that was made, with the stack it was
/// made with, and only a real creation writes it. A folder picked and then
/// abandoned is still worth offering next time, as a plain folder.
class LastPickedRoot {
  static const prefsKey = 'new_project.lastRoot';

  static Future<String?> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(prefsKey);
    return raw == null || raw.isEmpty ? null : raw;
  }

  static Future<void> save(String root) async =>
      (await SharedPreferences.getInstance()).setString(prefsKey, root);
}

final lastPickedRootProvider = FutureProvider<String?>(
  (ref) => LastPickedRoot.load(),
);
