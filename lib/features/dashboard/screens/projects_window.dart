import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/window_bus.dart';
import '../controllers/window_bus_provider.dart';
import '../widgets/hud/hud_background.dart';
import '../widgets/hud/projects_panel.dart';

/// La lista dei progetti, staccata in una finestra sua.
///
/// Legge il disco da sé; aprire un progetto invece è una richiesta alla
/// finestra principale, che possiede chat, runner e agenti. Qui non si
/// apre un secondo cervello: la GPU ne regge uno.
class ProjectsWindow extends StatefulWidget {
  /// Injectable so tests can drive the window without a real bus.
  final PanelWindowBus? bus;

  const ProjectsWindow({super.key, this.bus});

  @override
  State<ProjectsWindow> createState() => _ProjectsWindowState();
}

class _ProjectsWindowState extends State<ProjectsWindow> {
  late final PanelWindowBus _bus;

  @override
  void initState() {
    super.initState();
    _bus = widget.bus ?? PanelWindowBus(panelId: 'projects');
    _bus.join();
  }

  @override
  void dispose() {
    _bus.leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        remoteProjectOpenerProvider.overrideWithValue((project) {
          _bus.send(WindowActions.openProject, {'path': project.path});
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text('«${project.title}» aperto nella plancia'),
              duration: const Duration(seconds: 2),
            ),
          );
        }),
      ],
      child: Scaffold(
        body: HudBackground(
          child: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: const [ProjectsPanel(detachable: false)],
            ),
          ),
        ),
      ),
    );
  }
}
