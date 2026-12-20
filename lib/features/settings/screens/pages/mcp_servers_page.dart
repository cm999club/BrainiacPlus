import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/layout/breakpoints.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/mcp/mcp_providers.dart';
import '../../../ai_assistant/mcp/mcp_registry.dart';
import '../../../ai_assistant/mcp/mcp_server_config.dart';
import '../../providers/extended_settings_provider.dart';
import '../../widgets/ai/mcp_servers_section.dart';
import '../../providers/mcp_servers_controller.dart';
import '../../widgets/settings_link_row.dart';
import '../../../../routes/app_routes.dart';
import 'settings_subpage.dart';

/// «Server MCP» in poche parole, per la riga che apre la pagina: quanti
/// server ci sono, quanti sono attivi e quanti di quelli attivi non
/// rispondono.
///
/// Le parole sono quelle della pagina. Attivo è l'interruttore del server
/// (`enabled`), «Attiva» col nome del server nella sua riga; uno spento,
/// «Disattivato», non conta. [unavailable] sono i server attivi che la
/// pagina segna «Non disponibile» ([mcpServersUnavailable]): «2 server · 2
/// attivi, 1 non disponibile». Prima la riga diceva «acceso» anche di un
/// server che non partiva, mentre un'altra riga delle impostazioni,
/// «Registro del motore», dice «acceso» di un motore che risponde davvero.
///
/// La fiducia è un'altra scelta: un server attivo e non fidato resta attivo
/// (chiede in chat prima di agire, e gli agenti in background lo
/// rifiutano), e lo si legge nella pagina.
String mcpServersSummary(
  List<McpServerConfig> servers, {
  int unavailable = 0,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  if (servers.isEmpty) return t.pgNoServer;
  final on = servers.where((s) => s.enabled).length;
  final active = on == 0 ? t.pgNoneActive : t.pgActive(on);
  // Solo fra quelli attivi: uno spento non prova nemmeno a partire.
  final down = unavailable.clamp(0, on);
  final failing = down == 0 ? '' : t.pgUnavailable(down);
  return t.pgServers(active, failing, servers.length);
}

/// della pillola di ogni card ([mcpServerState]), letta dalla stessa
/// della pillola di ogni riga (`McpServersSection`), letta dalla stessa
/// connessione ([mcpConnectionProvider]), così la riga e la pagina dicono
/// la stessa cosa. Mentre si collega nessuno (la pagina dice
/// «Connessione…»); una connessione fallita per intero li segna tutti;
/// finita, quelli che il registro elenca fra i fallimenti. Un fallimento
/// rimasto di un server tolto o spento non conta.
int mcpServersUnavailable(
  List<McpServerConfig> servers,
  AsyncValue<McpRegistry> connection,
) => servers
    .where((s) => mcpServerState(s, connection).health == McpHealth.failed)
    .length;

/// La riga di Strumenti → INTEGRAZIONI che porta alla pagina dei server
/// MCP, col riassunto a destra.
///
/// Il riassunto legge la stessa lista che legge la sezione
/// (`extendedSettingsProvider`, `mcpServers`): un server aggiunto, tolto,
/// attivato o disattivato nella pagina si vede qui al ritorno, senza
/// rileggere niente. Legge anche la connessione ai server, per dire quanti
/// non rispondono, ma solo se c'è già: nell'app la tiene viva la shell
/// (`DashboardScreen`, che collega i server all'avvio), e l'unica strada
/// verso questa riga passa da lei, quindi leggerla non avvia nessun
/// processo. Una riga costruita fuori dalla shell (un test, una rotta che
/// verrà) non la crea: lì il riassunto dice solo quanti server ci sono e
/// quanti attivi.
class McpServersLinkRow extends ConsumerWidget {
  const McpServersLinkRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    final unavailable = ref.exists(mcpConnectionProvider)
        ? ref.watch(
            mcpConnectionProvider.select(
              (connection) => mcpServersUnavailable(servers, connection),
            ),
          )
        : 0;
    return SettingsLinkRow(
      icon: AppIcons.plug,
      title: context.l10n.pgMcpTitle,
      subtitle: context.l10n.pgMcpSub,
      summary: mcpServersSummary(
        servers,
        unavailable: unavailable,
        l10n: context.l10n,
      ),
      onTap: () => McpServersPage.open(context),
    );
  }
}

/// La pagina dei server MCP: la sezione intera ([McpServersSection]), con
/// la panoramica (numeri, nota sulla fiducia, «Aggiungi server MCP»,
/// «Incolla configurazione», «Ricollega») e una card per server.
///
/// Stava in linea nella scheda Strumenti, la sezione più lunga della scheda
/// e quella che si tocca di rado: ora la scheda ne tiene la riga, e i
/// server stanno qui. La sezione è la stessa, con le stesse chiavi e lo
/// stesso comportamento.
class McpServersPage extends StatelessWidget {
  const McpServersPage({super.key});

  /// Il nome della pagina e della riga che la apre.
  static const title = 'Server MCP';

  /// Cosa si trova qui: la frase che la sezione aveva come sottotitolo.
  static const subtitle =
      'Strumenti per l\'agente, da server Model Context Protocol';

  /// Spinge la pagina sopra le impostazioni; Esc e «Indietro» tornano.
  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const McpServersPage()));

  @override
  Widget build(BuildContext context) {
    return SettingsSubpage(
      title: context.l10n.pgMcpTitle,
      subtitle: context.l10n.pgMcpSub,
      // Card affiancate da 980 px: la pagina prende più della colonna dei
      // moduli, fino alla larghezza massima dei contenuti.
      maxContentWidth: Breakpoints.maxContent,
      children: [
        // La stessa sezione vive anche in Connessioni, accanto a GitHub,
        // assistenti e gateway: da qui si va lì, e da lì si torna.
        SettingsLinkRow(
          key: const ValueKey('mcp.page.connections'),
          icon: AppIcons.network,
          title: context.l10n.cnLinkConn,
          subtitle: context.l10n.cnLinkConnSub,
          onTap: () => Navigator.of(context).pushNamed(AppRoutes.connections),
        ),
        const SizedBox(height: 14),
        // La sezione porta le sue card: la panoramica e una per server.
        const KeyedSubtree(
          key: ValueKey('mcp.page.servers'),
          child: McpServersSection(),
        ),
      ],
    );
  }
}
