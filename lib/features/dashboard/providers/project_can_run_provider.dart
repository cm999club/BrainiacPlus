import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/project_runner.dart';

/// Whether the project at a path has something real to start. The default is
/// [ProjectRunner.canRun], which reads the disk synchronously (the manifest,
/// the detected stack, the toolchain's markers): a test replaces it, so no
/// test reads a real project folder.
final projectCanRunCheckProvider = Provider<bool Function(String path)>(
  (ref) => ProjectRunner.canRun,
);

/// Whether the card of the project at `path` offers «Avvia».
///
/// Cached per path and never disposed: the answer is read once, and again only
/// on «Rileggi» (`refreshProjects` invalidates the family), not on every
/// return to the window (`rescanProjects`).
///
/// The disk read is the check's, and it runs in a Timer event: `Future(() => …)`
/// does not call it inside the provider's build, so a card that watches this
/// provider never reads the disk in its own `build`. Until the answer lands
/// (one event later) the value is loading, and a card offers nothing.
final projectCanRunProvider = FutureProvider.family<bool, String>((ref, path) {
  // The check is taken now, not inside the event: a «Rileggi» that disposes
  // this provider before the event runs must not find `ref` dead.
  final check = ref.read(projectCanRunCheckProvider);
  return Future(() => check(path));
});
