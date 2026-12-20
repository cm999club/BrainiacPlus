import 'package:material_ui/material_ui.dart';

import '../../../core/platform/window_bus.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/models/run_verdict.dart';
import '../controllers/window_bus_provider.dart';
import '../widgets/hud/hud_theme.dart';

/// The agent queue, detached — the panel that could not be torn off until
/// there was a way to talk between windows.
///
/// It holds no queue of its own. It renders what the main window sends and
/// turns its buttons into requests sent back there: one queue, one truth,
/// in the process that actually runs the agents.
class AgentRunsWindow extends StatefulWidget {
  /// Injectable so the window can be driven by a fake bus in tests.
  final PanelWindowBus? bus;

  const AgentRunsWindow({super.key, this.bus});

  @override
  State<AgentRunsWindow> createState() => _AgentRunsWindowState();
}

class _AgentRunsWindowState extends State<AgentRunsWindow> {
  late final PanelWindowBus _bus;

  List<BackgroundTask> _tasks = const [];

  /// True until the main window has said anything. "Nothing yet" and "no
  /// runs" look identical on screen and mean very different things.
  bool _connected = false;

  @override
  void initState() {
    super.initState();
    _bus = widget.bus ?? PanelWindowBus(panelId: 'agents');
    _bus.onState(WindowTopics.agents, (payload) {
      if (!mounted) return;
      setState(() {
        _tasks = decodeAgentsSnapshot(payload);
        _connected = true;
      });
    });
    _bus.join();
  }

  @override
  void dispose() {
    _bus.leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
              child: Row(
                children: [
                  Text(
                    'AGENTI',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 4,
                      fontWeight: FontWeight.w700,
                      color: Colors.white.withValues(alpha: 0.6),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _connected
                        ? '${_tasks.where((t) => t.isActive).length} attivi'
                        : 'in collegamento…',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.white.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (!_connected) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_tasks.isEmpty) {
      return Center(
        child: Text(
          'Nessun agente in coda.',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      itemCount: _tasks.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) => _TaskRow(
        task: _tasks[_tasks.length - 1 - i],
        onCancel: (id) => _bus.send(WindowActions.cancelTask, {'id': id}),
        onRetry: (id) => _bus.send(WindowActions.retryTask, {'id': id}),
        onDismiss: (id) => _bus.send(WindowActions.dismissTask, {'id': id}),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  final BackgroundTask task;
  final void Function(String id) onCancel;
  final void Function(String id) onRetry;
  final void Function(String id) onDismiss;

  const _TaskRow({
    required this.task,
    required this.onCancel,
    required this.onRetry,
    required this.onDismiss,
  });

  Color get _color => switch (task.status) {
    TaskStatus.running => HudTheme.violet,
    TaskStatus.queued => HudTheme.accent,
    TaskStatus.completed => HudTheme.accent,
    TaskStatus.failed => HudTheme.amber,
    _ => Colors.white38,
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: _color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  task.status.name,
                  style: TextStyle(
                    fontSize: 10,
                    color: _color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (task.outcome != null) ...[
                const SizedBox(width: 6),
                Text(
                  task.outcome!.stopCode.label,
                  style: TextStyle(
                    fontSize: 10,
                    color: _verdictColor(task.outcome!.verdict),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              if (task.stepCount > 0)
                Text(
                  '${task.stepCount} passi',
                  style: const TextStyle(fontSize: 10.5, color: Colors.white60),
                ),
              const Spacer(),
              if (task.isActive)
                _action('Annulla', () => onCancel(task.id))
              else ...[
                _action('Riprova', () => onRetry(task.id)),
                _action('Rimuovi', () => onDismiss(task.id)),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            task.prompt,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, height: 1.35),
          ),
          // Il verdetto spiega l'esito; l'errore grezzo, quando c'è, resta
          // sotto per chi vuole il testo esatto.
          if (task.outcome != null) ...[
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _verdictIcon(task.outcome!.verdict),
                  size: 13,
                  color: _verdictColor(task.outcome!.verdict),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    task.outcome!.rationale,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: _verdictColor(task.outcome!.verdict),
                    ),
                  ),
                ),
              ],
            ),
          ] else if (task.error != null) ...[
            const SizedBox(height: 6),
            Text(
              task.error!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: HudTheme.amber),
            ),
          ],
        ],
      ),
    );
  }

  Widget _action(String label, VoidCallback onPressed) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: Colors.white70,
      minimumSize: const Size(0, 28),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const TextStyle(fontSize: 11.5),
    ),
    child: Text(label),
  );
}

/// Il verdetto ha i suoi colori, distinti dallo stato: «completata» e
/// «completata senza cambiare niente» hanno lo stesso stato e vanno lette
/// in modo diverso.
Color _verdictColor(RunVerdict verdict) => switch (verdict) {
  RunVerdict.passed => HudTheme.accent,
  RunVerdict.passedWithConditions => HudTheme.amber,
  RunVerdict.blocked => Colors.white54,
  RunVerdict.failed => Colors.redAccent,
};

IconData _verdictIcon(RunVerdict verdict) => switch (verdict) {
  RunVerdict.passed => Icons.check_circle_outline,
  RunVerdict.passedWithConditions => Icons.error_outline,
  RunVerdict.blocked => Icons.block,
  RunVerdict.failed => Icons.cancel_outlined,
};
