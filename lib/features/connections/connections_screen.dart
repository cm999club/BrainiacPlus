import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/gateway/gateway_process.dart';
import '../../core/layout/breakpoints.dart';
import '../ai_assistant/mcp/mcp_providers.dart' show mcpConnectionProvider;
import '../settings/screens/pages/mcp_servers_page.dart'
    show mcpServersSummary, mcpServersUnavailable;
import '../settings/widgets/ai/mcp_servers_section.dart';
import '../../core/services/service_logo.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_nav.dart';
import '../../core/widgets/service_mark.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import '../settings/providers/extended_settings_provider.dart';
import 'gateway/gateway_clients_card.dart';
import 'gateway/gateway_providers.dart'
    show gatewayBinaryPathProvider, gatewayStateProvider;
import 'connection_parts.dart';
import 'core_map.dart';
import 'git/git_section.dart';
import 'echo/echo_card.dart';
import 'dependencies/dependencies_section.dart';
import 'external_tools/external_tools_section.dart';
import 'google/google_card.dart';
import 'instagram/instagram_card.dart';
import 'mcp_client_recipe.dart';
import 'mcp_binary_stamp.dart';
import 'mcpb_sidecar.dart';
import 'seo/seo_section.dart';
import 'whatsapp/whatsapp_card.dart';
import 'local_services/local_services_section.dart';
import '../../core/window/app_title_bar.dart';
import '../../core/window/page_title.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// The parts of «Connessioni», each a page of its own.
///
/// MCP is one part: the gateway (BrainiacPlus lending its tools) and the
/// servers it takes tools from used to be two entries, «Server MCP» and
/// «Gateway e server MCP», and the user asked why (2026-12-14).
enum ConnectionsSection {
  git,
  whatsapp,
  instagram,
  google,
  echo,
  seo,
  localServices,
  dependencies,
  externalTools,
  mcpServers,
  assistants,
}

/// Dove si collega BrainiacPlus al resto.
///
/// Senza [section] è il pannello: una riga di stato e una scheda per parte
/// (Git, GitHub e GitLab · WhatsApp · Instagram · Google · Server MCP · Assistenti AI), ognuna
/// apre la sua sottopagina (questa stessa schermata con [section]); negli Assistenti ogni assistente
/// apre la sua pagina ([assistant] è il nome della ricetta). Una volta era
/// una pagina sola, lunga e difficile da leggere (l'utente, 2026-12-13).
///
/// Dice solo cose verificabili: quali client risultano installati **su
/// questa macchina**, se il binario è stato compilato, e quale ricetta è
/// stata provata davvero contro quale è la forma standard.
class ConnectionsScreen extends ConsumerStatefulWidget {
  /// La radice del progetto. Iniettabile per i test.
  final String projectRoot;

  /// La home dell'utente. Iniettabile per i test.
  final String home;

  /// La sottopagina; null è il pannello.
  final ConnectionsSection? section;

  /// Nella sottopagina degli assistenti, quello aperto (nome della ricetta).
  final String? assistant;

  ConnectionsScreen({
    super.key,
    String? projectRoot,
    String? home,
    this.section,
    this.assistant,
  }) : home = home ?? (userHomeDir() ?? ''),
       projectRoot = projectRoot ?? '${userHomeDir() ?? '~'}/BrainiacPlus';

  String get binaryPath => '$projectRoot/build/brainiac-mcp';

  /// L'estensione per Claude Desktop, prodotta da tool/mcpb/build.sh.
  String get bundlePath => '$projectRoot/build/brainiacplus.mcpb';

  String get compileCommand => mcpBinaryCompileCommand(projectRoot);

  @override
  ConsumerState<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

class _ConnectionsScreenState extends ConsumerState<ConnectionsScreen> {
  _BinaryState? _built;

  @override
  void initState() {
    super.initState();
    _check();
  }

  /// Il binario si giudica dal marcatore che porta nei byte (letto senza
  /// eseguirlo, con un tetto di tempo), mai da un file accanto: finché non è
  /// letto, le ricette non lo usano.
  Future<void> _check() async {
    if (_built != null) setState(() => _built = null);
    _BinaryState state;
    try {
      state = !File(widget.binaryPath).existsSync()
          ? _BinaryState.missing
          : await mcpBinaryIsCurrent(widget.binaryPath)
          ? _BinaryState.ready
          : _BinaryState.stale;
    } on FileSystemException {
      state = _BinaryState.missing;
    }
    if (!mounted) return;
    setState(() => _built = state);
  }

  List<McpClientRecipe> _recipes() {
    // Pronto solo un pacchetto che dice di essere almeno 1.4.1 (il sidecar
    // di build.sh): uno vecchio, o di cui non si sa, non ha il ponte.
    final bundleReady =
        File(widget.bundlePath).existsSync() &&
        mcpbVersionIsCurrent(readMcpbSidecarVersion(widget.bundlePath));
    return mcpClientRecipes(
      binaryPath: widget.binaryPath,
      gatewayBinaryPath: ref.watch(gatewayBinaryPathProvider),
      home: widget.home,
      // Solo se è pronto: altrimenti la card dà il comando per costruirlo,
      // invece di un percorso a un file che non va.
      bundlePath: bundleReady ? widget.bundlePath : null,
      // Solo un binario che dice di nascondere i segreti entra in un comando.
      binaryCurrent: _built == _BinaryState.ready,
      l10n: context.l10n,
    );
  }

  void _open(ConnectionsSection section, {String? assistant}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConnectionsScreen(
          projectRoot: widget.projectRoot,
          home: widget.home,
          section: section,
          assistant: assistant,
        ),
      ),
    );
  }

  /// From this width the hub is two columns: the menu on the left, the
  /// open part on the right. Below it, each part is a page of its own.
  static const double _columnsFrom = 1000;

  /// In two columns, the part shown on the right (Git to start).
  ({ConnectionsSection section, String? assistant}) _pane = (
    section: ConnectionsSection.git,
    assistant: null,
  );

  /// Whether the last build drew two columns.
  bool _columnsNow = false;

  /// Opens the map of the Core; a node that Connessioni manages comes back
  /// and opens its part, on the right in two columns, as a page otherwise.
  ///
  /// In two columns the map takes the right column, and the menu stays.
  Future<void> _openMap() async {
    if (_columnsNow) {
      setState(() => _showMap = true);
      return;
    }
    final target = await CoreMapPage.open(context);
    if (target == null || !mounted) return;
    _open(target.section, assistant: target.assistant);
  }

  /// In two columns, whether the right column shows the map of the Core.
  bool _showMap = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final recipes = _recipes();
    final status = _status(recipes);

    return PageEscapeScope(
      child: Scaffold(
        body: Container(
          decoration: AppTheme.backgroundGradient(isDark),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, box) {
                final columns =
                    widget.section == null && box.maxWidth >= _columnsFrom;
                _columnsNow = columns;
                final String title;
                final Widget body;
                if (columns) {
                  title = context.l10n.cnTitle;
                  body = _columns(recipes, status);
                } else {
                  final List<Widget> children;
                  (title, children) = switch (widget.section) {
                    null => (context.l10n.cnTitle, _hub(recipes, status)),
                    final s => (
                      _titleOf(s, widget.assistant),
                      _content(s, widget.assistant, recipes),
                    ),
                  };
                  body = _readable(children);
                }
                return Column(
                  children: [
                    _header(title),
                    Expanded(child: body),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// One column of content, at a readable width: lines of 1800 px were the
  /// first thing wrong with the old page.
  Widget _readable(List<Widget> children, {double maxWidth = 920}) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
        children: children,
      ),
    ),
  );

  String _titleOf(ConnectionsSection section, String? assistant) =>
      switch (section) {
        ConnectionsSection.git => context.l10n.cnSecGit,
        ConnectionsSection.whatsapp => context.l10n.waTitle,
        ConnectionsSection.instagram => context.l10n.igTitle,
        ConnectionsSection.google => context.l10n.gglTitle,
        ConnectionsSection.echo => context.l10n.echoTitle,
        ConnectionsSection.seo => context.l10n.seoTitle,
        ConnectionsSection.localServices => context.l10n.lsTitle,
        ConnectionsSection.dependencies => context.l10n.depTitle,
        ConnectionsSection.externalTools => context.l10n.extTitle,
        ConnectionsSection.mcpServers => context.l10n.cnSecMcp,
        ConnectionsSection.assistants when assistant != null => assistant,
        ConnectionsSection.assistants => context.l10n.cnSecAssistants,
      }.toUpperCase();

  /// What a part shows, the same in a page of its own and in the right
  /// column: one source for both.
  List<Widget> _content(
    ConnectionsSection section,
    String? assistant,
    List<McpClientRecipe> recipes,
  ) => switch (section) {
    // Git, GitHub e GitLab insieme: chi firma, le chiavi, gli account e i
    // server (spec 2026-12-29-git-connections-design).
    ConnectionsSection.git => [const GitSection()],
    // Il tuo WhatsApp personale, dall'OpenWA tutto tuo su 127.0.0.1:2790
    // (spec 2026-12-10-whatsapp-personale).
    ConnectionsSection.whatsapp => [const WhatsappCard()],
    // Reel e storie video sui profili della persona, con le API di Meta e la
    // sua chiave (spec 2026-12-28-instagram-publishing-design).
    ConnectionsSection.instagram => [const InstagramCard()],
    // La suite Google, col client OAuth della persona e workspace-mcp.
    ConnectionsSection.google => [const GoogleCard()],
    // I vecchi Echo sbloccati, stanze di BrainiacPlus (spec
    // 2026-12-22-echo-dot-design).
    ConnectionsSection.echo => [const EchoCard()],
    // Gli strumenti SEO (spec 2026-12-14-seo-tools-design).
    ConnectionsSection.seo => [const SeoSection()],
    // Tutti i servizi sul loopback, in un posto (spec
    // 2026-12-15-local-services-hub-design).
    ConnectionsSection.localServices => [const LocalServicesSection()],
    // I programmi che servono su questo computer, e come arrivano (spec
    // 2026-12-28-dependencies-design).
    ConnectionsSection.dependencies => [const DependenciesSection()],
    // I programmi di altri e la loro versione (spec
    // 2026-12-24-external-tools-design).
    ConnectionsSection.externalTools => [const ExternalToolsSection()],
    ConnectionsSection.mcpServers => _mcp(),
    ConnectionsSection.assistants when assistant != null => _assistant(
      recipes,
      assistant,
    ),
    ConnectionsSection.assistants => _assistants(recipes),
  };

  // ── Lo stato di ogni parte ─────────────────────────────────────────────

  _HubStatus _status(List<McpClientRecipe> recipes) {
    final l10n = context.l10n;

    // Server MCP: la stessa riga della scheda Strumenti.
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    final unavailable = ref.exists(mcpConnectionProvider)
        ? ref.watch(
            mcpConnectionProvider.select(
              (c) => mcpServersUnavailable(servers, c),
            ),
          )
        : 0;
    final mcpLine = mcpServersSummary(
      servers,
      unavailable: unavailable,
      l10n: l10n,
    );

    // Assistenti: quanti installati qui, quanti collegati al gateway.
    final found = recipes
        .where((r) => r.presence == ClientPresence.found)
        .length;
    final clients = ref.watch(
      extendedSettingsProvider.select((s) => s.gatewayClients.length),
    );
    final assistLine =
        '${l10n.cnAssistFound(found, recipes.length)} · '
        '${l10n.cnAssistClients(clients)}';

    // Il gateway, nella stessa riga dei server: è l'altro verso del MCP.
    final gw = ref.watch(gatewayStateProvider).valueOrNull;
    final binaryReady = _built == _BinaryState.ready;
    final (Color gwTone, String gwShort) = !binaryReady && _built != null
        ? (HudTheme.amber, l10n.cnGwShortBuild)
        : switch (gw) {
            GatewayRunning() => (HudTheme.ok, l10n.cnGwShortOn),
            GatewayStopped() ||
            GatewayStarting() ||
            null => (Colors.white.withValues(alpha: 0.5), l10n.cnGwShortOff),
            _ => (HudTheme.amber, l10n.cnGwShortCheck),
          };
    // Il colore peggiore fra i due versi: un server giù o un gateway da
    // controllare si vedono già dal pannello.
    final mcpTone = unavailable > 0 || gwTone == HudTheme.amber
        ? HudTheme.amber
        : servers.any((s) => s.enabled) || gwTone == HudTheme.ok
        ? HudTheme.ok
        : Colors.white.withValues(alpha: 0.5);

    return _HubStatus({
      // Quelle che si leggono da sole: una regola con la griglia
      // INTEGRAZIONI di Impostazioni → Strumenti (connection_parts.dart).
      for (final part in const [
        ConnectionsSection.git,
        ConnectionsSection.whatsapp,
        ConnectionsSection.instagram,
        ConnectionsSection.google,
        ConnectionsSection.echo,
        ConnectionsSection.seo,
        ConnectionsSection.localServices,
        ConnectionsSection.dependencies,
        ConnectionsSection.externalTools,
      ])
        part: connectionPartStatus(ref, part)!,
      ConnectionsSection.mcpServers: ('$mcpLine · $gwShort', mcpTone),
      ConnectionsSection.assistants: (
        assistLine,
        found > 0 ? HudTheme.ok : Colors.white.withValues(alpha: 0.5),
      ),
    });
  }

  ({Widget mark, String title, String subtitle}) _part(ConnectionsSection s) =>
      connectionPartFace(context, s);

  // ── Il pannello, una colonna ───────────────────────────────────────────

  List<Widget> _hub(List<McpClientRecipe> recipes, _HubStatus status) => [
    _intro(context.l10n.cnHubIntro),
    const SizedBox(height: 18),
    for (final s in ConnectionsSection.values) ...[
      _HubTile(
        key: ValueKey('connections.hub.${s.name}'),
        mark: _part(s).mark,
        title: _part(s).title,
        subtitle: _part(s).subtitle,
        status: status.of(s).$1,
        tone: status.of(s).$2,
        onTap: () => _open(s),
      ),
      const SizedBox(height: 12),
    ],
    const SizedBox(height: 8),
    CoreMapButton(onTap: _openMap),
  ];

  // ── Il pannello, due colonne ───────────────────────────────────────────

  Widget _columns(List<McpClientRecipe> recipes, _HubStatus status) {
    final pane = _pane;
    void select(ConnectionsSection s, [String? assistant]) => setState(() {
      _pane = (section: s, assistant: assistant);
      _showMap = false;
    });
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 300,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  key: const ValueKey('connections.menu'),
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 24),
                  children: [
                    for (final s in ConnectionsSection.values) ...[
                      _MenuItem(
                        key: ValueKey('connections.menu.${s.name}'),
                        mark: _part(s).mark,
                        title: _part(s).title,
                        status: status.of(s).$1,
                        tone: status.of(s).$2,
                        selected:
                            !_showMap &&
                            pane.section == s &&
                            pane.assistant == null,
                        onTap: () => select(s),
                      ),
                      // Gli assistenti, uno per riga, sotto la loro voce.
                      if (s == ConnectionsSection.assistants)
                        for (final r in recipes)
                          _MenuSubItem(
                            key: ValueKey(
                              'connections.menu.assistant.${r.name}',
                            ),
                            title: r.name,
                            found: r.presence == ClientPresence.found,
                            selected:
                                !_showMap &&
                                pane.section == s &&
                                pane.assistant == r.name,
                            onTap: () => select(s, r.name),
                          ),
                      const SizedBox(height: 6),
                    ],
                  ],
                ),
              ),
              // Il piede della colonna: la mappa di tutto ciò che ruota
              // attorno al Core.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
                child: CoreMapButton(onTap: _openMap, selected: _showMap),
              ),
            ],
          ),
        ),
        Container(
          width: 1,
          margin: const EdgeInsets.symmetric(vertical: 12),
          color: Colors.white.withValues(alpha: 0.08),
        ),
        Expanded(
          child: _showMap
              ? KeyedSubtree(
                  key: const ValueKey('connections.pane.coreMap'),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _paneTitle(context.l10n.cmTitle.toUpperCase()),
                        Expanded(
                          child: CoreMapView(
                            onSelect: (t) => select(t.section, t.assistant),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : KeyedSubtree(
                  key: ValueKey(
                    'connections.pane.${pane.section.name}'
                    '.${pane.assistant ?? ''}',
                  ),
                  child: _readable(
                    [
                      _paneTitle(_titleOf(pane.section, pane.assistant)),
                      const SizedBox(height: 12),
                      ..._content(pane.section, pane.assistant, recipes),
                    ],
                    maxWidth: pane.section == ConnectionsSection.mcpServers
                        ? Breakpoints.maxContent
                        : 920,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _paneTitle(String text) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        letterSpacing: 2.4,
      ),
    ),
  );

  // ── Le sottopagine ─────────────────────────────────────────────────────

  List<Widget> _assistants(List<McpClientRecipe> recipes) => [
    _intro(context.l10n.cnAssistListIntro),
    const SizedBox(height: 16),
    for (final r in recipes) ...[
      _AssistantRow(
        key: ValueKey('connections.assistant.${r.name}'),
        recipe: r,
        // In two columns the row opens on the right; alone, a page.
        onTap: () => widget.section == null
            ? setState(
                () => _pane = (
                  section: ConnectionsSection.assistants,
                  assistant: r.name,
                ),
              )
            : _open(ConnectionsSection.assistants, assistant: r.name),
      ),
      const SizedBox(height: 10),
    ],
    const SizedBox(height: 8),
    _intro(context.l10n.cnSameBlock),
  ];

  List<Widget> _assistant(List<McpClientRecipe> recipes, String name) {
    final recipe = recipes.where((r) => r.name == name).firstOrNull;
    if (recipe == null) return [_intro(context.l10n.cnSameBlock)];
    // Codex CLI e Cursor puntano al binario: il suo stato sta sopra la
    // ricetta, che lo chiama «la scheda in alto».
    final needsBinary =
        recipe.kind == RecipeKind.configBlock && _built != _BinaryState.ready;
    return [
      _intro(context.l10n.cnAssistDetailIntro(recipe.name)),
      const SizedBox(height: 14),
      if (needsBinary) ...[_binaryCard(), const SizedBox(height: 14)],
      _ClientCard(recipe: recipe),
    ];
  }

  /// «Server MCP»: tutto il MCP di BrainiacPlus in una pagina. In cima lo
  /// stato del gateway in tre righe (processo e porta, server compilato,
  /// client), poi i server da cui l'app prende strumenti, con stato, errori
  /// e azioni (la stessa sezione di Impostazioni → Strumenti → «Server
  /// MCP»: un widget, due porte), infine i dettagli del gateway.
  List<Widget> _mcp() => [
    _intro(context.l10n.cnMcpIntro),
    const SizedBox(height: 16),
    _GatewayStrip(
      key: const ValueKey('connections.mcp.gateway'),
      built: _built,
    ),
    const SizedBox(height: 24),
    _heading(context.l10n.cnMcpServersHeading),
    const SizedBox(height: 10),
    const KeyedSubtree(
      key: ValueKey('connections.mcpServers'),
      child: McpServersSection(),
    ),
    const SizedBox(height: 28),
    _heading(context.l10n.cnMcpGatewayHeading),
    const SizedBox(height: 10),
    _intro(context.l10n.cnGwIntro),
    const SizedBox(height: 14),
    _binaryCard(),
    const SizedBox(height: 22),
    _heading(context.l10n.cnClientsHeading),
    const SizedBox(height: 10),
    GatewayClientsCard(
      fallbackBinaryPath: _built == _BinaryState.ready
          ? widget.binaryPath
          : null,
    ),
  ];

  Widget _binaryCard() => _BinaryCard(
    built: _built,
    path: widget.binaryPath,
    command: widget.compileCommand,
    onRefresh: _check,
  );

  Widget _heading(String text) => Text(
    text,
    style: TextStyle(
      fontSize: 10,
      letterSpacing: 2.4,
      fontWeight: FontWeight.w700,
      color: Colors.white.withValues(alpha: 0.6),
    ),
  );

  Widget _header(String title) {
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(
          children: [
            const PageNavCluster(),
            const SizedBox(width: 4),
            Flexible(
              child: PageTitle(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 3,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _intro(String text) {
    return Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.72),
        fontSize: 13.5,
        height: 1.5,
      ),
    );
  }
}

/// La striscia del gateway in cima a «Server MCP»: acceso o spento e su
/// quale porta, se il server è compilato, quanti client ha. Solo parole già
/// decise altrove (`gatewayStateLine`, la riga del binario della card).
class _GatewayStrip extends ConsumerWidget {
  const _GatewayStrip({super.key, required this.built});

  final _BinaryState? built;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state =
        ref.watch(gatewayStateProvider).valueOrNull ?? const GatewayStopped();
    final clients = ref.watch(
      extendedSettingsProvider.select((s) => s.gatewayClients.length),
    );
    final (stateTone, stateLine) = gatewayStateLine(state, l10n);
    final (Color binTone, String binLine) = switch (built) {
      null => (Colors.white.withValues(alpha: 0.45), l10n.cnChecking),
      _BinaryState.ready => (HudTheme.ok, l10n.cnServerBuilt),
      _BinaryState.stale => (HudTheme.amber, l10n.cnRebuildBinary),
      _BinaryState.missing => (HudTheme.amber, l10n.cnBuildFirst),
    };
    final muted = Colors.white.withValues(alpha: 0.62);

    Widget line(Color tone, String text, {Key? key}) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: tone,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(color: tone.withValues(alpha: 0.6), blurRadius: 6),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              key: key,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            HudTheme.accent.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.035),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: ServiceMark(logos: [ServiceLogo.mcp], size: 30),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l10n.cnMcpGatewayTitle,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '127.0.0.1:$kGatewayPort',
                      style: TextStyle(
                        color: muted,
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
                line(
                  stateTone,
                  stateLine,
                  key: const ValueKey('connections.mcp.gateway.state'),
                ),
                line(
                  binTone,
                  binLine,
                  key: const ValueKey('connections.mcp.gateway.binary'),
                ),
                line(
                  clients > 0
                      ? HudTheme.ok
                      : Colors.white.withValues(alpha: 0.45),
                  l10n.cnAssistClients(clients),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Lo stato di ogni parte, in parole e nel suo colore: lo leggono le schede
/// del pannello e il menu delle due colonne.
class _HubStatus {
  const _HubStatus(this._lines);
  final Map<ConnectionsSection, (String, Color)> _lines;
  (String, Color) of(ConnectionsSection s) => _lines[s]!;
}

/// Una voce del menu a sinistra: logo, nome e lo stato in una riga.
class _MenuItem extends StatelessWidget {
  const _MenuItem({
    super.key,
    required this.mark,
    required this.title,
    required this.status,
    required this.tone,
    required this.selected,
    required this.onTap,
  });

  final Widget mark;
  final String title;
  final String status;
  final Color tone;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: selected
                  ? HudTheme.accent.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? HudTheme.accent.withValues(alpha: 0.45)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                SizedBox(width: 40, height: 30, child: FittedBox(child: mark)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: tone,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              status,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.65),
                                fontSize: 11.5,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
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

/// Un assistente sotto la sua voce del menu.
class _MenuSubItem extends StatelessWidget {
  const _MenuSubItem({
    super.key,
    required this.title,
    required this.found,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool found;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: Padding(
        padding: const EdgeInsets.only(left: 50, top: 2),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: selected
                    ? HudTheme.accent.withValues(alpha: 0.14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        color: Colors.white.withValues(
                          alpha: found ? 0.9 : 0.65,
                        ),
                        fontSize: 13,
                      ),
                    ),
                  ),
                  if (found)
                    const Icon(AppIcons.check, size: 14, color: HudTheme.ok),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Una scheda del pannello: logo, titolo, cosa c'è dentro e lo stato di
/// adesso, in una riga col suo colore (detto a parole: un colore da solo non
/// dice quale delle due cose è).
class _HubTile extends StatelessWidget {
  const _HubTile({
    super.key,
    required this.mark,
    required this.title,
    required this.subtitle,
    required this.status,
    required this.tone,
    required this.onTap,
  });

  final Widget mark;
  final String title;
  final String subtitle;
  final String status;
  final Color tone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.045),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Row(
            children: [
              SizedBox(width: 64, child: Center(child: mark)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: tone,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            status,
                            style: TextStyle(
                              color:
                                  tone == HudTheme.ok || tone == HudTheme.amber
                                  ? tone
                                  : Colors.white.withValues(alpha: 0.65),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(
                AppIcons.chevronRight,
                size: 18,
                color: Colors.white.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Un assistente nell'elenco: nome, cosa è, se è installato qui.
class _AssistantRow extends StatelessWidget {
  const _AssistantRow({super.key, required this.recipe, required this.onTap});

  final McpClientRecipe recipe;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final found = recipe.presence == ClientPresence.found;
    final logo = switch (recipe.name) {
      'Claude Code' || 'Claude Desktop' => ServiceLogo.claude,
      'Codex CLI' => ServiceLogo.chatGpt,
      _ => null,
    };
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.035),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: found ? 0.14 : 0.07),
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 32,
                child: Center(
                  child: logo != null
                      ? ServiceMark(logos: [logo], size: 22)
                      : Icon(
                          AppIcons.typeBot,
                          size: 20,
                          color: Colors.white.withValues(alpha: 0.7),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      recipe.name,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: found ? 1 : 0.75),
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      recipe.what,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              _Tag(
                text: found
                    ? context.l10n.cnFoundHere
                    : context.l10n.cnNotFoundHere,
                tone: found ? HudTheme.ok : Colors.white.withValues(alpha: 0.3),
              ),
              const SizedBox(width: 6),
              Icon(
                AppIcons.chevronRight,
                size: 18,
                color: Colors.white.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Il prerequisito di Codex CLI e Cursor: senza il binario, le loro ricette
/// registrano un percorso che non esiste. Claude Code e Claude Desktop
/// passano dal gateway.
/// Il binario stdio: mancante, vecchio (compilato prima di uno scrub
/// diverso: serve i segreti in chiaro) o pronto.
enum _BinaryState { missing, stale, ready }

class _BinaryCard extends StatelessWidget {
  final _BinaryState? built;
  final String path;
  final String command;
  final VoidCallback onRefresh;

  const _BinaryCard({
    required this.built,
    required this.path,
    required this.command,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final ready = built == _BinaryState.ready;
    final stale = built == _BinaryState.stale;
    final tone = built == null
        ? Colors.white.withValues(alpha: 0.3)
        : ready
        ? HudTheme.ok
        : HudTheme.amber;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tone.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ready ? Icons.check_circle_outline : Icons.build_outlined,
                size: 18,
                color: tone,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  ready
                      ? context.l10n.cnServerBuilt
                      : stale
                      ? context.l10n.cnRebuildBinary
                      : context.l10n.cnBuildFirst,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh, size: 16),
                color: Colors.white.withValues(alpha: 0.45),
                tooltip: context.l10n.cnRecheck,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.cnServerFor,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 12,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            built == null
                ? context.l10n.cnChecking
                : ready
                ? path
                : stale
                ? context.l10n.cnStaleBinary
                : context.l10n.cnWithout,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 12,
              fontFamily: ready ? 'monospace' : null,
              height: 1.4,
            ),
          ),
          if (!ready) ...[
            const SizedBox(height: 8),
            CommandBox(command: command),
          ],
        ],
      ),
    );
  }
}

class _ClientCard extends StatelessWidget {
  final McpClientRecipe recipe;

  const _ClientCard({required this.recipe});

  @override
  Widget build(BuildContext context) {
    final found = recipe.presence == ClientPresence.found;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: found ? 0.14 : 0.07),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  recipe.name,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: found ? 1 : 0.75),
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              // «Trovato qui» non è una promessa che funzionerà: è ciò che
              // si vede sul disco. Detto così invece che con un pallino,
              // perché un colore da solo non dice quale delle due cose è.
              _Tag(
                text: found
                    ? context.l10n.cnFoundHere
                    : context.l10n.cnNotFoundHere,
                tone: found ? HudTheme.ok : Colors.white.withValues(alpha: 0.3),
              ),
              if (recipe.verified) ...[
                const SizedBox(width: 6),
                const _Tag(text: 'provato', tone: HudTheme.accent),
              ],
            ],
          ),
          const SizedBox(height: 3),
          Text(
            recipe.what,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 10),
          if (recipe.caveat != null) ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: HudTheme.amber.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: HudTheme.amber.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: HudTheme.amber.withValues(alpha: 0.9),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      recipe.caveat!,
                      style: TextStyle(
                        color: HudTheme.amber.withValues(alpha: 0.9),
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (recipe.kind == RecipeKind.bridge) ...[
            if (recipe.snippet.isEmpty)
              Text(
                context.l10n.gwNoGateway,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 12,
                ),
              )
            else ...[
              if (recipe.before != null) _note(recipe.before!),
              CommandBox(command: recipe.snippet),
              if (recipe.after != null) _note(recipe.after!),
            ],
          ] else if (recipe.kind == RecipeKind.bundle) ...[
            for (final step in recipe.steps) _note(step),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                recipe.configPath != null
                    ? context.l10n.cnBundle
                    : context.l10n.cnRebuildExt(kMcpbMinVersion),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 12,
                ),
              ),
            ),
            CommandBox(command: recipe.snippet),
          ] else if (recipe.configPath != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                recipe.kind == RecipeKind.configBlock
                    ? context.l10n.cnPasteIn('${recipe.configPath}')
                    : recipe.configPath!,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontFamily: 'monospace',
                  fontSize: 11,
                ),
              ),
            ),
          if (recipe.kind != RecipeKind.bridge &&
              recipe.kind != RecipeKind.bundle)
            if (recipe.snippet.isEmpty)
              _note(context.l10n.cnBuildServerFirst)
            else
              CommandBox(command: recipe.snippet),
        ],
      ),
    );
  }

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.55),
        fontSize: 12,
        height: 1.4,
      ),
    ),
  );
}

class _Tag extends StatelessWidget {
  final String text;
  final Color tone;

  const _Tag({required this.text, required this.tone});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tone.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: tone,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Il comando o il blocco, col bottone per copiarlo: nessuno trascrive a
/// mano un percorso assoluto senza sbagliarlo.
class CommandBox extends StatefulWidget {
  final String command;

  const CommandBox({super.key, required this.command});

  @override
  State<CommandBox> createState() => _CommandBoxState();
}

class _CommandBoxState extends State<CommandBox> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SelectableText(
              widget.command,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                height: 1.5,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ),
          IconButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.command));
              if (!mounted) return;
              setState(() => _copied = true);
              await Future<void>.delayed(const Duration(seconds: 2));
              if (mounted) setState(() => _copied = false);
            },
            icon: Icon(_copied ? Icons.check : Icons.copy_rounded, size: 15),
            color: _copied ? HudTheme.ok : Colors.white.withValues(alpha: 0.5),
            tooltip: _copied ? context.l10n.commonCopied : context.l10n.cnCopy,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
        ],
      ),
    );
  }
}
