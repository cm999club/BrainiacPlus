import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/file_transfer.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../craft_colors.dart';
import '../craft_open_plan.dart';
import '../craft_previews.dart';
import '../craft_suite.dart';
import '../craft_suite_provider.dart';
import '../providers/craft_selection_provider.dart';
import 'craft_app_logo.dart';
import 'craft_file_actions.dart';
import 'craft_file_preview.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Una riga-file della lista «App creative»: la spunta, la miniatura, il nome,
/// il logo dell'app che lo apre e il menu «⋮». Pannello e card la usano
/// uguale, così le due liste si leggono allo stesso modo.
class CraftFileTile extends ConsumerWidget {
  const CraftFileTile({
    super.key,
    required this.projectPath,
    required this.path,
    required this.app,
    this.onOpen,
    this.selectable = true,
  });

  /// Il progetto della selezione: pannello e card dello stesso progetto
  /// spuntano le stesse righe.
  final String projectPath;
  final String path;

  /// L'app che apre il file.
  final CraftApp app;

  /// Null quando l'app non è installata: il logo resta, spento.
  final VoidCallback? onOpen;

  /// Con la spunta. Il pop-out della card la toglie: la spunta sta nel
  /// pannello che le è accanto.
  final bool selectable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(
      craftSelectionProvider(projectPath).select((s) => s.contains(path)),
    );
    final iconPath = ref.watch(
      craftSuiteProvider.select((s) => s.icons[app.id]),
    );
    final tint = craftAppColor(app);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: selected ? tint.withValues(alpha: 0.12) : null,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: selected ? tint.withValues(alpha: 0.45) : Colors.transparent,
        ),
      ),
      child: Row(
        children: [
          if (selectable) ...[
            Checkbox(
              key: ValueKey('craft.file.select.$path'),
              value: selected,
              activeColor: HudTheme.accent,
              onChanged: (on) => ref
                  .read(craftSelectionProvider(projectPath).notifier)
                  .setSelected(path, on ?? false),
            ),
            const SizedBox(width: 4),
          ],
          // La miniatura apre l'anteprima grande, dentro l'app.
          Tooltip(
            message: context.l10n.cafPreview,
            child: InkWell(
              key: ValueKey('craft.file.preview.$path'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => showCraftFilePreview(
                context,
                path: path,
                app: app,
                onOpen: onOpen,
              ),
              child: CraftFileThumb(path: path, app: app),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: CraftFileDraggable(
              path: path,
              child: Text(
                path.split('/').last,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13.5),
              ),
            ),
          ),
          const SizedBox(width: 4),
          craftOpenAppButton(
            app: app,
            key: ValueKey('craft.file.open.$path'),
            iconPath: iconPath,
            onPressed: onOpen,
          ),
          CraftFileMenu(path: path),
        ],
      ),
    );
  }
}

/// La miniatura di un file: l'immagine stessa, il primo fotogramma di un
/// video (dalla cache, o estratto con ffmpeg), altrimenti la tessera
/// dell'app. Un'immagine che non si legge, o che supera
/// [kPreviewMaxImageBytes], cade sulla tessera.
class CraftFileThumb extends StatefulWidget {
  const CraftFileThumb({
    super.key,
    required this.path,
    required this.app,
    this.size = 34,
    this.frameOf,
  });

  final String path;
  final CraftApp app;
  final double size;

  /// Chi dà il fotogramma di un video. Null in app: [videoFrame], con ffmpeg.
  /// Nei test un finto, così nessuno lancia processi.
  final Future<String?> Function(String path)? frameOf;

  @override
  State<CraftFileThumb> createState() => _CraftFileThumbState();
}

class _CraftFileThumbState extends State<CraftFileThumb> {
  /// Il fotogramma di un video, chiesto una volta per percorso.
  Future<String?>? _frame;

  /// Un'immagine si mostra solo se sta sotto il limite: misurata una volta per
  /// percorso, con una stat sola.
  bool _imageFits = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CraftFileThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) _load();
  }

  /// Si chiede una volta per percorso, non a ogni ricostruzione.
  void _load() {
    final kind = previewKindFor(widget.path);
    _imageFits =
        kind == CraftPreviewKind.image && imagePreviewFits(widget.path);
    final frameOf = widget.frameOf;
    _frame = kind != CraftPreviewKind.video
        ? null
        : frameOf != null
        ? frameOf(widget.path)
        : videoFrame(widget.path);
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final tile = CraftAppLogo(app: widget.app, size: size);
    final Widget child = switch (previewKindFor(widget.path)) {
      CraftPreviewKind.image => _imageFits ? _image(widget.path, tile) : tile,
      CraftPreviewKind.video => FutureBuilder<String?>(
        future: _frame,
        builder: (context, snapshot) {
          final frame = snapshot.data;
          return frame == null ? tile : _image(frame, tile);
        },
      ),
      CraftPreviewKind.other => tile,
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(width: size, height: size, child: child),
    );
  }

  Widget _image(String file, Widget fallback) => Image.file(
    File(file),
    width: widget.size,
    height: widget.size,
    // cacheWidth tiene in memoria, e nella cache dei decodificati, il bitmap a
    // 96 px di larghezza: nella cache entra la miniatura, non la foto a piena
    // risoluzione. Non risparmia la lettura: Image.file legge il file intero
    // prima di decodificarlo, e i formati che non sanno scendere di risoluzione
    // mentre decodificano (il PNG, di norma) passano dalla piena risoluzione.
    // Per questo un file oltre kPreviewMaxImageBytes non arriva qui.
    cacheWidth: 96,
    fit: BoxFit.cover,
    gaplessPlayback: true,
    errorBuilder: (_, _, _) => fallback,
  );
}

/// Il bottone da pannello: angoli stretti, del colore dato. Per le azioni
/// generiche il colore è l'accento dell'HUD; per quelle di un'app, il suo.
ButtonStyle craftPillStyle(Color color) => TextButton.styleFrom(
  foregroundColor: color,
  disabledForegroundColor: Colors.white.withValues(alpha: 0.5),
  backgroundColor: color.withValues(alpha: 0.10),
  disabledBackgroundColor: Colors.white.withValues(alpha: 0.04),
  side: BorderSide(color: color.withValues(alpha: 0.5)),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(9)),
  ),
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
  visualDensity: VisualDensity.compact,
);

/// La barra della selezione: compare solo con almeno un file spuntato.
///
/// In alto il conto e le azioni rapide (copia i file, solo dove c'è il runner
/// Linux; copia i percorsi; deseleziona). Sotto, «Apri con»: una proposta per
/// ogni app che apre i file spuntati, prima la consigliata (quella che ne
/// apre di più). Con più file la proposta chiede se aprirli insieme, in una
/// finestra, o separati, uno per finestra; con tipi diversi «Apri tutto» li
/// manda ognuno alla sua app.
///
/// [docked]: la barra è il piede di una finestra (il pannello staccato): bordo
/// in alto e angoli in alto, invece della pillola dentro la lista.
class CraftSelectionBar extends ConsumerWidget {
  const CraftSelectionBar({
    super.key,
    required this.projectPath,
    this.docked = false,
  });

  final String projectPath;
  final bool docked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(craftSelectionProvider(projectPath));
    // Conta e copia solo i file che ci sono ancora: uno cancellato dal disco
    // non è più un file da copiare. Il pannello toglie anche le sue spunte.
    final paths = _present(selected);
    final Widget body;
    if (paths.isEmpty) {
      body = const SizedBox(width: double.infinity);
    } else {
      final suite = ref.watch(craftSuiteProvider);
      body = _body(context, ref, paths, suite);
    }
    if (!docked) return paths.isEmpty ? const SizedBox.shrink() : body;
    // Nel piede la barra sale e scende invece di comparire di colpo.
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      alignment: Alignment.bottomCenter,
      child: paths.isEmpty ? const SizedBox(width: double.infinity) : body,
    );
  }

  Widget _body(
    BuildContext context,
    WidgetRef ref,
    List<String> paths,
    CraftSuiteState suite,
  ) {
    final notifier = ref.read(craftSelectionProvider(projectPath).notifier);
    final plan = planCraftOpen(paths);
    // Prima che la suite sia letta nessuna app è data per assente.
    final known = suite.loaded && suite.error == null;
    bool usable(CraftApp app) => !known || suite.installed.containsKey(app.id);
    final openable = [
      for (final g in plan.groups)
        if (usable(g.app)) g,
    ];

    Future<void> open(CraftApp app, List<String> files) async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final present = _present(files);
      if (present.isEmpty) {
        messenger?.showSnackBar(
          SnackBar(content: Text(context.l10n.cafNoFilesToOpen)),
        );
        return;
      }
      final result = await ref
          .read(craftSuiteProvider.notifier)
          .launch(app, files: present);
      messenger?.showSnackBar(SnackBar(content: Text(result.message)));
    }

    Future<void> openSeparately(CraftApp app, List<String> files) async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final t = context.l10n;
      var opened = 0;
      String? failure;
      for (final file in _present(files)) {
        final result = await ref
            .read(craftSuiteProvider.notifier)
            .launch(app, file: file);
        if (result.ok) {
          opened++;
        } else {
          failure ??= result.message;
        }
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            failure ??
                (opened == 1
                    ? t.cafOpenedOne(app.name)
                    : t.cafOpenedMany('$opened', app.name)),
          ),
        ),
      );
    }

    Future<void> openAll() async {
      for (final g in openable) {
        await open(g.app, g.paths);
      }
    }

    final header = Row(
      children: [
        Text(
          paths.length == 1 ? '1 selezionato' : '${paths.length} selezionati',
          key: const ValueKey('craft.selection.count'),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 12.5,
          ),
        ),
        const Spacer(),
        if (FileTransfer.nativeHere)
          _QuickAction(
            key: const ValueKey('craft.selection.copyFiles'),
            icon: Icons.content_copy,
            tooltip: context.l10n.cafCopyFiles,
            onPressed: () => _copyFiles(context, paths),
          ),
        _QuickAction(
          key: const ValueKey('craft.selection.copyPaths'),
          icon: Icons.link,
          tooltip: context.l10n.cafCopyPaths,
          onPressed: () => _copyPaths(context, paths),
        ),
        _QuickAction(
          key: const ValueKey('craft.selection.clear'),
          icon: Icons.close,
          tooltip: context.l10n.cafDeselect,
          onPressed: notifier.clear,
        ),
      ],
    );

    final suggestions = <Widget>[
      for (final (i, g) in plan.groups.indexed)
        _OpenWithTile(
          key: ValueKey('craft.openWith.${g.app.id}'),
          group: g,
          iconPath: suite.icons[g.app.id],
          recommended: i == 0 && plan.mixed,
          installed: usable(g.app),
          onTogether: () => open(g.app, g.paths),
          onSeparately: () => openSeparately(g.app, g.paths),
        ),
    ];

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header,
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                context.l10n.cafOpenWith,
                style: TextStyle(
                  color: Colors.white60,
                  fontSize: 11.5,
                  letterSpacing: 0.4,
                ),
              ),
              const Spacer(),
              if (plan.mixed && openable.length > 1)
                TextButton.icon(
                  key: const ValueKey('craft.selection.openAll'),
                  style: craftPillStyle(HudTheme.accent),
                  onPressed: openAll,
                  icon: const Icon(Icons.open_in_new, size: 14),
                  label: Text(context.l10n.cafOpenAllIn('${openable.length}')),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: suggestions),
        ],
        if (plan.unmatched.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            plan.unmatched.length == 1
                ? context.l10n.cafUnmatchedOne
                : context.l10n.cafUnmatchedMany('${plan.unmatched.length}'),
            key: const ValueKey('craft.selection.unmatched'),
            style: const TextStyle(color: Colors.white54, fontSize: 11.5),
          ),
        ],
      ],
    );

    return Container(
      key: const ValueKey('craft.selection.bar'),
      margin: docked ? EdgeInsets.zero : const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 10),
      decoration: docked
          ? BoxDecoration(
              color: HudTheme.panel,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(9),
              ),
              border: Border(
                top: BorderSide(color: HudTheme.accent.withValues(alpha: 0.5)),
              ),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black38,
                  blurRadius: 16,
                  offset: Offset(0, -4),
                ),
              ],
            )
          : BoxDecoration(
              color: HudTheme.accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: HudTheme.accent.withValues(alpha: 0.4)),
            ),
      child: content,
    );
  }

  /// I percorsi di [paths] che esistono ancora, nel loro ordine.
  static List<String> _present(Iterable<String> paths) => [
    for (final path in paths)
      if (File(path).existsSync()) path,
  ];

  static Future<void> _copyFiles(
    BuildContext context,
    List<String> paths,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.l10n;
    // Controllato di nuovo al clic: tra il disegno e il clic un file può
    // essere sparito.
    final present = _present(paths);
    if (present.isEmpty) {
      messenger?.showSnackBar(SnackBar(content: Text(t.cafNoFilesToCopy)));
      return;
    }
    final ok = await FileTransfer.copyFiles(present);
    messenger?.showSnackBar(
      SnackBar(content: Text(ok ? t.cafFilesCopied : t.cafFilesCopyFailed)),
    );
  }

  static Future<void> _copyPaths(
    BuildContext context,
    List<String> paths,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.l10n;
    final present = _present(paths);
    if (present.isEmpty) {
      messenger?.showSnackBar(SnackBar(content: Text(t.cafNoFilesToCopy)));
      return;
    }
    final ok = await FileTransfer.copyPath(present.join('\n'));
    messenger?.showSnackBar(
      SnackBar(content: Text(ok ? t.cafPathsCopied : t.cafPathsCopyFailed)),
    );
  }
}

/// Un'azione rapida della barra: un'icona con il suo nome nel suggerimento e
/// per chi legge lo schermo.
class _QuickAction extends StatelessWidget {
  const _QuickAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      iconSize: 17,
      visualDensity: VisualDensity.compact,
      color: Colors.white70,
      onPressed: onPressed,
      icon: Icon(icon),
    );
  }
}

/// Come aprire più file in un'app.
enum _OpenMode { together, separately }

/// Una proposta «Apri con»: il logo dell'app, «Apri in X» e quanti file
/// prende. Con un file solo apre e basta; con più file chiede se insieme
/// (una finestra) o separati (una finestra per file). Un'app che manca
/// resta visibile, spenta, col rimando a Pacchetti.
class _OpenWithTile extends StatelessWidget {
  const _OpenWithTile({
    super.key,
    required this.group,
    required this.iconPath,
    required this.recommended,
    required this.installed,
    required this.onTogether,
    required this.onSeparately,
  });

  final CraftOpenGroup group;
  final String? iconPath;
  final bool recommended;
  final bool installed;
  final VoidCallback onTogether;
  final VoidCallback onSeparately;

  @override
  Widget build(BuildContext context) {
    final app = group.app;
    final tint = craftAppColor(app);
    final n = group.paths.length;
    final detail = !installed
        ? context.l10n.cafInstallFromPackages
        : recommended
        ? context.l10n.cafRecommended('$n')
        : (n == 1 ? '1 file' : '$n file');
    final tile = Container(
      constraints: const BoxConstraints(minWidth: 150, maxWidth: 220),
      padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: installed ? 0.14 : 0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: tint.withValues(
            alpha: recommended ? 0.8 : (installed ? 0.4 : 0.15),
          ),
          width: recommended ? 1.5 : 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CraftAppLogo(
            app: app,
            iconPath: iconPath,
            size: 28,
            dimmed: !installed,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.l10n.cafOpenIn(app.name),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: installed ? Colors.white : Colors.white54,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
                Text(
                  detail,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: installed
                        ? (recommended ? tint : Colors.white60)
                        : HudTheme.amber,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          if (installed && n > 1) ...[
            const SizedBox(width: 4),
            const Icon(Icons.expand_more, size: 16, color: Colors.white54),
          ],
        ],
      ),
    );
    if (!installed) {
      return Tooltip(message: context.l10n.cafInstallHint, child: tile);
    }
    if (n == 1) {
      return Tooltip(
        message: context.l10n.cafOpenFileIn(
          group.paths.single.split('/').last,
          app.name,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTogether,
          child: tile,
        ),
      );
    }
    return PopupMenuButton<_OpenMode>(
      tooltip: context.l10n.cafOpenNIn('$n', app.name),
      position: PopupMenuPosition.over,
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 280),
      color: HudTheme.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: tint.withValues(alpha: 0.4)),
      ),
      onSelected: (mode) => switch (mode) {
        _OpenMode.together => onTogether(),
        _OpenMode.separately => onSeparately(),
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          key: ValueKey('craft.openWith.${app.id}.together'),
          value: _OpenMode.together,
          child: _ModeRow(
            icon: Icons.layers_outlined,
            title: context.l10n.cafTogether,
            detail: context.l10n.cafTogetherNote('$n'),
          ),
        ),
        PopupMenuItem(
          key: ValueKey('craft.openWith.${app.id}.separately'),
          value: _OpenMode.separately,
          child: _ModeRow(
            icon: Icons.view_carousel_outlined,
            title: context.l10n.cafSeparate,
            detail: context.l10n.cafSeparateNote('$n'),
          ),
        ),
      ],
      child: tile,
    );
  }
}

class _ModeRow extends StatelessWidget {
  const _ModeRow({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Colors.white70),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
              Text(
                detail,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Il rimando di un'app che manca: lo stesso testo della card del progetto.
const String kCraftInstallHintText = 'Installala da Pacchetti → App creative';
