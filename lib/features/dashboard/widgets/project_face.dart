import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/dated_file_image.dart';
import '../../../core/widgets/outcomes/outcome_art.dart';
import '../../../core/widgets/project_logo.dart';
import '../providers/project_card_identity_provider.dart';
import '../providers/project_cover_provider.dart';
import '../services/workspace_scanner.dart';

/// How a project shows itself in the lists: its logo when it has one, else,
/// for a project of files, the last picture it finished or the drawing of
/// what it makes; a letter for the rest.
class ProjectFace extends ConsumerWidget {
  final WorkspaceProject project;
  final double size;

  const ProjectFace({super.key, required this.project, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identity = ref
        .watch(projectCardIdentityProvider(project.path))
        .valueOrNull;
    final logo = ProjectLogo(
      projectPath: project.path,
      identity: identity,
      size: size,
    );
    if (!project.madeOfFiles || identity?.logo?.png != null) return logo;
    final cover = ref.watch(projectCoverProvider(project.path)).valueOrNull;
    final outcome = project.outcome;
    final Widget drawn = outcome == null
        ? logo
        : ColoredBox(
            color: outcomeColors(outcome.group).from.withValues(alpha: 0.18),
            // The drawings are wider than tall: their middle is enough.
            child: ClipRect(
              child: OverflowBox(
                maxWidth: size * 1.5,
                minWidth: size * 1.5,
                child: OutcomeArtView(outcome: outcome),
              ),
            ),
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: SizedBox.square(
        dimension: size,
        child: cover == null
            ? drawn
            : Image(
                image: ResizeImage(
                  DatedFileImage(File(cover.path), cover.modified),
                  width: _pixels,
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => drawn,
              ),
      ),
    );
  }

  /// How wide a cover is kept in memory.
  static const _pixels = 160;
}
