import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/project_manifest.dart';

/// The name to show for the project at a path: the person's own, kept in its
/// manifest, else its folder's.
///
/// One small file, read once per path: `renameProject` reads it again.
final projectTitleProvider = Provider.family<String, String>(
  (ref, path) => projectTitleOf(path),
);

/// See [projectTitleProvider].
String projectTitleOf(String path) =>
    ProjectManifest.load(path)?.title ?? folderNameOf(path);

/// The last part of [path], with either separator.
String folderNameOf(String path) =>
    path.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).lastOrNull ?? path;
