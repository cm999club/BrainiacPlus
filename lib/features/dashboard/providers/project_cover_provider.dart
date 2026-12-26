import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../craft_apps/craft_previews.dart';
import '../services/work_files.dart';

/// A picture and when it was made.
typedef ProjectCover = ({String path, DateTime modified});

/// The picture a project of files shows itself with in the lists: the last
/// one finished (`exports/`), or a still of the last video. Null when there
/// is none.
///
/// Read off the build and kept per path, like the card's identity: read again
/// by «Rileggi» and when the project's page is closed.
final projectCoverProvider = FutureProvider.family<ProjectCover?, String>(
  (ref, path) => Future(() => coverOf(path)),
);

/// See [projectCoverProvider]. [stillOf] draws the still of a video.
Future<ProjectCover?> coverOf(
  String projectPath, {
  Future<String?> Function(String video) stillOf = videoFrame,
}) async {
  final done = await readShelf(p.join(projectPath, WorkFiles.doneDir));
  for (final f in done) {
    if (isDraft(f.name)) continue;
    switch (previewKindFor(f.path)) {
      // A drawing (.svg) is not a picture the lists can show: the next one.
      case CraftPreviewKind.image
          when f.bytes <= kPreviewMaxImageBytes &&
              p.extension(f.path).toLowerCase() != '.svg':
        return (path: f.path, modified: f.modified);
      case CraftPreviewKind.video:
        final still = await stillOf(f.path);
        if (still != null && File(still).existsSync()) {
          return (path: still, modified: f.modified);
        }
      case _:
    }
  }
  return null;
}
