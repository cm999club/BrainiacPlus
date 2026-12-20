/// The suite's words in the chosen language. Here, not in the catalogue:
/// `craft_suite.dart` and `craft_categories.dart` stay pure data.
library;

import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../craft_categories.dart';
import '../craft_suite.dart';

extension CraftCategoryL10n on CraftCategory {
  /// [label] in [t].
  String labelIn(AppLocalizations t) => t.cafCategory(name);
}

extension CraftAppL10n on CraftApp {
  /// [labelIt] in [t]; an app the table does not know keeps its own words.
  String labelIn(AppLocalizations t) =>
      t.cafAppLabel(kind == CraftAppKind.launcher ? 'launcher' : id, labelIt);

  /// [installHint] in [t].
  String installHintIn(AppLocalizations t) => kind == CraftAppKind.launcher
      ? t.cafInstallHintLauncher
      : t.cafInstallHintApp;
}
