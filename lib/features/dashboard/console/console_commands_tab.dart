import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/services/project_kind.dart';
import '../controllers/project_run_controller.dart';
import 'console_inventory.dart';
import 'console_service.dart';
import 'console_theme.dart';
import 'project_console.dart';
import 'project_sdks.dart';
import 'project_toolbox.dart';

/// The commands ready for a project, its own scripts first.
List<QuickCommand> readyCommands(WidgetRef ref, String path) => quickCommands(
  detectProjectKind(path),
  ref.read(consoleInventoryProvider(path)).packages?.manager,
  ProjectToolbox.namesIn(path),
  (f) => ProjectToolbox.readIn(path, f),
  python: 'python3',
);

/// Everything the project can do, one press away: each card says what it
/// runs and how it ended last time.
class ConsoleCommandsTab extends ConsumerWidget {
  final String projectPath;

  /// Runs it and shows its output.
  final ValueChanged<QuickCommand> onRun;

  /// Puts it in the field below, to be changed first.
  final ValueChanged<String> onEdit;

  const ConsoleCommandsTab({
    super.key,
    required this.projectPath,
    required this.onRun,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final console = ref.watch(projectConsoleProvider(projectPath));
    // The package manager is known once the files are read.
    ref.watch(
      consoleInventoryProvider(projectPath).select((i) => i.packages?.manager),
    );
    final ready = readyCommands(ref, projectPath);
    final known = {for (final c in ready) c.command};
    final typed = ref
        .read(projectConsoleProvider(projectPath).notifier)
        .typed
        .reversed
        .where((c) => !known.contains(c))
        .take(8);
    final groups = [
      (
        t.conCmdProject,
        ConsoleInk.orange,
        [
          for (final c in ready)
            if (c.label != c.command) c,
        ],
      ),
      (
        t.conCmdTools,
        ConsoleInk.violet,
        [
          for (final c in ready)
            if (c.label == c.command) c,
        ],
      ),
      (
        t.conCmdRecent,
        ConsoleInk.pink,
        [for (final c in typed) QuickCommand(c, c)],
      ),
    ];
    if (groups.every((g) => g.$3.isEmpty)) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            t.conCmdNone,
            textAlign: TextAlign.center,
            style: const TextStyle(color: ConsoleInk.dim, fontSize: 12.5),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      children: [
        for (final (title, color, commands) in groups)
          if (commands.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Text(
                title,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in commands)
                  _CommandCard(
                    command: c,
                    color: color,
                    last: console.tasks
                        .where((x) => x.command == c.command)
                        .lastOrNull
                        ?.run,
                    onRun: () => onRun(c),
                    onEdit: () => onEdit(c.command),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
      ],
    );
  }
}

class _CommandCard extends StatelessWidget {
  final QuickCommand command;
  final Color color;
  final ProjectRunState? last;
  final VoidCallback onRun;
  final VoidCallback onEdit;

  const _CommandCard({
    required this.command,
    required this.color,
    required this.last,
    required this.onRun,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final last = this.last;
    final (IconData icon, Color ink) = switch (last?.outcome) {
      RunOutcome.running => (Icons.more_horiz, ConsoleInk.orange),
      RunOutcome.succeeded => (Icons.check_circle, ConsoleInk.good),
      RunOutcome.failed ||
      RunOutcome.unstartable => (Icons.cancel, ConsoleInk.error),
      RunOutcome.stopped => (Icons.stop_circle, ConsoleInk.warning),
      _ => (Icons.play_arrow_rounded, color),
    };
    final started = last?.startedAt, ended = last?.endedAt;
    final below = [
      if (command.label != command.command) command.command,
      if (last != null && !last.running && started != null && ended != null)
        t.conTook(tookLabel(ended.difference(started))),
    ].join(' · ');
    return SizedBox(
      width: 252,
      child: Material(
        color: ConsoleInk.raised.withValues(alpha: 0.92),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: color.withValues(alpha: 0.28)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('console.command.${command.command}'),
          onTap: last?.running ?? false ? null : onRun,
          onSecondaryTap: onEdit,
          child: SizedBox(
            height: 46,
            child: Row(
              children: [
                const SizedBox(width: 11),
                Icon(icon, size: 18, color: ink),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        command.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ConsoleInk.mono.copyWith(height: 1.25),
                      ),
                      if (below.isNotEmpty)
                        Text(
                          below,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: ConsoleInk.dim,
                            fontSize: 11,
                            height: 1.3,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.edit_outlined,
                    size: 15,
                    color: ConsoleInk.dim,
                  ),
                  tooltip: t.conEditFirst,
                  onPressed: onEdit,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
