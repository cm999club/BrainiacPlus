import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../widgets/hud/projects_panel.dart';
import '../board_controller.dart';
import '../board_layout.dart';
import '../tile_frame.dart';
import 'projects/projects_view.dart';
import 'projects/projects_view_config.dart';

/// «Progetti»: i progetti del workspace in griglia o in lista, con la loro
/// barra. Le scelte (vista, ordine, densità) sono nella `config` del widget
/// e si scrivono subito.
class ProjectsTile extends ConsumerStatefulWidget {
  const ProjectsTile({super.key, required this.tile});

  final BoardTile tile;

  @override
  ConsumerState<ProjectsTile> createState() => _ProjectsTileState();
}

class _ProjectsTileState extends ConsumerState<ProjectsTile> {
  /// Un progetto creato fuori compare quando si torna alla finestra. Solo
  /// la lista: le cache delle schede (dimensione, stato git, identità,
  /// avviabilità) le ripulisce «Rileggi».
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _rescan);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _rescan() {
    if (mounted) rescanProjects(ref);
  }

  /// Una scelta del menu, non un trascinamento: si scrive subito, senza
  /// aspettare la differita (su Linux l'app chiusa non smonta il container).
  void _save(ProjectsViewConfig config) {
    final controller = ref.read(boardControllerProvider.notifier);
    controller.setConfig(widget.tile.id, config.toConfig());
    unawaited(controller.flush());
  }

  @override
  Widget build(BuildContext context) {
    return TileFrame(
      title: context.l10n.boardTileLabel('projects', 'Progetti'),
      icon: AppIcons.folder,
      child: ProjectsView(
        config: ProjectsViewConfig.fromConfig(widget.tile.config),
        onConfig: _save,
        // «Ultimo progetto», se è sulla plancia, invita già a creare il
        // primo: due pulsanti grandi non direbbero di più.
        invite: ref.watch(
          boardControllerProvider.select(
            (board) => board.tiles.every((t) => t.type != 'lastProject'),
          ),
        ),
      ),
    );
  }
}
