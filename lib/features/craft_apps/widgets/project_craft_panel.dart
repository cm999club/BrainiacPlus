import 'dart:io';

import 'craft_l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/heading_semantics.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../craft_categories.dart';
import '../craft_colors.dart';
import '../craft_import.dart';
import '../craft_mcp.dart';
import '../craft_mcp_controller.dart';
import '../craft_suite.dart';
import '../craft_suite_provider.dart';
import '../project_craft_link.dart' show kCraftLinkUnwritable;
import '../providers/craft_import_provider.dart';
import '../providers/craft_selection_provider.dart';
import '../providers/project_craft_provider.dart';
import 'craft_app_logo.dart';
import 'craft_file_tile.dart';
import 'project_craft_card.dart' show readSuiteOnce;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il pannello «App creative» di un progetto. Le app collegate e i file stanno
/// raggruppati per categoria («Immagini», «Documenti»…), con i filtri in cima
/// («Tutte» di default). Dentro ogni categoria: le app collegate, poi i file
/// raggruppati per l'app che li apre. Spuntare un file accende la barra di
/// gruppo: copia i file o i percorsi, o deseleziona.
class ProjectCraftPanel extends ConsumerStatefulWidget {
  const ProjectCraftPanel({
    super.key,
    required this.projectPath,
    this.showSelectionBar = true,
  });

  final String projectPath;

  /// False quando la barra della selezione sta nel piede della finestra che
  /// ospita il pannello (il pannello staccato): lì resta sempre a vista.
  final bool showSelectionBar;

  @override
  ConsumerState<ProjectCraftPanel> createState() => _ProjectCraftPanelState();
}

class _ProjectCraftPanelState extends ConsumerState<ProjectCraftPanel> {
  late List<({String path, CraftApp app})> _files;
  bool _busy = false;

  /// Il filtro scelto: null è «Tutte». Vive solo qui, nel pannello; la card del
  /// rail non ha filtri e non lo legge.
  CraftCategory? _filter;

  @override
  void initState() {
    super.initState();
    _files = craftFilesOf(widget.projectPath, limit: 200);
    // Il pannello si apre a mano: lì leggere flatpak è voluto.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) readSuiteOnce(ref);
    });
  }

  @override
  Widget build(BuildContext context) {
    final link = ref.watch(projectCraftProvider(widget.projectPath));
    final suite = ref.watch(craftSuiteProvider);
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    final appsBy = <CraftCategory, List<CraftApp>>{};
    for (final app in link.craftApps) {
      (appsBy[craftCategoryOf(app)] ??= []).add(app);
    }
    final filesBy = <CraftCategory, List<({String path, CraftApp app})>>{};
    for (final f in _files) {
      (filesBy[craftCategoryOf(f.app)] ??= []).add(f);
    }
    _pruneSelection();

    // Le categorie con qualcosa dentro, nell'ordine del catalogo: quelle vuote
    // non hanno né chip né intestazione.
    final present = [
      for (final c in CraftCategory.values)
        if (appsBy.containsKey(c) || filesBy.containsKey(c)) c,
    ];
    // Se il filtro è sparito (si è tolta l'ultima app della sua categoria),
    // si mostra «Tutte»; il filtro salvato non si tocca qui.
    final filter = present.contains(_filter) ? _filter : null;
    final shown = [
      for (final c in present)
        if (filter == null || c == filter) c,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (present.isNotEmpty) ...[
          _CategoryChips(
            categories: present,
            counts: {for (final c in present) c: filesBy[c]?.length ?? 0},
            total: _files.length,
            selected: filter,
            onSelect: (c) => setState(() => _filter = c),
          ),
          const SizedBox(height: 4),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextButton.icon(
              key: const ValueKey('craft.import'),
              style: craftPillStyle(HudTheme.accent),
              onPressed: _busy ? null : _import,
              icon: const Icon(AppIcons.upload, size: 16),
              label: Text(
                _busy
                    ? context.l10n.cafImporting
                    : context.l10n.cafImportAssets,
              ),
            ),
          ),
        ),
        if (_files.isNotEmpty && widget.showSelectionBar)
          CraftSelectionBar(projectPath: widget.projectPath),
        // Ogni categoria è una sezione: la sua testata, le app collegate di
        // quella categoria, poi i file raggruppati per l'app che li apre.
        for (final c in shown)
          Column(
            key: ValueKey('craft.group.${c.name}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _CategoryHeader(category: c, count: filesBy[c]?.length ?? 0),
              if (appsBy[c] case final apps?) ...[
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final app in apps)
                      _AppTile(
                        key: ValueKey('craft.app.tile.${app.id}'),
                        app: app,
                        install: suite.installed[app.id],
                        iconPath: suite.icons[app.id],
                        agentOn: servers.any(
                          (s) =>
                              s.name == app.id && s.enabled && isCraftServer(s),
                        ),
                        onOpen: suite.installed.containsKey(app.id)
                            ? () => _open(app)
                            : null,
                        onTools: (on) => _setTools(app.id, on),
                        onUnlink: () => _unlink(app.id),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              for (final entry in _byApp(filesBy[c] ?? const []).entries)
                _FileGroup(
                  key: ValueKey('craft.group.${entry.key.id}'),
                  projectPath: widget.projectPath,
                  app: entry.key,
                  iconPath: suite.icons[entry.key.id],
                  paths: entry.value,
                  onOpen: suite.installed.containsKey(entry.key.id)
                      ? (path) => ref
                            .read(craftSuiteProvider.notifier)
                            .launch(entry.key, file: path)
                      : null,
                ),
            ],
          ),
      ],
    );
  }

  /// I file di una categoria per l'app che li apre, nell'ordine in cui
  /// compaiono.
  static Map<CraftApp, List<String>> _byApp(
    List<({String path, CraftApp app})> files,
  ) {
    final byApp = <CraftApp, List<String>>{};
    for (final f in files) {
      (byApp[f.app] ??= []).add(f.path);
    }
    return byApp;
  }

  /// Toglie le spunte dei file spariti dal disco quando il pannello si
  /// costruisce, così il conteggio e la barra non contano file morti. Lo
  /// stato del provider si cambia dopo il frame: mentre l'albero si costruisce
  /// non si tocca.
  void _pruneSelection() {
    final selected = ref.read(craftSelectionProvider(widget.projectPath));
    if (selected.every((path) => File(path).existsSync())) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(craftSelectionProvider(widget.projectPath).notifier)
          .keepWhere((path) => File(path).existsSync());
    });
  }

  /// «Importa asset»: più file dal disco, ognuno in `assets/<app>/`; i nuovi
  /// arrivano già spuntati, così la barra di gruppo li ha sotto mano.
  Future<void> _import() async {
    final sources = await ref.read(craftAssetPickerProvider)();
    if (sources.isEmpty || !mounted) return;
    setState(() => _busy = true);
    final result = await runCraftImport(
      planCraftImport(widget.projectPath, sources),
    );
    if (!mounted) return;
    ref
        .read(craftSelectionProvider(widget.projectPath).notifier)
        .setAll(result.copied, true);
    setState(() {
      _busy = false;
      _files = craftFilesOf(widget.projectPath, limit: 200);
    });
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(result.summary)));
  }

  Future<void> _open(CraftApp app) async {
    final result = await ref.read(craftSuiteProvider.notifier).launch(app);
    if (result.ok || !mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(result.message)));
  }

  Future<void> _unlink(String id) async {
    final done = await ref
        .read(projectCraftProvider(widget.projectPath).notifier)
        .unlink(id);
    if (done || !mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text(kCraftLinkUnwritable)));
  }

  Future<void> _setTools(String id, bool on) async {
    try {
      await setCraftAgentEnabled(ref.read, id, on);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(context.l10n.cafToggleFailed('$e'))),
      );
    }
  }
}

/// L'accento di una categoria: un colore fisso della tavolozza dell'HUD, uno
/// per categoria. «Altro» è il bianco attenuato delle etichette del pannello.
Color craftCategoryAccent(CraftCategory category) => switch (category) {
  CraftCategory.images => HudTheme.accent,
  CraftCategory.videoAudio => HudTheme.violetSoft,
  CraftCategory.design => HudTheme.ok,
  CraftCategory.documents => HudTheme.indigo,
  CraftCategory.threeD => HudTheme.amber,
  CraftCategory.other => Colors.white70,
};

/// I filtri per categoria: «Tutte», poi un chip per ogni categoria che ha
/// qualcosa nel progetto. Il numero di ogni chip sono i suoi file.
class _CategoryChips extends StatelessWidget {
  const _CategoryChips({
    required this.categories,
    required this.counts,
    required this.total,
    required this.selected,
    required this.onSelect,
  });

  final List<CraftCategory> categories;
  final Map<CraftCategory, int> counts;
  final int total;

  /// Null quando il filtro è «Tutte».
  final CraftCategory? selected;

  /// Null per «Tutte».
  final ValueChanged<CraftCategory?> onSelect;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _FilterChip(
          key: const ValueKey('craft.filter.all'),
          label: context.l10n.cafAll,
          count: total,
          accent: HudTheme.accent,
          selected: selected == null,
          onTap: () => onSelect(null),
        ),
        for (final c in categories)
          _FilterChip(
            key: ValueKey('craft.filter.${c.name}'),
            label: c.labelIn(context.l10n),
            count: counts[c] ?? 0,
            accent: craftCategoryAccent(c),
            selected: selected == c,
            onTap: () => onSelect(c),
          ),
      ],
    );
  }
}

/// Un filtro: un bottone con il nome e il conto dei file. Chi legge lo schermo
/// sente «Immagini, 2 file», e dice se è selezionato.
class _FilterChip extends StatelessWidget {
  const _FilterChip({
    super.key,
    required this.label,
    required this.count,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final Color accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: true,
      selected: selected,
      label: context.l10n.cafFilterLabel(label, '$count'),
      onTap: onTap,
      // Il bottone è il nodo del Semantics qui sopra: il contenuto visivo non
      // aggiunge un secondo nodo con la stessa etichetta.
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          // Niente `alignment`: un Container allineato prende tutta la
          // larghezza e in un Wrap ogni chip finirebbe su una riga sua.
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: selected
                  ? accent.withValues(alpha: 0.18)
                  : Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? accent.withValues(alpha: 0.7)
                    : Colors.white.withValues(alpha: 0.14),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.white : Colors.white70,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: TextStyle(
                    color: selected ? accent : Colors.white54,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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

/// L'intestazione di una categoria: una barra del suo colore, il nome e quanti
/// file ha. È un titolo: il lettore di schermo ci salta da una categoria
/// all'altra.
class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({required this.category, required this.count});

  final CraftCategory category;
  final int count;

  @override
  Widget build(BuildContext context) {
    return HeadingSemantics(
      level: 3,
      child: Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 6),
        child: Row(
          children: [
            Container(
              width: 3,
              height: 16,
              decoration: BoxDecoration(
                color: craftCategoryAccent(category),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              category.labelIn(context.l10n),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '$count',
              key: ValueKey('craft.category.count.${category.name}'),
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

/// La tessera di un'app collegata, in griglia: il logo grande in un
/// riquadro del suo colore, il nome, sotto la versione (o «non installata»).
/// In fondo l'interruttore degli strumenti per l'agente e «Togli dal
/// progetto». Un clic sulla tessera apre l'app.
class _AppTile extends StatelessWidget {
  const _AppTile({
    super.key,
    required this.app,
    required this.install,
    required this.iconPath,
    required this.agentOn,
    required this.onOpen,
    required this.onTools,
    required this.onUnlink,
  });

  static const double width = 128;

  final CraftApp app;
  final CraftInstall? install;
  final String? iconPath;
  final bool agentOn;

  /// Null quando l'app non è installata.
  final VoidCallback? onOpen;
  final ValueChanged<bool> onTools;
  final VoidCallback onUnlink;

  @override
  Widget build(BuildContext context) {
    final tint = craftAppColor(app);
    final installed = install != null;
    return SizedBox(
      width: width,
      child: Material(
        color: Colors.transparent,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                tint.withValues(alpha: installed ? 0.16 : 0.06),
                Colors.white.withValues(alpha: 0.02),
              ],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: tint.withValues(alpha: installed ? 0.35 : 0.15),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Tooltip(
                message: installed
                    ? context.l10n.cafOpenApp(app.name)
                    : context.l10n.cafInstallHint,
                child: InkWell(
                  key: ValueKey('craft.app.open.${app.id}'),
                  onTap: onOpen,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
                    child: Column(
                      children: [
                        CraftAppLogo(
                          app: app,
                          iconPath: iconPath,
                          size: 44,
                          dimmed: !installed,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          app.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: installed ? Colors.white : Colors.white60,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          installed
                              ? '${app.labelIn(context.l10n)} · ${install!.version}'
                              : context.l10n.cafNotInstalled,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: installed ? Colors.white54 : HudTheme.amber,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Divider(height: 1, color: tint.withValues(alpha: 0.2)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    Tooltip(
                      message: context.l10n.cafToolsToAgent,
                      child: Transform.scale(
                        scale: 0.7,
                        child: Switch(
                          key: ValueKey('craft.app.tools.${app.id}'),
                          value: agentOn,
                          onChanged: onTools,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        context.l10n.cafAgent,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white60, fontSize: 11),
                      ),
                    ),
                    IconButton(
                      key: ValueKey('craft.unlink.${app.id}'),
                      tooltip: context.l10n.cafRemoveFromProject,
                      iconSize: 16,
                      visualDensity: VisualDensity.compact,
                      color: HudTheme.accent,
                      onPressed: onUnlink,
                      icon: const Icon(Icons.link_off),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Il gruppo dei file di un'app: una [ExpansionTile] con il logo, il nome,
/// quanti file ha e una spunta che li seleziona tutti (a tre stati, se ne
/// hai spuntati solo alcuni). Aperto all'inizio; chiuso si legge solo la
/// testata.
class _FileGroup extends ConsumerStatefulWidget {
  const _FileGroup({
    super.key,
    required this.projectPath,
    required this.app,
    required this.iconPath,
    required this.paths,
    required this.onOpen,
  });

  final String projectPath;
  final CraftApp app;
  final String? iconPath;
  final List<String> paths;

  /// Null quando l'app non è installata.
  final ValueChanged<String>? onOpen;

  @override
  ConsumerState<_FileGroup> createState() => _FileGroupState();
}

class _FileGroupState extends ConsumerState<_FileGroup> {
  bool _open = true;

  @override
  Widget build(BuildContext context) {
    final projectPath = widget.projectPath;
    final app = widget.app;
    final paths = widget.paths;
    final onOpen = widget.onOpen;
    final selected = ref.watch(craftSelectionProvider(projectPath));
    final picked = paths.where(selected.contains).length;
    final all = picked == paths.length;
    final tint = craftAppColor(app);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: tint.withValues(alpha: 0.25)),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ExpansionTile(
        key: PageStorageKey('craft.group.$projectPath.${app.id}'),
        initiallyExpanded: true,
        maintainState: true,
        dense: true,
        shape: shape,
        collapsedShape: shape,
        backgroundColor: tint.withValues(alpha: 0.06),
        collapsedBackgroundColor: Colors.white.withValues(alpha: 0.025),
        iconColor: Colors.white70,
        collapsedIconColor: Colors.white54,
        tilePadding: const EdgeInsets.only(left: 10, right: 6),
        childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
        onExpansionChanged: (open) => setState(() => _open = open),
        leading: CraftAppLogo(app: app, iconPath: widget.iconPath, size: 24),
        title: Row(
          children: [
            Flexible(
              child: Text(
                app.name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              key: ValueKey('craft.group.count.${app.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(
                color: tint.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${paths.length}',
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: all
                  ? context.l10n.cafDeselectGroup
                  : context.l10n.cafSelectGroup,
              child: Checkbox(
                key: ValueKey('craft.group.select.${app.id}'),
                tristate: true,
                value: all ? true : (picked == 0 ? false : null),
                activeColor: HudTheme.accent,
                onChanged: (_) => ref
                    .read(craftSelectionProvider(projectPath).notifier)
                    .setAll(paths, !all),
              ),
            ),
            AnimatedRotation(
              turns: _open ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              child: const Icon(
                AppIcons.chevronDown,
                color: Colors.white54,
                size: 18,
              ),
            ),
          ],
        ),
        children: [
          for (final path in paths)
            CraftFileTile(
              key: ValueKey('craft.file.row.$path'),
              projectPath: projectPath,
              path: path,
              app: app,
              onOpen: onOpen == null ? null : () => onOpen(path),
            ),
        ],
      ),
    );
  }
}
