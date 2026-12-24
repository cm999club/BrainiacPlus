import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/colors.dart';
import '../../core/theme/glassmorphism.dart';
import '../../core/theme/app_icons.dart';
import '../../core/widgets/app_icon_image.dart';
import '../../core/widgets/app_tiles.dart';
import '../../core/widgets/page_nav.dart';
import '../../core/platform/homebrew_packages.dart';
import '../../core/platform/host_os.dart';
import '../../core/platform/package_service.dart';
import '../../routes/app_routes.dart';
import '../craft_apps/widgets/craft_launcher_panel.dart';
import 'controllers/package_controller.dart';
import 'widgets/package_error_banner.dart';
import '../../core/window/app_title_bar.dart';
import '../../core/window/page_title.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

class PackagesScreen extends ConsumerStatefulWidget {
  const PackagesScreen({super.key});

  @override
  ConsumerState<PackagesScreen> createState() => _PackagesScreenState();
}

class _PackagesScreenState extends ConsumerState<PackagesScreen> {
  // Starts with the search the controller kept: a list filtered by an
  // invisible query looks broken.
  late final TextEditingController _searchController = TextEditingController(
    text: ref.read(packageProvider).filter,
  );

  bool get _onLinux => ref.read(hostOsProvider) == HostOs.linux;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(packageProvider);

    return Scaffold(
      body: Container(
        decoration: AppTheme.backgroundGradient(isDark),
        child: SafeArea(
          child: Column(
            children: [
              _buildAppBar(context),
              _buildToolbar(state),
              // apt, snap, Flatpak and the ArtCraft Launcher are Linux's:
              // elsewhere there is one source, and «Solo app» is enough.
              if (_onLinux) _buildFilterTabs() else const SizedBox(height: 16),
              if (state.error != null)
                PackageErrorBanner(
                  message: state.error!,
                  onDismiss: () =>
                      ref.read(packageProvider.notifier).clearError(),
                ),
              Expanded(
                // «ArtCraft» non è un elenco apt/snap: la suite ha il suo
                // stato (craftSuiteProvider, il Launcher), e la rotella dei
                // pacchetti, che gira finché apt risponde, non la copre.
                child: state.source == 'craft'
                    ? CraftLauncherTab(
                        query: state.filter,
                        view: _tilesView(state.view),
                      )
                    : state.isLoading
                    ? const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      )
                    : _buildPackages(state),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static AppTilesView _tilesView(PackageView v) =>
      v == PackageView.list ? AppTilesView.list : AppTilesView.grid;

  /// Ricerca, «Solo app» e griglia/lista: valgono per ogni scheda, anche
  /// per ArtCraft.
  Widget _buildToolbar(PackageManagerState state) {
    final notifier = ref.read(packageProvider.notifier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: AppSearchField(
              key: const ValueKey('packages-search'),
              controller: _searchController,
              hint: context.l10n.pkSearch,
              onChanged: notifier.setFilter,
            ),
          ),
          const SizedBox(width: 10),
          if (state.source != 'craft') ...[
            // A chip paints on the theme's canvas, white in the light theme:
            // its white words were lost there.
            Theme(
              data: Theme.of(context).copyWith(canvasColor: Colors.transparent),
              child: FilterChip(
                key: const ValueKey('packages-apps-only'),
                label: Text(context.l10n.pkAppsOnly),
                selected: state.appsOnly,
                onSelected: notifier.setAppsOnly,
                showCheckmark: true,
                labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
                backgroundColor: Colors.white.withValues(alpha: 0.06),
                selectedColor: AppColors.systemBlue.withValues(alpha: 0.35),
                checkmarkColor: Colors.white,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.15)),
                tooltip: context.l10n.pkAppsOnlyTip,
              ),
            ),
            const SizedBox(width: 10),
          ],
          AppViewToggle(
            view: _tilesView(state.view),
            onChanged: (v) => notifier.setView(
              v == AppTilesView.list ? PackageView.list : PackageView.grid,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppBar(BuildContext context) {
    final blocked = ref
        .read(packageProvider.notifier)
        .privilegedUnavailableReason;
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: GlassCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              // Lo stesso grappolo di tutte le pagine spinte: hamburger,
              // «Indietro» e la strada di casa. Qui c'era una freccia nuda
              // con un pop() grezzo, e nessuna via verso la plancia.
              const PageNavCluster(),
              const Icon(
                AppIcons.apps,
                color: Colors.white,
                size: AppIcons.defaultSize,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: PageTitle(
                  child: Text(
                    context.l10n.sbPackages,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(
                  AppIcons.moreVert,
                  color: Colors.white,
                  size: AppIcons.defaultSize,
                ),
                onSelected: (value) {
                  switch (value) {
                    case 'update':
                      ref.read(packageProvider.notifier).updateLists();
                      break;
                    case 'upgrade':
                      ref.read(packageProvider.notifier).upgradeAll();
                      break;
                    case 'refresh':
                      ref.read(packageProvider.notifier).loadPackages();
                      break;
                    case 'craft_apps':
                      Navigator.of(context).pushNamed(AppRoutes.craftApps);
                      break;
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'update',
                    enabled: blocked == null,
                    child: Row(
                      children: [
                        Icon(AppIcons.update),
                        SizedBox(width: 12),
                        Text(context.l10n.pkRefreshLists),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'upgrade',
                    enabled: blocked == null,
                    child: Row(
                      children: [
                        Icon(AppIcons.upgrade),
                        SizedBox(width: 12),
                        Text(context.l10n.pkUpgradeAll),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'refresh',
                    child: Row(
                      children: [
                        Icon(AppIcons.refresh),
                        SizedBox(width: 12),
                        Text(context.l10n.pkReload),
                      ],
                    ),
                  ),
                  // Un comando spento senza spiegazione è un vicolo cieco: la
                  // ragione sta accanto ai comandi che ha spento.
                  if (blocked != null)
                    PopupMenuItem(
                      enabled: false,
                      child: SizedBox(
                        width: 260,
                        child: Text(
                          blocked,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  if (_onLinux) const PopupMenuDivider(),
                  // La porta per le app creative. Nella sidebar una riga in
                  // più non entra a 722 px con i caratteri a 1.15 (misurato:
                  // 22 px sotto la piega). Un bottone in più nell'intestazione
                  // toglie 48 px al titolo: a 320 px deborda di 11, a 412
                  // il titolo va a capo a metà parola. Nel menu non
                  // costa posto, e la suite si installa e si aggiorna come un
                  // pacchetto.
                  if (_onLinux)
                    PopupMenuItem(
                      value: 'craft_apps',
                      child: Row(
                        children: [
                          Icon(AppIcons.palette),
                          SizedBox(width: 12),
                          Text(context.l10n.pkCreativeApps),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterTabs() {
    final state = ref.watch(packageProvider);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          _buildTabButton(context.l10n.pkAll, 'all', state.source),
          const SizedBox(width: 8),
          _buildTabButton('Debian', 'apt', state.source),
          const SizedBox(width: 8),
          _buildTabButton('Snap', 'snap', state.source),
          const SizedBox(width: 8),
          _buildTabButton('Flatpak', 'flatpak', state.source),
          const SizedBox(width: 8),
          _buildTabButton('ArtCraft', 'craft', state.source),
        ],
      ),
    );
  }

  Widget _buildTabButton(String label, String value, String current) {
    final isSelected = current == value;

    return Expanded(
      child: InkWell(
        key: ValueKey('packages-tab-$value'),
        onTap: () => ref.read(packageProvider.notifier).setSource(value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? AppColors.systemBlue
                : Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPackages(PackageManagerState state) {
    final packages = state.filteredPackages;
    if (packages.isEmpty) {
      // Without Homebrew (or on Windows) nothing can be listed: the reason,
      // not «no packages».
      final blocked = _onLinux
          ? null
          : ref.read(packageProvider.notifier).privilegedUnavailableReason;
      return Center(
        child: Text(
          blocked != null && state.packages.isEmpty
              ? blocked
              : state.filter.isNotEmpty
              ? context.l10n.pkNoResults(state.filter)
              : state.appsOnly
              ? context.l10n.pkNoApps
              : context.l10n.pkNone,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontSize: 15),
        ),
      );
    }
    final count = Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          context.l10n.pkItems(packages.length),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 12,
          ),
        ),
      ),
    );
    final Widget body = state.view == PackageView.grid
        ? GridView.builder(
            key: const ValueKey('packages-grid'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 170,
              // Taller with bigger text: two lines of name and a version.
              mainAxisExtent:
                  132 + 40 * MediaQuery.textScalerOf(context).scale(1),
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: packages.length,
            itemBuilder: (context, i) {
              final pkg = packages[i];
              return AppGridTile(
                key: ValueKey('package-${pkg.source}-${pkg.name}'),
                icon: _icon(pkg, 56),
                title: pkg.displayName,
                subtitle: pkg.version,
                accent: _getSourceColor(pkg.source),
                badges: [_sourceBadge(pkg.source)],
                onTap: () => _showPackageDetails(pkg),
              );
            },
          )
        : ListView.separated(
            key: const ValueKey('packages-list'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            itemCount: packages.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (context, i) {
              final pkg = packages[i];
              return AppListRow(
                key: ValueKey('package-${pkg.source}-${pkg.name}'),
                icon: _icon(pkg, 40),
                title: pkg.displayName,
                subtitle: pkg.title == null
                    ? pkg.version
                    : '${pkg.name} · ${pkg.version}',
                detail: pkg.description,
                badges: [_sourceBadge(pkg.source)],
                onTap: () => _showPackageDetails(pkg),
              );
            },
          );
    return Column(
      children: [
        count,
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: body,
          ),
        ),
      ],
    );
  }

  Widget _icon(PackageInfo pkg, double size) => AppIconImage(
    path: pkg.iconPath,
    size: size,
    fallback: _getSourceIcon(pkg.source),
    tint: _getSourceColor(pkg.source),
  );

  AppTileBadge _sourceBadge(String source) =>
      AppTileBadge(_sourceLabel(source), _getSourceColor(source));

  String _sourceLabel(String source) => switch (source) {
    'apt' => 'Debian',
    'snap' => 'Snap',
    'flatpak' => 'Flatpak',
    kBrewCaskSource => context.l10n.pkBrewApp,
    kBrewFormulaSource => context.l10n.pkBrewTool,
    _ => source,
  };

  void _showPackageDetails(PackageInfo package) {
    final blocked = ref
        .read(packageProvider.notifier)
        .privilegedUnavailableReason;
    showModalBottomSheet(
      context: context,
      builder: (context) => Container(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _icon(package, 56),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        package.displayName,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${_sourceLabel(package.source)} · ${package.name} · '
                        'versione ${package.version}',
                        style: const TextStyle(
                          fontSize: 14,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (package.description != null)
              Text(package.description!, style: const TextStyle(fontSize: 14)),
            const SizedBox(height: 24),
            // Flatpak si gestisce con flatpak (o dal Launcher per ArtCraft):
            // qui solo apt e snap chiedono i permessi di amministratore.
            if (package.source == 'flatpak')
              Text(
                context.l10n.pkFlatpakNote,
                style: TextStyle(fontSize: 13, color: Colors.grey),
              )
            else if (package.isInstalled)
              ElevatedButton.icon(
                onPressed: blocked == null
                    ? () {
                        Navigator.pop(context);
                        _remove(package);
                      }
                    : null,
                icon: const Icon(AppIcons.delete),
                label: Text(context.l10n.pkRemove),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.systemRed,
                  minimumSize: const Size(double.infinity, 48),
                ),
              )
            else
              ElevatedButton.icon(
                onPressed: blocked == null
                    ? () {
                        Navigator.pop(context);
                        ref
                            .read(packageProvider.notifier)
                            .installPackage(package.name, package.source);
                      }
                    : null,
                icon: const Icon(AppIcons.download),
                label: Text(context.l10n.pkInstall),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.systemGreen,
                  minimumSize: const Size(double.infinity, 48),
                ),
              ),
            if (blocked != null && package.source != 'flatpak') ...[
              const SizedBox(height: 12),
              Text(
                blocked,
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// On Linux polkit's password is the second look before a removal;
  /// Homebrew asks nothing, so the page does.
  Future<void> _remove(PackageInfo package) async {
    if (!_onLinux) {
      final l10n = context.l10n;
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.pkRemoveAsk(package.displayName)),
          content: Text(l10n.pkRemoveBrewBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.commonCancel),
            ),
            TextButton(
              key: const ValueKey('packages-remove-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.pkRemove),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    await ref
        .read(packageProvider.notifier)
        .removePackage(package.name, package.source);
  }

  IconData _getSourceIcon(String source) {
    switch (source) {
      case 'apt':
        return AppIcons.aptPackage;
      case 'snap':
        return AppIcons.snapPackage;
      case 'flatpak':
        return Icons.layers_outlined;
      case kBrewFormulaSource:
        return AppIcons.terminal;
      default:
        return AppIcons.apps;
    }
  }

  Color _getSourceColor(String source) {
    switch (source) {
      case 'apt':
        return AppColors.systemOrange;
      case 'snap':
        return AppColors.systemGreen;
      case 'flatpak':
      case kBrewFormulaSource:
        return AppColors.systemTeal;
      case kBrewCaskSource:
        // Lighter than systemBlue, which the light theme's violet page hides.
        return const Color(0xFFA9D2FF);
      default:
        return AppColors.systemBlue;
    }
  }
}
