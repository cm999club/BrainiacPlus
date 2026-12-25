import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../core/project_recipes/app_type.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import '../widgets/new_project/recipe_l10n.dart';
import 'workspace_scanner.dart';

extension WorkspaceProjectWords on WorkspaceProject {
  /// What the lists call it: a project of files by what it makes («Reel o
  /// storia»), one of code by its stack («Flutter»).
  String whatIn(AppLocalizations t) => madeOfFiles
      ? outcome?.labelIn(t) ?? AppType.creative.labelIn(t)
      : kind.displayName;
}
