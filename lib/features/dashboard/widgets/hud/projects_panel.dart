import '../../../../core/widgets/bar/bar_places.dart';
import '../../services/project_runner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ai_assistant/controllers/ai_chat_controller.dart';
import '../../../ai_assistant/controllers/chat_scope.dart'
    show requestChatScope;
import '../../board/tiles/projects/projects_view.dart';
import '../../board/tiles/projects/projects_view_config.dart';
import '../../controllers/projects_provider.dart';
import '../../providers/project_can_run_provider.dart';
import '../../providers/project_card_identity_provider.dart';
import '../../providers/project_cover_provider.dart';
import '../../providers/project_git_facts_provider.dart';
import '../../providers/project_size_provider.dart';
import '../../screens/project_detail_screen.dart';
import '../../services/workspace_scanner.dart';
import 'hud_panel.dart';
import 'hud_theme.dart';

/// Dashboard panel listing the apps the assistant has built in its workspace.
/// Tapping one opens a HUD sheet with its details and an "open folder" action.
class ProjectsPanel extends ConsumerStatefulWidget {
  /// False inside the detached window itself: a window does not detach
  /// itself again.
  final bool detachable;

  const ProjectsPanel({super.key, this.detachable = true});

  @override
  ConsumerState<ProjectsPanel> createState() => _ProjectsPanelState();
}

class _ProjectsPanelState extends ConsumerState<ProjectsPanel> {
  /// La scansione del disco veniva fatta una volta sola per processo: un
  /// progetto creato dopo l'avvio non compariva fino al riavvio dell'app.
  /// Rileggerla quando si torna alla finestra copre il caso normale —
  /// creare la cartella fuori e tornare qui.
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _rescan);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  void _rescan() {
    if (mounted) rescanProjects(ref);
  }

  /// Aperto solo quando serve. Chiuso, la plancia resta il Core; la
  /// lista dei progetti è un posto in cui si entra, non un muro che si
  /// attraversa ogni volta per arrivare altrove.
  bool? _open;

  /// Le scelte della vista, solo per questo pannello: la finestra staccata
  /// parte dai default e non salva nulla (scrivere la plancia da un altro
  /// processo la coprirebbe).
  ProjectsViewConfig _config = ProjectsViewConfig.defaults;

  @override
  Widget build(BuildContext context) {
    final active = ref.watch(activeProjectProvider);
    // Con un progetto attivo si apre da sé: se ci stai lavorando, è il
    // contrario di un dettaglio. La scelta esplicita vince su entrambi.
    final open = _open ?? (active != null || !widget.detachable);

    if (!open) {
      final projects = ref.watch(workspaceProjectsProvider);
      return _CollapsedProjects(
        count: projects.maybeWhen(data: (l) => l.length, orElse: () => null),
        onOpen: () => setState(() => _open = true),
      );
    }

    return HudPanel(
      title: 'PROGETTI',
      icon: Icons.apps,
      trailing: widget.detachable
          ? IconButton(
              onPressed: () => setState(() => _open = false),
              icon: const Icon(Icons.unfold_less, size: 18),
              color: Colors.white.withValues(alpha: 0.5),
              tooltip: 'Richiudi',
            )
          : null,
      child: ProjectsView(
        config: _config,
        onConfig: (config) => setState(() => _config = config),
        detachable: widget.detachable,
        scrollable: false,
      ),
    );
  }
}

/// Rilegge la lista dei progetti, e solo quella: invalida
/// [workspaceProjectsProvider].
///
/// Gira al ritorno nella finestra (`AppLifecycleListener.onResume`) e
/// quando una cartella è sparita. Su Linux `onResume` scatta a ogni ritorno
/// nella finestra: qui non parte mai un `du` né un `git`.
void rescanProjects(WidgetRef ref) => ref.invalidate(workspaceProjectsProvider);

/// «Rileggi»: la lista dei progetti ([rescanProjects]) e poi ogni cache per
/// scheda.
///
/// Le cache per scheda si ripuliscono qui e mai in [rescanProjects], che
/// gira a ogni ritorno nella finestra: l'avviabilità
/// ([projectCanRunProvider]), l'identità da cui la scheda prende il logo
/// ([projectCardIdentityProvider]), la sua copertina
/// ([projectCoverProvider]), la dimensione della cartella
/// ([projectSizeProvider]: un `du`, in coda) e il suo stato git
/// ([projectGitFactsProvider]: un `git status`, nella sua coda). Le code non
/// rilanciano un comando che sta già girando.
void refreshProjects(WidgetRef ref) {
  rescanProjects(ref);
  ref.invalidate(projectCanRunProvider);
  ref.invalidate(projectCardIdentityProvider);
  ref.invalidate(projectCoverProvider);
  ref.invalidate(projectSizeProvider);
  ref.invalidate(projectGitFactsProvider);
}

/// Chi apre un progetto quando la lista vive in una finestra staccata: lì
/// non c'è chat né runner, quindi la richiesta va alla finestra principale.
/// Null nella plancia, dove si apre sul posto.
final remoteProjectOpenerProvider =
    Provider<void Function(WorkspaceProject project)?>((ref) => null);

/// Apre il dettaglio di [project]. Condiviso dalla scheda della plancia, dal
/// widget «Ultimo progetto» e dalla richiesta che arriva da una finestra
/// «Progetti» staccata. [autoRun] lo avvia appena aperto, [openFile] apre
/// quel file nel pannello del codice.
void openProjectDetail(
  BuildContext context,
  WidgetRef ref,
  WorkspaceProject project, {
  RunTarget? autoRun,
  String? openFile,
}) {
  // Il container si prende prima: quando la pagina si chiude la scheda (e il
  // suo context) può non esserci più.
  final container = ProviderScope.containerOf(context, listen: false);
  Navigator.of(context)
      .push(
        MaterialPageRoute(
          settings: const RouteSettings(name: BarPlaces.projectRoute),
          builder: (_) => ProjectDetailScreen(
            project: project,
            autoRunTarget: autoRun,
            initialFilePath: openFile,
            // Attraverso la guardia: con un compito in corso, la chat ci va
            // quando finisce.
            onWorkInChat: (p) => requestChatScope(ref.read, p.path),
          ),
        ),
      )
      // Nella pagina del progetto il Kit può aver salvato un'altra identità,
      // e si fanno commit e push o si scrive `.brainiac/project.json`: la
      // scheda rilegge il suo logo, il suo stato git (un `git` in coda, con
      // il suo timeout) e se si avvia, solo i suoi. La dimensione resta in
      // cache fino a «Rileggi».
      .then((_) {
        container.invalidate(projectCardIdentityProvider(project.path));
        container.invalidate(projectCoverProvider(project.path));
        container.invalidate(projectGitFactsProvider(project.path));
        container.invalidate(projectCanRunProvider(project.path));
      });
}

/// La riga chiusa: quanti progetti ci sono, e un modo per entrarci.
class _CollapsedProjects extends StatelessWidget {
  final int? count;
  final VoidCallback onOpen;

  const _CollapsedProjects({required this.count, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: HudTheme.panel.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
          ),
          child: Row(
            children: [
              Icon(
                Icons.apps,
                size: 17,
                color: HudTheme.accent.withValues(alpha: 0.6),
              ),
              const SizedBox(width: 12),
              Text(
                'Progetti',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              // Niente numero finché non è noto: «0» mentre la scansione
              // gira direbbe che non hai progetti.
              if (count != null)
                Text(
                  '$count',
                  style: TextStyle(
                    color: HudTheme.accent,
                    fontFamily: 'monospace',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const Spacer(),
              Icon(
                Icons.unfold_more,
                size: 18,
                color: Colors.white.withValues(alpha: 0.35),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
