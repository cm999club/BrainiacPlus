import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../core/project_recipes/app_type.dart';
import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import '../widgets/new_project/recipe_l10n.dart';
import 'workspace_scanner.dart';

extension WorkspaceProjectWords on WorkspaceProject {
  /// What the project makes, when it is known: «Reel o storia», «Bot
  /// Telegram». An empty project makes nothing yet.
  ProjectOutcome? get makes =>
      outcome?.art == OutcomeArt.blank ? null : outcome;

  /// What the lists call it: by what it makes, else by its stack
  /// («Flutter»).
  String whatIn(AppLocalizations t) =>
      makes?.labelIn(t) ??
      (madeOfFiles ? AppType.creative.labelIn(t) : kind.displayName);

  /// The same with the stack beside it, where there is room: «Bot Telegram ·
  /// Node». A project of files has none.
  String whatInFullIn(AppLocalizations t) => makes == null || madeOfFiles
      ? whatIn(t)
      : '${whatIn(t)} · ${kind.displayName}';
}
