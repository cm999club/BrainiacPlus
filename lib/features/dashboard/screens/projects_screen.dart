import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/bar/island_bar.dart';
import '../../../core/widgets/bar/bar_metrics.dart';
import '../../../core/widgets/page_nav.dart';
import '../board/tiles/projects/projects_view.dart';
import '../board/tiles/projects/projects_view_config.dart';
import '../widgets/hud/hud_background.dart';
import '../widgets/hud/projects_panel.dart' show rescanProjects;
import '../widgets/new_project/new_project_wizard.dart';

/// «Progetti» of the Binario: every project of the workspace on a page of
/// its own, with the same view the dashboard's widget has.
class ProjectsScreen extends ConsumerStatefulWidget {
  const ProjectsScreen({super.key});

  @override
  ConsumerState<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends ConsumerState<ProjectsScreen> {
  /// A project made outside the app shows up on the way back to the window.
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onResume: () {
      if (mounted) rescanProjects(ref);
    },
  );

  /// How the list looks, for as long as the page is open: the dashboard's
  /// widget keeps its own.
  ProjectsViewConfig _config = ProjectsViewConfig.defaults;

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    void create() => NewProjectWizard.show(context);
    return Scaffold(
      body: PageEscapeScope(
        child: HudBackground(
          child: SafeArea(
            child: Column(
              children: [
                IslandBar(
                  title: t.barProjects,
                  leading: const Icon(AppIcons.folder),
                  commands: [
                    IslandCommand(
                      icon: AppIcons.add,
                      label: t.barNewProject,
                      onTap: create,
                      primary: true,
                    ),
                  ],
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      BarMetrics.margin + 4,
                      4,
                      BarMetrics.margin + 4,
                      BarMetrics.margin,
                    ),
                    child: ProjectsView(
                      config: _config,
                      onConfig: (config) => setState(() => _config = config),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
