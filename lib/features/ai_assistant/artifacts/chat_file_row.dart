import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/widgets/bar/island_bar.dart';
import '../../../core/widgets/bar/rail_frame.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart' show Neon;
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../controllers/ai_chat_controller.dart' show activeProjectProvider;
import 'artifact_scope.dart';
import 'chat_file_io.dart';
import 'chat_file_view.dart';

/// Un file nella conversazione, di default: una riga sola, icona · nome ·
/// cosa è, che con un clic si apre nel pannello accanto alla chat. Vale per
/// gli artefatti della risposta e per i file veri (allegati, file scritti
/// da una run, percorsi citati): il contenuto non scorre mai nella
/// conversazione.
class ChatFileRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String meta;
  final bool isOpen;

  /// Una rotellina al posto dell'icona: l'artefatto si sta scrivendo.
  final bool busy;

  /// Null: la riga non si apre (un percorso relativo senza progetto), e
  /// [disabledReason] dice perché.
  final VoidCallback? onTap;
  final String? disabledReason;
  final Color accent;

  const ChatFileRow({
    super.key,
    required this.icon,
    required this.title,
    required this.meta,
    required this.onTap,
    this.isOpen = false,
    this.busy = false,
    this.disabledReason,
    this.accent = Neon.lilac,
  });

  static const height = 44.0;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final row = Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        hoverColor: Neon.violet.withValues(alpha: 0.12),
        splashColor: Neon.magenta.withValues(alpha: 0.12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(maxWidth: 560, minHeight: height),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: Colors.white.withValues(alpha: isOpen ? 0.09 : 0.045),
            border: Border.all(
              color: isOpen
                  ? Neon.magenta.withValues(alpha: 0.75)
                  : Colors.white.withValues(alpha: 0.11),
            ),
            boxShadow: [
              if (isOpen)
                BoxShadow(
                  color: Neon.magenta.withValues(alpha: 0.28),
                  blurRadius: 18,
                  spreadRadius: -6,
                ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 22,
                height: 22,
                child: busy
                    ? const Padding(
                        padding: EdgeInsets.all(3),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        icon,
                        size: 17,
                        color: enabled ? accent : Colors.white38,
                      ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: title,
                        style: TextStyle(
                          color: enabled ? Colors.white : Colors.white54,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      TextSpan(
                        text: '   $meta',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.55),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                isOpen ? AppIcons.panelRightOpen : AppIcons.chevronRight,
                size: 16,
                color: enabled
                    ? (isOpen ? Neon.magenta : Colors.white54)
                    : Colors.white24,
              ),
            ],
          ),
        ),
      ),
    );
    final labelled = Semantics(
      button: enabled,
      enabled: enabled,
      label: '$title, $meta',
      excludeSemantics: true,
      child: row,
    );
    if (disabledReason == null) return labelled;
    return Tooltip(message: disabledReason!, child: labelled);
  }
}

/// Un file vero del disco come riga. [path] è come l'ha scritto chi lo
/// nomina: un percorso relativo si legge dal progetto della chat.
class DiskFileRow extends StatelessWidget {
  final String path;

  const DiskFileRow({super.key, required this.path});

  @override
  Widget build(BuildContext context) {
    // Una bolla mostrata fuori dall'app (un test, un'anteprima) non ha i
    // provider: allora solo i percorsi assoluti si aprono.
    final scoped =
        context
            .getElementForInheritedWidgetOfExactType<
              UncontrolledProviderScope
            >() !=
        null;
    if (!scoped) return _row(context, null);
    return Consumer(
      builder: (context, ref, _) =>
          _row(context, ref.watch(activeProjectProvider)),
    );
  }

  Widget _row(BuildContext context, String? base) {
    final absolute = resolveChatPath(path, base: base);
    final scope = ArtifactScope.watch(context);
    final isOpen = absolute != null && scope?.openFile == absolute;
    final name = p.basename(path);
    // Dentro il progetto della chat basta la cartella nel progetto:
    // `lib/game`, non tutto il percorso dalla radice.
    final folder =
        absolute != null && base != null && p.isWithin(base, absolute)
        ? p.relative(p.dirname(absolute), from: base)
        : p.dirname(path);
    final meta = folder == '.' ? '' : _shortFolder(folder);
    return ChatFileRow(
      key: ValueKey('chat.file.$path'),
      icon: fileIconOf(path),
      title: name,
      meta: meta,
      isOpen: isOpen,
      accent: Neon.periwinkle,
      onTap: absolute == null ? null : () => openChatFile(context, absolute),
      disabledReason: absolute == null ? context.l10n.chatFileNoProject : null,
    );
  }

  /// La cartella senza la home davanti: `~/progetti/x/lib`.
  static String _shortFolder(String folder) {
    final home = RegExp(r'^/home/[^/]+');
    return folder.replaceFirst(home, '~');
  }
}

/// Apre il file [absolutePath]: nel pannello accanto alla chat quando c'è
/// posto, altrimenti in una pagina sua.
/// Chi ha già un editor dei file sullo schermo (la colonna del codice
/// della pagina del progetto) lo offre alle righe dei file della chat:
/// [open] risponde false quando quel file non lo può mostrare lì.
class ChatFileOpener extends InheritedWidget {
  final bool Function(String absolutePath) open;

  const ChatFileOpener({super.key, required this.open, required super.child});

  static ChatFileOpener? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatFileOpener>();

  @override
  bool updateShouldNotify(ChatFileOpener oldWidget) =>
      !identical(open, oldWidget.open);
}

void openChatFile(BuildContext context, String absolutePath) {
  if (ChatFileOpener.maybeOf(context)?.open(absolutePath) ?? false) return;
  final scope = ArtifactScope.maybeOf(context);
  if (scope != null && scope.dockable) {
    scope.showFile(absolutePath);
    return;
  }
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: HudTheme.background,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (BarHost.desktop)
                IslandBar(
                  title: p.basename(absolutePath),
                  leading: Icon(fileIconOf(absolutePath)),
                ),
              Expanded(
                child: ChatFileView(
                  path: absolutePath,
                  onClose: () => Navigator.of(context).maybePop(),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

IconData fileIconOf(String path) {
  final ext = p.extension(path).toLowerCase();
  return switch (ext) {
    '.md' || '.txt' || '.rst' => AppIcons.fileText,
    '.png' ||
    '.jpg' ||
    '.jpeg' ||
    '.gif' ||
    '.webp' ||
    '.svg' => AppIcons.fileImage,
    '.html' || '.htm' => AppIcons.globe,
    _ => AppIcons.fileCode,
  };
}
