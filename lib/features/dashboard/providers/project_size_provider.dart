import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/project_kind.dart' show shellQuote;
import '../controllers/project_detail_provider.dart'
    show projectCommandRunnerProvider;
import '../controllers/system_metrics_provider.dart' show formatBytes;
import 'serial_command_queue.dart';

/// The `du` that measures the folder at [path].
///
/// It is the cheapest thing the machine can be asked: niced and ioniced so a
/// project on a busy disk does not slow the work in front of it, and cut at
/// 20 s (then killed after 2 more) so a folder the size of a home never holds
/// the queue. The path goes through [shellQuote]: a folder named `a'b $(x)`
/// is measured, never executed.
String projectSizeCommand(String path) =>
    'timeout -k 2 20 nice -n 19 ionice -c3 du -sb -- ${shellQuote(path)}';

final RegExp _duLine = RegExp(r'^(\d+)\t', multiLine: true);

/// The byte count in the output of [projectSizeCommand], or null where there
/// is none.
///
/// The runner returns stdout plus stderr, so a permission error can come
/// before the size: the first line that is `<digits><tab><path>` is the size.
/// A timeout, or output only on stderr, has no such line.
int? parseDuBytes(String output) {
  final match = _duLine.firstMatch(output);
  return match == null ? null : int.tryParse(match.group(1)!);
}

/// The one line the project sizes wait in: a `du` starts only when the one
/// before it has finished.
final projectSizeQueueProvider = Provider<SerialCommandQueue>(
  (ref) => SerialCommandQueue(ref.watch(projectCommandRunnerProvider)),
);

/// The size in bytes of the project folder at `path`, or null where it could
/// not be measured (a timeout, no permission, no shell).
///
/// Cached per path and never disposed: measured once, and again only on
/// «Rileggi» (`refreshProjects` invalidates the family), never on the return
/// to the window (`rescanProjects`). The queue starts the `du` a turn after
/// the read, so a card that watches this provider spawns nothing in its own
/// `build`; a failure is a null, never an error.
final projectSizeProvider = FutureProvider.family<int?, String>((
  ref,
  path,
) async {
  try {
    return parseDuBytes(
      await ref.read(projectSizeQueueProvider).run(projectSizeCommand(path)),
    );
  } catch (_) {
    return null;
  }
});

/// The size of the project at [path] as a card shows it: «…» while it is
/// being measured, «—» where it could not be, the size otherwise.
class ProjectSizeText extends ConsumerWidget {
  const ProjectSizeText({super.key, required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref
        .watch(projectSizeProvider(path))
        .when(
          data: (bytes) => bytes == null ? '—' : formatBytes(bytes),
          loading: () => '…',
          error: (_, _) => '—',
        );
    return Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.75),
        fontFamily: 'monospace',
        fontSize: 12,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
