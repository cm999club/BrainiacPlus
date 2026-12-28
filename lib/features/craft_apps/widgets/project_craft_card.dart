import 'craft_l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../dashboard/controllers/projects_provider.dart'
    show effectiveProjectRoots;
import '../../dashboard/widgets/hud/hud_panel.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../craft_context_block.dart' show craftRootsSee;
import '../craft_colors.dart';
import '../craft_open_plan.dart';
import '../craft_suite.dart';
import '../craft_suite_provider.dart';
import '../project_craft_link.dart' show kCraftLinkUnwritable;
import '../providers/project_craft_provider.dart';
import 'craft_app_logo.dart';
import 'craft_file_tile.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

const String kCraftEmptyText =
    'Nessuna app collegata. Le app ArtCraft aprono e modificano i file di '
    'questo progetto.';
const String kCraftInstallHint = 'Installala da Pacchetti → App creative';

/// L'altezza della card in forma compatta (una riga): il rail la toglie
/// dallo spazio del Kit, così la mappa e git sotto restano come prima.
const double kCraftCompactHeight = 48;

/// «App creative» nel rail della pagina del progetto (spec 2026-11-05, D6):
/// le app ArtCraft collegate, «Apri» per ognuna, «Aggiungi app» e gli
/// ultimi file del progetto che un'app apre.
class ProjectCraftCard extends ConsumerStatefulWidget {
  const ProjectCraftCard({
    super.key,
    required this.projectPath,
    this.onPopOut,
    this.expand = false,
    this.compact = false,
    this.selectable = true,
  });

  final String projectPath;

  /// «Apri il pannello»: la lista intera, gli interruttori, «Togli».
  final VoidCallback? onPopOut;

  /// Nel rail, dove ha un'altezza data: il contenuto scorre lì dentro.
  final bool expand;

  /// Una riga sola: il titolo, i nomi delle app e il pannello a un clic.
  /// È la forma del rail; il resto vive nel pannello.
  final bool compact;

  /// Le spunte dei file e la barra di gruppo. Il pop-out lo spegne: il
  /// pannello che ha accanto le mostra già, e non devono comparire due volte.
  final bool selectable;

  @override
  ConsumerState<ProjectCraftCard> createState() => _ProjectCraftCardState();
}

class _ProjectCraftCardState extends ConsumerState<ProjectCraftCard> {
  List<({String path, CraftApp app})> _files = const [];

  /// Quanti file del progetto apre ogni app: «Aggiungi app» propone prima
  /// quelle che servono ai file che ci sono già.
  Map<String, int> _counts = const {};

  void _readFiles() {
    _files = craftFilesOf(widget.projectPath, limit: 5);
    _counts = craftFileCountsByApp(
      craftFilesOf(widget.projectPath, limit: 200),
    );
  }

  @override
  void initState() {
    super.initState();
    _readFiles();
    // flatpak si legge solo se serve: con app collegate (il loro stato) o
    // all'apertura di «Aggiungi app». Un progetto senza app non lancia
    // processi solo per essere aperto.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!ref.read(projectCraftProvider(widget.projectPath)).isEmpty) {
        readSuiteOnce(ref);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final link = ref.watch(projectCraftProvider(widget.projectPath));
    final suite = ref.watch(craftSuiteProvider);
    final settings = ref.watch(extendedSettingsProvider);
    final roots = effectiveProjectRoots(
      home: userHomeDir() ?? '',
      extra: settings.projectRoots,
    );
    final unseen = !link.isEmpty && !craftRootsSee(widget.projectPath, roots);

    if (widget.compact) {
      final names = [
        for (final a in link.craftApps) a.name,
        for (final id in link.unknown) id,
      ].join(', ');
      return SizedBox(
        height: kCraftCompactHeight,
        child: HudPanel(
          title: context.l10n.cafTitle,
          icon: AppIcons.palette,
          dense: true,
          titleOnly: true,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
                  unseen ? context.l10n.cafFolderHidden(names) : names,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: unseen ? HudTheme.amber : Colors.white70,
                    fontSize: 12,
                  ),
                ),
              ),
              if (widget.onPopOut != null)
                IconButton(
                  tooltip: context.l10n.cafOpenPanel,
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onPopOut,
                  icon: const Icon(AppIcons.open, color: Colors.white70),
                ),
            ],
          ),
          child: const SizedBox.shrink(),
        ),
      );
    }

    return HudPanel(
      title: context.l10n.cafTitle,
      icon: AppIcons.palette,
      dense: true,
      expandChild: widget.expand,
      trailing: widget.onPopOut == null
          ? null
          : IconButton(
              tooltip: context.l10n.cafOpenPanel,
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              onPressed: widget.onPopOut,
              icon: const Icon(AppIcons.open, color: Colors.white70),
            ),
      child: _scrolling(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (link.isEmpty && link.unknown.isEmpty)
              Text(context.l10n.cafEmpty, style: _muted),
            if (link.craftApps.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final app in link.craftApps)
                      _AppTile(
                        app: app,
                        install: suite.installed[app.id],
                        iconPath: suite.icons[app.id],
                        onOpen: () => _launch(app),
                      ),
                  ],
                ),
              ),
            for (final id in link.unknown)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(context.l10n.cafUnknownApp(id), style: _muted),
              ),
            if (unseen)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  context.l10n.cafFolderWarning,
                  style: TextStyle(color: HudTheme.amber, fontSize: 12),
                ),
              ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: CraftAddAppButton(
                linked: link.apps.toSet(),
                installed: suite.installed,
                icons: suite.icons,
                fileCounts: _counts,
                known: suite.loaded && suite.error == null,
                onOpened: () => readSuiteOnce(ref),
                onPick: (id) => _link(id),
              ),
            ),
            if (_files.isNotEmpty) ...[
              const SizedBox(height: 8),
              if (widget.selectable)
                CraftSelectionBar(projectPath: widget.projectPath),
              for (final f in _files)
                CraftFileTile(
                  key: ValueKey('craft.file.row.${f.path}'),
                  projectPath: widget.projectPath,
                  path: f.path,
                  app: f.app,
                  selectable: widget.selectable,
                  onOpen: suite.installed.containsKey(f.app.id)
                      ? () => _launch(f.app, file: f.path)
                      : null,
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _scrolling(Widget child) =>
      widget.expand ? SingleChildScrollView(child: child) : child;

  Future<void> _link(String id) async {
    await linkCraftApp(context, ref, widget.projectPath, id);
    if (mounted) setState(_readFiles);
  }

  Future<void> _launch(CraftApp app, {String? file}) async {
    final result = await ref
        .read(craftSuiteProvider.notifier)
        .launch(app, file: file);
    if (!result.ok) _say(result.message);
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(text)));
  }
}

/// Links [id] to the project, saying on the page what went wrong. True when
/// it is linked (its server may still have refused to start).
Future<bool> linkCraftApp(
  BuildContext context,
  WidgetRef ref,
  String projectPath,
  String id,
) async {
  final t = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) =>
      messenger?.showSnackBar(SnackBar(content: Text(text)));
  try {
    if (await ref.read(projectCraftProvider(projectPath).notifier).link(id)) {
      return true;
    }
    say(kCraftLinkUnwritable);
    return false;
  } catch (e) {
    say(t.cafLinkedNoServer('$e'));
    return true;
  }
}

/// La prima lettura di flatpak per chi mostra la suite: una volta sola, e
/// mai mentre ce n'è già una in corso.
void readSuiteOnce(WidgetRef ref) {
  final state = ref.read(craftSuiteProvider);
  if (state.loaded || state.loading) return;
  ref.read(craftSuiteProvider.notifier).refresh();
}

final _muted = TextStyle(
  color: Colors.white.withValues(alpha: 0.7),
  fontSize: 12,
);

/// La tessera di un'app collegata: il logo in un riquadro del suo colore, il
/// nome e sotto la versione (o «non installata»). Un clic apre l'app; se
/// manca la tessera è spenta e il suggerimento dice dove prenderla.
class _AppTile extends StatelessWidget {
  const _AppTile({
    required this.app,
    required this.install,
    required this.iconPath,
    required this.onOpen,
  });

  static const double width = 112;

  final CraftApp app;
  final CraftInstall? install;
  final String? iconPath;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final installed = install != null;
    final tint = craftAppColor(app);
    return Tooltip(
      message: installed
          ? context.l10n.cafOpenIn(app.name)
          : context.l10n.cafInstallHint,
      child: SizedBox(
        width: width,
        child: TextButton(
          key: ValueKey('craft.open.${app.id}'),
          onPressed: installed ? onOpen : null,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 8),
            backgroundColor: tint.withValues(alpha: 0.12),
            disabledBackgroundColor: Colors.white.withValues(alpha: 0.03),
            overlayColor: tint.withValues(alpha: 0.2),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: tint.withValues(alpha: installed ? 0.4 : 0.15),
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CraftAppLogo(
                app: app,
                iconPath: iconPath,
                size: 36,
                dimmed: !installed,
              ),
              const SizedBox(height: 6),
              Text(
                app.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: installed ? Colors.white : Colors.white60,
                  fontWeight: FontWeight.w600,
                  fontSize: 12.5,
                ),
              ),
              Text(
                installed ? install!.version : context.l10n.cafNotInstalled,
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
    );
  }
}

/// Il menu di «Aggiungi app»: largo quanto basta per logo, nome e scopo,
/// alto al massimo [kCraftAddMenuMaxHeight] (oltre scorre), aperto sotto
/// la pillola così non copre la testata della card.
const double kCraftAddMenuMaxHeight = 320;

/// «Aggiungi app»: the menu of the apps not linked yet, the ones that open
/// the project's files first.
class CraftAddAppButton extends StatelessWidget {
  const CraftAddAppButton({
    super.key,
    required this.linked,
    required this.installed,
    required this.icons,
    required this.known,
    required this.onOpened,
    required this.onPick,
    this.fileCounts = const {},
  });

  final Set<String> linked;
  final Map<String, CraftInstall> installed;
  final Map<String, String> icons;

  /// Quanti file del progetto apre ogni app: le app che ne aprono qualcuno
  /// vanno in cima, sotto «Per i file del progetto».
  final Map<String, int> fileCounts;

  /// Se flatpak è già stato letto. Prima no: nessuna app è data per non
  /// installata, si sceglie fra tutte.
  final bool known;
  final VoidCallback onOpened;
  final ValueChanged<String> onPick;

  bool _usable(CraftApp app) => !known || installed.containsKey(app.id);

  @override
  Widget build(BuildContext context) {
    final free = [
      for (final app in craftSuite)
        if (!linked.contains(app.id)) app,
    ];
    int count(CraftApp app) => fileCounts[app.id] ?? 0;
    // Prima le app che servono ai file del progetto (più file, più in alto),
    // poi le altre nell'ordine del catalogo. Le mancanti restano in fondo.
    final byUse = [...free]..sort((a, b) => count(b).compareTo(count(a)));
    final usable = [
      for (final app in byUse)
        if (_usable(app)) app,
    ];
    final missing = [
      for (final app in byUse)
        if (!_usable(app)) app,
    ];
    final suggested = usable.where((a) => count(a) > 0).length;
    final theme = Theme.of(context);
    // Il filo fra installate e da installare: tenue, nel viola dell'HUD
    // (il menu prende il tema da qui).
    return Theme(
      data: theme.copyWith(
        dividerTheme: theme.dividerTheme.copyWith(
          color: HudTheme.violetSoft.withValues(alpha: 0.2),
        ),
      ),
      child: PopupMenuButton<String>(
        key: const ValueKey('craft.add'),
        tooltip: context.l10n.cafAddApp,
        onOpened: onOpened,
        onSelected: onPick,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 6),
        color: HudTheme.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        menuPadding: const EdgeInsets.symmetric(vertical: 6),
        constraints: const BoxConstraints(
          minWidth: 260,
          maxWidth: 320,
          maxHeight: kCraftAddMenuMaxHeight,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: HudTheme.violetSoft.withValues(alpha: 0.35)),
        ),
        itemBuilder: (_) => [
          if (free.isEmpty)
            PopupMenuItem<String>(
              enabled: false,
              height: 40,
              child: Text(
                context.l10n.cafAllLinked,
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          if (suggested > 0)
            PopupMenuItem<String>(
              key: ValueKey('craft.add.suggested'),
              enabled: false,
              height: 28,
              child: _MenuSection(context.l10n.cafForProjectFiles),
            ),
          for (final (i, app) in usable.indexed) ...[
            if (suggested > 0 && i == suggested && i < usable.length)
              PopupMenuItem<String>(
                enabled: false,
                height: 28,
                child: _MenuSection(context.l10n.cafOtherApps),
              ),
            PopupMenuItem(
              key: ValueKey('craft.add.${app.id}'),
              value: app.id,
              height: 48,
              child: _AddMenuRow(
                app: app,
                iconPath: icons[app.id],
                fileCount: count(app),
              ),
            ),
          ],
          if (usable.isNotEmpty && missing.isNotEmpty)
            const PopupMenuDivider(height: 9, indent: 12, endIndent: 12),
          for (final app in missing)
            PopupMenuItem(
              key: ValueKey('craft.add.${app.id}'),
              enabled: false,
              height: 48,
              child: _AddMenuRow(
                app: app,
                iconPath: icons[app.id],
                fileCount: count(app),
                missing: true,
              ),
            ),
        ],
        // Azione generica: pillola nell'accento dell'HUD, come le altre.
        // Sul vetro è un pulsante come gli altri: il clic è del menu.
        child: GlassPane.of(context)
            ? IgnorePointer(
                child: ExcludeSemantics(
                  child: GlassButton(
                    icon: AppIcons.add,
                    label: context.l10n.cafAddApp,
                    onPressed: () {},
                  ),
                ),
              )
            : Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: HudTheme.accent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: HudTheme.accent.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.add, size: 16, color: HudTheme.accent),
                    SizedBox(width: 6),
                    Text(
                      context.l10n.cafAddApp,
                      style: TextStyle(color: Colors.white),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Una voce del menu: il logo dell'app, il nome e sotto lo scopo (o il
/// rimando a Pacchetti, sbiadita, se non è installata).
class _AddMenuRow extends StatelessWidget {
  const _AddMenuRow({
    required this.app,
    required this.iconPath,
    this.fileCount = 0,
    this.missing = false,
  });

  final CraftApp app;
  final String? iconPath;

  /// I file del progetto che apre: sotto il nome lo dice, al posto dello scopo.
  final int fileCount;
  final bool missing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        CraftAppLogo(app: app, iconPath: iconPath, size: 28, dimmed: missing),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                app.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: missing ? Colors.white54 : Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                missing
                    ? (fileCount > 0
                          ? context.l10n.cafOpensInstall('$fileCount')
                          : context.l10n.cafInstallFromPackages)
                    : (fileCount > 0
                          ? context.l10n.cafLabelOpens(
                              app.labelIn(context.l10n),
                              '$fileCount',
                            )
                          : app.labelIn(context.l10n)),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: missing ? HudTheme.amber : Colors.white60,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Il titolo di una sezione del menu «Aggiungi app».
class _MenuSection extends StatelessWidget {
  const _MenuSection(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label.toUpperCase(),
      style: const TextStyle(
        color: HudTheme.violetSoft,
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.8,
      ),
    );
  }
}
