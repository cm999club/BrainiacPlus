import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/panel_windows.dart';
import '../../companion/window/core_window_app.dart';
import '../../terminal/terminal_screen.dart';
import '../control_center/control_center_app.dart';
import '../widgets/hud/hud_theme.dart';
import 'agent_runs_window.dart';
import 'document_window.dart';
import 'projects_window.dart';
import 'system_monitor_window.dart';

/// The root of a detached window. Reads which panel it is from its launch
/// argument and builds only that.
///
/// A window that cannot tell what it is supposed to be says so instead of
/// showing an empty frame: a blank detached window is indistinguishable
/// from a hung one.
///
/// Closing the window only hides it (destroying it crashes the whole app,
/// see linux/runner/my_application.cc), so the runner sends «closed» on
/// [panelChannel] and the panel is taken down here: a hidden terminal must
/// not keep its shell, nor a hidden monitor keep polling.
class PanelWindowApp extends StatefulWidget {
  final PanelWindowArgs? args;
  final MethodChannel channel;

  const PanelWindowApp({
    super.key,
    required this.args,
    this.channel = panelChannel,
  });

  factory PanelWindowApp.fromArgument(String argument) =>
      PanelWindowApp(args: PanelWindowArgs.decode(argument));

  static const panelChannel = MethodChannel('brainiac/panel');

  @override
  State<PanelWindowApp> createState() => _PanelWindowAppState();
}

class _PanelWindowAppState extends State<PanelWindowApp> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.channel.setMethodCallHandler((call) async {
      if (call.method == 'closed' && mounted) setState(() => _closed = true);
    });
  }

  @override
  void dispose() {
    widget.channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_closed) return const SizedBox.shrink();
    final args = widget.args;
    final theme = ThemeData.dark(
      useMaterial3: true,
    ).copyWith(scaffoldBackgroundColor: HudTheme.background);

    final current = args;
    if (current == null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'BrainiacPlus',
        theme: theme,
        home: const _UnknownPanel(),
      );
    }

    // The document editor brings its own MaterialApp (it predates panels and
    // is self-contained); the rest are plain screens that need one here.
    if (current.panel == DetachablePanel.document) {
      return DocumentWindowApp(
        path: current.extras['path'] ?? '',
        title: current.title,
        project: current.extras['project'],
      );
    }

    // The control center has its own MaterialApp too: its language comes
    // from the app, and its window is transparent around the card.
    if (current.panel == DetachablePanel.control) {
      return const ControlCenterApp();
    }
    if (current.panel == DetachablePanel.core) return const CoreWindowApp();

    return ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        title: current.title,
        theme: theme,
        home: switch (current.panel) {
          DetachablePanel.terminal => const TerminalScreen(detachable: false),
          DetachablePanel.monitor => const SystemMonitorWindow(),
          DetachablePanel.agents => const AgentRunsWindow(),
          DetachablePanel.projects => const ProjectsWindow(),
          DetachablePanel.document ||
          DetachablePanel.core ||
          DetachablePanel.control => const SizedBox.shrink(),
        },
      ),
    );
  }
}

class _UnknownPanel extends StatelessWidget {
  const _UnknownPanel();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.help_outline, size: 34, color: Colors.white38),
            const SizedBox(height: 14),
            const Text(
              'Questa finestra non sa cosa mostrare.',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              'È stata aperta senza dire quale pannello contenere. '
              'Chiudila e riprova dalla finestra principale.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: Colors.white.withValues(alpha: 0.6),
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
