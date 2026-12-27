// I pannelli propri sulla plancia: gli stessi di un progetto (nota, lista,
// pulsanti, pagina, cartella, fatto dall'agente), con in più la cartella da
// cui prendono i file. Tutto sta nella `config` del widget: togliere un
// pannello si annulla come ogni altra modifica, e una versione vecchia lo
// tiene da parte senza perderlo (spec 2026-12-27-dashboard-canvas-design).
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/system_open.dart';
import '../../../../core/services/bookkeeping_io.dart' show appHomeDir;
import '../../../../core/widgets/heading_semantics.dart';
import '../../../ai_assistant/controllers/ai_chat_controller.dart';
import '../../../ai_assistant/controllers/chat_scope.dart'
    show requestChatScope;
import '../../controllers/chat_overlay_request_provider.dart';
import '../../controllers/projects_provider.dart';
import '../../custom_panels/create_panel_dialog.dart' show kPanelColors;
import '../../custom_panels/custom_panel_view.dart';
import '../../layout/custom_panels.dart';
import '../../services/project_runner.dart';
import '../../services/workspace_scanner.dart';
import '../../widgets/hud/hud_theme.dart';
import '../board_layout.dart';
import '../tile_frame.dart';
import '../tile_registry.dart';
import 'project_actions.dart';

/// Il tipo di un pannello proprio nel registro dei widget.
const String kCustomTileType = 'custom';

/// La cartella dei pannelli che non vengono da un progetto. Fuori da
/// `~/.brainiac`, che i lettori rifiutano, e nascosta a git: `~/BrainiacPlus`
/// può essere la copia di un repository.
String boardPanelsFolder() =>
    p.join(appHomeDir() ?? '', 'BrainiacPlus', 'plancia');

/// Crea [boardPanelsFolder] alla prima nota che ci va; null se non si può.
String? ensureBoardPanelsFolder() {
  final path = boardPanelsFolder();
  try {
    Directory(path).createSync(recursive: true);
    final ignore = File(p.join(path, '.gitignore'));
    if (FileSystemEntity.typeSync(ignore.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      ignore.writeAsStringSync('*\n');
    }
    return path;
  } on FileSystemException {
    return null;
  }
}

/// Un pannello proprio come sta nella `config` del suo widget.
class BoardPanel {
  const BoardPanel(this.panel, this.root);

  final CustomPanel panel;

  /// La cartella dei suoi file: un progetto, o [boardPanelsFolder].
  final String root;

  bool get fromProject => !p.equals(root, boardPanelsFolder());

  Map<String, Object?> toConfig() => {'panel': panel.toJson(), 'root': root};

  /// Null per una config che non si legge.
  static BoardPanel? of(BoardTile tile) {
    if (tile.type != kCustomTileType) return null;
    final panel = CustomPanel.tryFromJson(tile.config['panel']);
    final root = tile.config['root'];
    if (panel == null || root is! String || !p.isAbsolute(root)) return null;
    return BoardPanel(panel, root);
  }
}

/// Il nome di un widget com'è sulla plancia: di un pannello proprio, il suo
/// titolo.
String tileNameIn(BuildContext context, TileType? type, BoardTile tile) =>
    BoardPanel.of(tile)?.panel.title ??
    type?.labelIn(context) ??
    context.l10n.boardTileUnavailable;

/// L'icona di un widget com'è sulla plancia.
IconData? tileIconOf(TileType? type, BoardTile tile) {
  final own = BoardPanel.of(tile);
  return own == null ? type?.icon : customPanelIcon(own.panel.kind);
}

/// Un pannello proprio, nella sua cornice colorata.
class CustomPanelTile extends ConsumerWidget {
  const CustomPanelTile({super.key, required this.tile});

  final BoardTile tile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final own = BoardPanel.of(tile);
    if (own == null) {
      return TileFrame(
        title: context.l10n.boardTileLabel(kCustomTileType, ''),
        child: Text(
          context.l10n.boardPanelBroken,
          style: TextStyle(color: Colors.white.withValues(alpha: 0.75)),
        ),
      );
    }
    final panel = own.panel;
    final color = Color(panel.color);
    return Container(
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          color.withValues(alpha: 0.05),
          TileFrame.glassColor,
        ),
        borderRadius: BorderRadius.circular(TileFrame.radius),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(TileFrame.radius - 1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context, ref, own, color),
            Expanded(
              child: Padding(
                // I lati restano alla maniglia anche sopra una pagina web,
                // che è una vista del sistema disegnata sopra l'app.
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: Material(
                  type: MaterialType.transparency,
                  child: CustomPanelView(
                    key: ValueKey('board.panel.${panel.id}'),
                    panel: panel,
                    projectPath: own.root,
                    onOpenFile: (path) => openWithSystem(path),
                    onButton: (b) => _press(context, ref, own, b),
                    available: _actionsOf(own),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(
    BuildContext context,
    WidgetRef ref,
    BoardPanel own,
    Color color,
  ) => Container(
    height: 38,
    padding: const EdgeInsets.fromLTRB(14, 0, 10, 0),
    color: color.withValues(alpha: 0.12),
    child: Row(
      children: [
        Icon(customPanelIcon(own.panel.kind), size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: HeadingSemantics(
            level: 2,
            child: Text(
              own.panel.title,
              key: TileFrame.titleKey,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: TileFrame.titleColor,
              ),
            ),
          ),
        ),
        // Da quale progetto viene, e un clic per andarci.
        if (own.fromProject)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: TextButton(
              onPressed: () => _openProject(context, ref, own.root),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text(
                p.basename(own.root),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.7),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  static Set<PanelButtonAction> _actionsOf(BoardPanel own) => {
    PanelButtonAction.ask,
    if (own.panel.kind == CustomPanelKind.buttons && own.fromProject) ...{
      if (ProjectRunner.canRun(own.root)) PanelButtonAction.run,
      if (ProjectRunner.buildCommandFor(own.root) != null)
        PanelButtonAction.build,
      if (ProjectRunner.testCommandFor(own.root) != null)
        PanelButtonAction.test,
    },
  };

  static Future<WorkspaceProject?> _projectAt(
    WidgetRef ref,
    String root,
  ) async {
    final projects = await ref.read(workspaceProjectsProvider.future);
    for (final project in projects) {
      if (p.equals(project.path, root)) return project;
    }
    return null;
  }

  static Future<void> _openProject(
    BuildContext context,
    WidgetRef ref,
    String root,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final gone = context.l10n.projectFolderGone(p.basename(root));
    final project = await _projectAt(ref, root);
    if (project == null) {
      messenger?.showSnackBar(SnackBar(content: Text(gone)));
      return;
    }
    if (context.mounted) await ProjectActions.open(context, ref, project);
  }

  /// Un pulsante: un comando parte nella pagina del suo progetto, dov'è la
  /// console; una frase va alla chat, puntata su quel progetto.
  static Future<void> _press(
    BuildContext context,
    WidgetRef ref,
    BoardPanel own,
    PanelButton button,
  ) async {
    if (button.action != PanelButtonAction.ask) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final gone = context.l10n.projectFolderGone(p.basename(own.root));
      final project = await _projectAt(ref, own.root);
      if (project == null) {
        messenger?.showSnackBar(SnackBar(content: Text(gone)));
        return;
      }
      if (context.mounted) {
        await ProjectActions.command(context, ref, project, button.action);
      }
      return;
    }
    // Una chat al lavoro altrove non cambia progetto: la frase finirebbe a
    // quello sbagliato.
    if (own.fromProject && !requestChatScope(ref.read, own.root)) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.l10n.boardChatBusy)));
      return;
    }
    unawaited(
      ref.read(aiChatControllerProvider.notifier).sendComposed(button.text),
    );
    ref.read(chatOverlayRequestProvider.notifier).state++;
  }
}

/// «Impostazioni…» di un pannello proprio: il nome e il colore.
Widget customPanelSettings(
  BuildContext context,
  BoardTile tile,
  ValueChanged<Map<String, Object?>> onChanged,
) {
  final own = BoardPanel.of(tile);
  if (own == null) return Text(context.l10n.boardPanelBroken);
  void save(CustomPanel panel) =>
      onChanged(BoardPanel(panel, own.root).toConfig());
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextFormField(
        key: const ValueKey('board.panel.name'),
        initialValue: own.panel.title,
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(labelText: context.l10n.cpName),
        // Un nome vuoto non è un nome: resta quello di prima.
        onChanged: (v) {
          if (v.trim().isNotEmpty) save(own.panel.copyWith(title: v.trim()));
        },
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 10,
        children: [
          for (final (i, color) in kPanelColors.indexed)
            Semantics(
              button: true,
              selected: own.panel.color == color,
              label: '${context.l10n.cpColor} ${i + 1}',
              child: InkWell(
                key: ValueKey('board.panel.color.$i'),
                customBorder: const CircleBorder(),
                onTap: () => save(own.panel.copyWith(color: color)),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Color(color),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: own.panel.color == color
                          ? Colors.white
                          : HudTheme.background,
                      width: 2.5,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ],
  );
}
