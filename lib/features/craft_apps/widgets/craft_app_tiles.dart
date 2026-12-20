import 'package:material_ui/material_ui.dart';
import 'craft_l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/app_icon_image.dart';
import '../../../core/widgets/app_tiles.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../craft_colors.dart';
import '../craft_suite.dart';
import '../craft_suite_provider.dart';
import 'craft_agent_switch.dart';
import 'craft_launcher_panel.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Whether [app] answers [query]: its name, id, Italian line or the
/// Launcher's tagline, any case.
bool craftAppMatches(CraftApp app, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return [
    app.name,
    app.id,
    app.labelIt,
    app.tagline ?? '',
    app.publisher ?? '',
  ].any((s) => s.toLowerCase().contains(q));
}

/// The labels of an app's tile: version or «non installata», how it is
/// installed, a new version, a community app.
List<AppTileBadge> craftAppBadges(
  CraftSuiteState suite,
  CraftApp app, {
  bool statusUnknown = false,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final install = suite.installed[app.id];
  final update = suite.updateFor(app);
  return [
    if (install == null && statusUnknown)
      AppTileBadge(t.cafStatusUnknown, HudTheme.amber)
    else if (install == null)
      AppTileBadge(t.cafNotInstalled, Colors.white.withValues(alpha: 0.6))
    else
      AppTileBadge(
        install.version.isEmpty ? t.cafInstalledWord : 'v${install.version}',
        HudTheme.ok,
      ),
    if (install != null && app.kind == CraftAppKind.app)
      AppTileBadge(
        install.kind == CraftInstallKind.appImage ? 'AppImage' : 'Flatpak',
        Colors.white.withValues(alpha: 0.65),
      ),
    if (update != null)
      AppTileBadge(
        t.cafUpdateAvailable(update),
        HudTheme.amber,
        key: ValueKey('craft-tile-update-${app.id}'),
      ),
    if (app.community) const AppTileBadge('comunità', HudTheme.violetSoft),
  ];
}

/// ArtCraft's apps as tiles or rows with their real icons; a click opens
/// an installed app, or sends to the Launcher for one that is missing.
///
/// Same rules as the cards: one launch per app at a time, nothing starts
/// when the suite cannot run here ([unavailable]), and with the Flatpak
/// list unknown ([statusUnknown]) a click tries to open instead of
/// offering to install what may be there already. Rows carry the agent
/// switch and «Aggiorna nel Launcher».
class CraftAppTiles extends ConsumerStatefulWidget {
  const CraftAppTiles({
    super.key,
    required this.apps,
    required this.view,
    this.unavailable,
    this.statusUnknown = false,
    this.agentIds = const {},
  });

  final List<CraftApp> apps;
  final AppTilesView view;
  final String? unavailable;
  final bool statusUnknown;

  /// Apps whose MCP server is on: their switch stays, even uninstalled.
  final Set<String> agentIds;

  @override
  ConsumerState<CraftAppTiles> createState() => _CraftAppTilesState();
}

class _CraftAppTilesState extends ConsumerState<CraftAppTiles> {
  final _launching = <String>{};

  Future<void> _tap(CraftApp app) async {
    final suite = ref.read(craftSuiteProvider);
    if (!suite.isInstalled(app) && !widget.statusUnknown) {
      return openLauncherOrOffer(context, ref);
    }
    if (!_launching.add(app.id)) return;
    setState(() {});
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await ref.read(craftSuiteProvider.notifier).launch(app);
      if (!r.ok) messenger.showSnackBar(SnackBar(content: Text(r.message)));
    } finally {
      _launching.remove(app.id);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final suite = ref.watch(craftSuiteProvider);
    final blocked = widget.unavailable != null;
    VoidCallback? onTap(CraftApp app) =>
        blocked || _launching.contains(app.id) ? null : () => _tap(app);
    Widget icon(CraftApp app, double size) => AppIconImage(
      path: suite.icons[app.id],
      size: size,
      fallback: Icons.palette_outlined,
      tint: craftAppColor(app),
      dimmed: !suite.isInstalled(app) && !widget.statusUnknown,
    );
    List<AppTileBadge> badges(CraftApp app) => craftAppBadges(
      suite,
      app,
      statusUnknown: widget.statusUnknown,
      l10n: context.l10n,
    );

    if (widget.view == AppTilesView.list) {
      return Column(
        children: [
          for (final app in widget.apps)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: AppListRow(
                key: ValueKey('craft-tile-${app.id}'),
                icon: icon(app, 40),
                title: app.name,
                subtitle: app.labelIn(context.l10n),
                badges: badges(app),
                onTap: onTap(app),
                trailing: _rowControls(suite, app),
              ),
            ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, c) {
        const gap = 12.0;
        final columns = ((c.maxWidth + gap) / (150 + gap)).floor().clamp(1, 8);
        final width = (c.maxWidth - gap * (columns - 1)) / columns;
        // Taller with bigger text: the name and line wrap, the tile grows.
        final height = 150 + 40 * MediaQuery.textScalerOf(context).scale(1);
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final app in widget.apps)
              SizedBox(
                width: width,
                height: height,
                child: AppGridTile(
                  key: ValueKey('craft-tile-${app.id}'),
                  icon: icon(app, 56),
                  title: app.name,
                  subtitle: app.labelIn(context.l10n),
                  accent: craftAppColor(app),
                  badges: badges(app),
                  onTap: onTap(app),
                ),
              ),
          ],
        );
      },
    );
  }

  /// The agent switch (installed apps, or one whose server is still on)
  /// and the way to the Launcher for an update.
  Widget? _rowControls(CraftSuiteState suite, CraftApp app) {
    final agent =
        app.mcp != null &&
        (suite.isInstalled(app) || widget.agentIds.contains(app.id));
    final update = widget.unavailable == null && suite.updateFor(app) != null;
    if (!agent && !update) return null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (update)
          CraftLauncherButton(
            app: app,
            label: suite.hasLauncher
                ? context.l10n.historyUpdate
                : context.l10n.cafInstallLauncher,
          ),
        if (agent) SizedBox(width: 170, child: CraftAgentSwitch(app: app)),
      ],
    );
  }
}
