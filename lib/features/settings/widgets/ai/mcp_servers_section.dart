import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../../../core/widgets/logo_tile.dart';
import '../../../ai_assistant/mcp/mcp_library.dart';
import '../../../ai_assistant/mcp/mcp_providers.dart';
import '../../../ai_assistant/mcp/mcp_server_config.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/mcp_login_provider.dart';
import '../../screens/pages/mcp_catalog_page.dart';
import '../../screens/pages/mcp_library_page.dart';
import '../../providers/mcp_servers_controller.dart';
import '../settings_action.dart';
import '../settings_card.dart';
import '../settings_input.dart';
import '../settings_spacing.dart';
import '../settings_text.dart';
import '../settings_warning.dart';
import 'mcp/mcp_import_dialog.dart';
import 'mcp/mcp_server_avatar.dart';
import 'mcp/mcp_server_brand.dart';
import 'mcp/mcp_server_card.dart';
import 'mcp/mcp_server_dialog.dart';
import 'mcp/mcp_server_templates.dart';

export 'mcp/mcp_import_dialog.dart' show McpImportDialog;
export 'mcp/mcp_server_dialog.dart' show McpServerDialog;
export 'mcp/mcp_server_templates.dart' show McpServerTemplate;

/// Configure the MCP servers the agent can use: the whole «Server MCP» page.
///
/// On top the overview (how many servers, how many on, the tools the agent
/// gets, how many need a look) with the trust note and the actions; then a
/// card per server. The rule of each state is [mcpServerState], every
/// change goes through [McpServersEditor]: this widget only lays them out.
///
/// The security note is not decoration: adding a server launches an arbitrary
/// local process with the user's permissions, and that server's tool
/// descriptions land in the model's context. The MCP spec asks clients to make
/// clear which tools are exposed to the model — this page is where that
/// happens.
class McpServersSection extends ConsumerStatefulWidget {
  const McpServersSection({super.key});

  /// From this width the server cards stand two by two.
  static const double twoColumns = 980;

  /// From this many servers the filters appear: below, the whole list is
  /// already in view.
  static const int filtersFrom = 4;

  @override
  ConsumerState<McpServersSection> createState() => _McpServersSectionState();
}

class _McpServersSectionState extends ConsumerState<McpServersSection> {
  McpFilter _filter = McpFilter.all;
  final _search = TextEditingController();
  String _query = '';

  /// Remote servers whose login is in progress, and why the last one failed.
  final _loggingIn = <String>{};
  final _loginErrors = <String, String>{};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  McpServersEditor get _editor => McpServersEditor(ref.read);

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    final connection = ref.watch(mcpConnectionProvider);
    final states = {
      for (final s in servers) s.name: mcpServerState(s, connection),
    };
    final overview = mcpOverview(servers, connection);
    // Un filtro che non trova più niente (l'ultimo guasto riparato) torna a
    // «Tutti» da solo: una pagina vuota con dei server sembrerebbe un errore.
    final filter = servers.length < McpServersSection.filtersFrom
        ? McpFilter.all
        : _filter;
    final brands = {for (final s in servers) s.name: mcpBrandOfConfig(s)};
    // La ricerca vale solo quando si vede: sotto i quattro server non c'è.
    final query = servers.length < McpServersSection.filtersFrom
        ? ''
        : _query.trim().toLowerCase();
    final shown = [
      for (final s in servers)
        if (mcpFilterAdmits(filter, states[s.name]!) &&
            mcpSearchAdmits(s, brands[s.name]!, query))
          s,
    ];

    Widget card(McpServerConfig server) => McpServerCard(
      // Con la chiave, la card tolta porta via il suo elemento e il suo
      // fuoco: senza, l'elemento passava al server dopo e il fuoco della
      // tastiera restava sul suo cestino.
      key: ValueKey(server.name),
      server: server,
      state: states[server.name]!,
      // Letti solo quando si aprono i dettagli: l'elenco degli strumenti
      // serve lì e basta.
      tools: () => ref
          .read(mcpConnectionProvider)
          .valueOrNull
          ?.toolsByServer[server.name],
      onChanged: (updated) => _editor.replace(server.name, updated),
      onEdit: () => _edit(server, servers),
      onDelete: () => _removeWithUndo(server),
      onRetry: _reconnect,
      login: server.isRemote ? _loginOf(server) : null,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final two = constraints.maxWidth >= McpServersSection.twoColumns;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _OverviewCard(
              overview: overview,
              faces: [
                for (final s in servers)
                  if (s.enabled) brands[s.name]!,
              ],
              onAdd: () => _add(servers),
              onImport: () => _import(servers),
              onCatalog: () => McpCatalogPage.open(context),
              onReconnect: overview.active == 0 ? null : _reconnect,
            ),
            const SizedBox(height: SettingsSpacing.cardGap),
            if (servers.isEmpty)
              const _EmptyState()
            else ...[
              if (servers.length >= McpServersSection.filtersFrom) ...[
                _FilterBar(
                  wide: constraints.maxWidth >= 720,
                  filters: _Filters(
                    selected: filter,
                    overview: overview,
                    onSelected: (f) => setState(() => _filter = f),
                  ),
                  search: _SearchField(
                    controller: _search,
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    query.isEmpty
                        ? t.mcpFilterEmpty
                        : t.mcpSearchEmpty(_query.trim()),
                    style: SettingsText.helper,
                  ),
                )
              else if (two)
                for (var i = 0; i < shown.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.only(
                      bottom: SettingsSpacing.cardGap,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: card(shown[i])),
                        const SizedBox(width: SettingsSpacing.cardGap),
                        Expanded(
                          child: i + 1 < shown.length
                              ? card(shown[i + 1])
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  )
              else
                for (final s in shown)
                  Padding(
                    padding: const EdgeInsets.only(
                      bottom: SettingsSpacing.cardGap,
                    ),
                    child: card(s),
                  ),
            ],
            const SizedBox(height: SettingsSpacing.cardGap),
            _Gallery(
              added: {for (final b in brands.values) b.id},
              columns: constraints.maxWidth >= 900
                  ? 4
                  : constraints.maxWidth >= 480
                  ? 2
                  : 1,
              onPick: (tpl) => _add(servers, template: tpl),
            ),
          ],
        );
      },
    );
  }

  McpLoginState _loginOf(McpServerConfig server) {
    final url = server.url!;
    final logins = ref.read(mcpLoginsProvider);
    return McpLoginState(
      loggedIn: logins.isLoggedIn(url),
      busy: _loggingIn.contains(url),
      error: _loginErrors[url],
      onLogin: () => _login(url),
      onLogout: () {
        logins.logout(url);
        setState(() => _loginErrors.remove(url));
        _reconnect();
      },
    );
  }

  /// Logs in to a remote server: the browser opens on its page; back here,
  /// the servers reconnect with the token.
  Future<void> _login(String url) async {
    setState(() {
      _loggingIn.add(url);
      _loginErrors.remove(url);
    });
    String? error;
    try {
      await ref.read(mcpLoginsProvider).login(url);
    } catch (e) {
      error = '$e';
    }
    if (!mounted) return;
    setState(() {
      _loggingIn.remove(url);
      if (error != null) _loginErrors[url] = error;
    });
    if (error == null) _reconnect();
  }

  /// Tries again the servers that did not start: a reconcile, so the ones
  /// running keep their process.
  void _reconnect() => ref.invalidate(mcpConnectionProvider);

  Future<void> _add(
    List<McpServerConfig> servers, {
    McpServerTemplate? template,
  }) async {
    final created = await showDialog<McpServerConfig>(
      context: context,
      builder: (_) => McpServerDialog(
        existingNames: {for (final s in servers) s.name},
        template: template,
      ),
    );
    if (created == null || !mounted) return;
    _editor.add([created]);
  }

  Future<void> _import(List<McpServerConfig> servers) async {
    final added = await showDialog<List<McpServerConfig>>(
      context: context,
      builder: (_) =>
          McpImportDialog(existingNames: {for (final s in servers) s.name}),
    );
    if (added == null || added.isEmpty || !mounted) return;
    _editor.add(added);
  }

  Future<void> _edit(
    McpServerConfig server,
    List<McpServerConfig> servers,
  ) async {
    final updated = await showDialog<McpServerConfig>(
      context: context,
      builder: (_) => McpServerDialog(
        initial: server,
        existingNames: {
          for (final s in servers)
            if (s.name != server.name) s.name,
        },
      ),
    );
    if (updated == null || !mounted) return;
    _editor.replace(server.name, updated);
  }

  /// Il cestino cancellava subito comando, argomenti ed env scritti a mano:
  /// un clic sbagliato e via. Ora toglie e offre di rimettere ogni server
  /// tolto mentre la SnackBar era in vista, ciascuno al suo posto.
  void _removeWithUndo(McpServerConfig target) {
    // Preso adesso: la SnackBar vive nello ScaffoldMessenger dell'app e
    // sopravvive alla pagina, e il ref di una sezione smontata lancia.
    final container = ProviderScope.containerOf(context, listen: false);
    final editor = McpServersEditor(container.read);
    if (editor.remove(target.name) == null) return;
    final gen = editor.removalGeneration;
    final count = editor.pendingRemovals.length;
    final t = context.l10n;
    final messenger = ScaffoldMessenger.of(context)
      // La SnackBar di prima se ne va, ma le sue rimozioni no: le rimette
      // l'«Annulla» di questa.
      ..hideCurrentSnackBar();
    messenger
        .showSnackBar(
          SnackBar(
            content: Text(
              count == 1
                  ? t.mcpRemovedOne(target.name)
                  : t.mcpRemovedMany('$count'),
            ),
            // Con il lettore di schermo quattro secondi non bastano a
            // raggiungere «Annulla», e un «Annulla» tardivo non fa danni:
            // rimette solo i server tolti nella lista di adesso.
            persist: MediaQuery.accessibleNavigationOf(context),
            action: SnackBarAction(
              label: t.commonCancel,
              onPressed: editor.undo,
            ),
          ),
        )
        .closed
        // Sostituita da un'altra rimozione, il conto continua; chiusa per
        // ogni altro motivo, lo si chiude.
        .then((_) => editor.forgetRemovals(gen));
  }
}

/// The numbers of the page, the trust note and the actions.
class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.overview,
    required this.faces,
    required this.onAdd,
    required this.onImport,
    required this.onCatalog,
    required this.onReconnect,
  });

  final McpOverview overview;

  /// The icons of the servers that are on, in the list's order.
  final List<McpBrand> faces;
  final VoidCallback onAdd;
  final VoidCallback onImport;
  final VoidCallback onCatalog;
  final VoidCallback? onReconnect;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return SettingsCard(
      key: const ValueKey('mcp.overview'),
      emphasis: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ExcludeSemantics(
                child: LogoTile(
                  asset: ServiceLogo.mcp.asset,
                  label: ServiceLogo.mcp.label,
                  size: 30,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  ServiceLogo.mcp.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              if (faces.isNotEmpty) _FaceStrip(faces: faces),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final tiles = [
                _Stat(
                  icon: AppIcons.machine,
                  value: overview.servers,
                  label: t.mcpStatServers,
                ),
                _Stat(
                  icon: AppIcons.power,
                  value: overview.active,
                  label: t.mcpStatActive,
                ),
                _Stat(
                  icon: AppIcons.listChecks,
                  value: overview.tools,
                  label: t.mcpStatTools,
                ),
                _Stat(
                  icon: AppIcons.warning,
                  value: overview.attention,
                  label: t.mcpStatAttention,
                  accent: overview.attention > 0 ? HudTheme.amber : null,
                ),
              ];
              // Quattro in fila quando c'è posto, due per riga sotto.
              final perRow = constraints.maxWidth >= 520 ? 4 : 2;
              final width = (constraints.maxWidth - 10 * (perRow - 1)) / perRow;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final tile in tiles) SizedBox(width: width, child: tile),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          SettingsWarning(t.mcpIntro, boxed: true),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              // Il peso delle altre azioni della scheda: tutte passano da
              // SettingsAction.
              SettingsAction(
                onPressed: onAdd,
                icon: AppIcons.add,
                label: t.mcpAdd,
              ),
              SettingsAction(
                key: const ValueKey('mcp.catalog.open'),
                onPressed: onCatalog,
                icon: AppIcons.library,
                label: t.mcpCatalogOpen,
              ),
              SettingsAction(
                onPressed: onImport,
                icon: AppIcons.braces,
                label: t.mcpImport,
              ),
              if (onReconnect != null)
                Tooltip(
                  message: t.mcpReconnectTip,
                  child: SettingsAction(
                    onPressed: onReconnect,
                    icon: AppIcons.refresh,
                    label: t.mcpReconnect,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.value,
    required this.label,
    this.accent,
  });

  final IconData icon;
  final int value;
  final String label;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final color = accent ?? Colors.white;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: (accent ?? Colors.white).withValues(
            alpha: accent == null ? 0.05 : 0.1,
          ),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: (accent ?? Colors.white).withValues(alpha: 0.1),
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color.withValues(alpha: 0.8)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$value',
                    style: TextStyle(
                      color: color,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.selected,
    required this.overview,
    required this.onSelected,
  });

  final McpFilter selected;
  final McpOverview overview;
  final ValueChanged<McpFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final entries = [
      (McpFilter.all, AppIcons.list, t.mcpFilterAll, overview.servers),
      (McpFilter.active, AppIcons.power, t.mcpFilterActive, overview.active),
      (
        McpFilter.attention,
        AppIcons.warning,
        t.mcpFilterAttention,
        overview.attention,
      ),
      (
        McpFilter.off,
        AppIcons.unplug,
        t.mcpFilterOff,
        overview.servers - overview.active,
      ),
    ];
    return GlassChipTheme(
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (filter, icon, label, count) in entries)
            ChoiceChip(
              key: ValueKey('mcp.filter.${filter.name}'),
              avatar: Icon(icon, size: 15),
              label: Text('$label · $count'),
              selected: filter == selected,
              showCheckmark: false,
              onSelected: (_) => onSelected(filter),
            ),
        ],
      ),
    );
  }
}

/// No server yet: what MCP gives, and the way in.
class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return SettingsCard(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: HudTheme.accent.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(AppIcons.plug, size: 24, color: HudTheme.accent),
          ),
          const SizedBox(height: 14),
          // La riga d'aiuto delle altre card: era bianco al 45%, sotto 4,5:1.
          Text(
            t.mcpNone,
            textAlign: TextAlign.center,
            style: SettingsText.helper,
          ),
          const SizedBox(height: 6),
          Text(
            t.mcpEmptyHow,
            textAlign: TextAlign.center,
            style: SettingsText.helper,
          ),
        ],
      ),
    );
  }
}

/// Whether [server] matches the search [query] (already lower case): its
/// name, its command line or its program's name. An empty query admits all.
bool mcpSearchAdmits(McpServerConfig server, McpBrand brand, String query) {
  if (query.isEmpty) return true;
  return server.name.toLowerCase().contains(query) ||
      [
        server.command,
        ...server.args,
        ?server.url,
      ].join(' ').toLowerCase().contains(query) ||
      brand.label.toLowerCase().contains(query);
}

/// The icons of the servers that are on, overlapping, top right of the
/// overview: what the agent has at hand, at a glance.
class _FaceStrip extends StatelessWidget {
  const _FaceStrip({required this.faces});

  final List<McpBrand> faces;

  /// More than this many, and a «+N» closes the strip.
  static const int most = 6;
  static const double size = 26;
  static const double step = 23;

  @override
  Widget build(BuildContext context) {
    final drawn = faces.take(most).toList();
    final more = faces.length - drawn.length;
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            key: const ValueKey('mcp.overview.faces'),
            width: size + step * (drawn.length - 1),
            height: size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (var i = 0; i < drawn.length; i++)
                  Positioned(
                    left: i * step,
                    child: McpServerAvatar(brand: drawn[i], size: size),
                  ),
              ],
            ),
          ),
          if (more > 0) ...[
            const SizedBox(width: 8),
            Text(
              '+$more',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.75),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The filters and the search on one row when there is room, the search
/// under them otherwise.
class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.wide,
    required this.filters,
    required this.search,
  });

  final bool wide;
  final Widget filters;
  final Widget search;

  @override
  Widget build(BuildContext context) {
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [filters, const SizedBox(height: 10), search],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: filters),
        const SizedBox(width: 12),
        SizedBox(width: 280, child: search),
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        key: const ValueKey('mcp.search'),
        controller: controller,
        onChanged: onChanged,
        style: settingsInputText,
        decoration: settingsInputDecoration(hint: t.mcpSearchHint).copyWith(
          isDense: true,
          prefixIcon: Icon(AppIcons.search, size: 16),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  tooltip: t.mcpSearchClear,
                  icon: Icon(AppIcons.close, size: 16),
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                ),
        ),
      ),
    );
  }
}

/// The ready-made servers as tiles with their icon: a click opens the form
/// already filled in, to check and add. The ones already among the servers
/// say so, and still open (a second folder for «files», say).
class _Gallery extends StatelessWidget {
  const _Gallery({
    required this.added,
    required this.columns,
    required this.onPick,
  });

  /// The brand ids of the configured servers.
  final Set<String> added;
  final int columns;
  final ValueChanged<McpServerTemplate> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return SettingsCard(
      key: const ValueKey('mcp.gallery'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.sparkles, size: 16, color: HudTheme.violetSoft),
              const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    t.mcpTemplates,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('mcp.library.open'),
                onPressed: () => McpLibraryPage.open(context),
                icon: Icon(AppIcons.star, size: 15),
                label: Text('${t.mcpLibraryOpen} · ${kMcpLibrary.length}'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(t.mcpGallerySub, style: SettingsText.helper),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 10.0;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final tpl in McpServerTemplate.all)
                    SizedBox(
                      width: width,
                      child: _GalleryTile(
                        template: tpl,
                        added: added.contains(tpl.brand.id),
                        onTap: () => onPick(tpl),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _GalleryTile extends StatefulWidget {
  const _GalleryTile({
    required this.template,
    required this.added,
    required this.onTap,
  });

  final McpServerTemplate template;
  final bool added;
  final VoidCallback onTap;

  @override
  State<_GalleryTile> createState() => _GalleryTileState();
}

class _GalleryTileState extends State<_GalleryTile> {
  bool _hot = false;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final tpl = widget.template;
    final brand = tpl.brand;
    final label = tpl.labelOf(t);
    final note = tpl.noteOf(t);
    return Semantics(
      button: true,
      label: widget.added ? '$label, ${t.mcpGalleryAdded}' : label,
      hint: t.mcpGalleryOpen,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('mcp.gallery.${tpl.id}'),
          onTap: widget.onTap,
          onHover: (v) => setState(() => _hot = v),
          onFocusChange: (v) => setState(() => _hot = v),
          borderRadius: BorderRadius.circular(14),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: Colors.white.withValues(alpha: _hot ? 0.08 : 0.04),
              border: Border.all(
                color: _hot
                    ? brand.tint.withValues(alpha: 0.6)
                    : Colors.white.withValues(alpha: 0.1),
              ),
              boxShadow: _hot
                  ? [
                      BoxShadow(
                        color: brand.tint.withValues(alpha: 0.18),
                        blurRadius: 18,
                      ),
                    ]
                  : null,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                McpServerAvatar(brand: brand, size: 34),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: SettingsText.helper.copyWith(
                          fontSize: 11.5,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (widget.added)
                  Tooltip(
                    message: t.mcpGalleryAdded,
                    child: Icon(
                      AppIcons.checkCircle,
                      size: 16,
                      color: HudTheme.ok,
                    ),
                  )
                else
                  Icon(
                    AppIcons.add,
                    size: 16,
                    color: Colors.white.withValues(alpha: _hot ? 0.95 : 0.55),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
