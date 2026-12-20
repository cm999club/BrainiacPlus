import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../settings/providers/extended_settings_provider.dart';
import '../craft_mcp.dart';
import '../craft_mcp_controller.dart';
import '../craft_suite.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Usa con l'agente»: accende il server MCP dell'app, così l'agente può
/// lavorarci dalla chat. Va nello spazio `extra` della scheda.
///
/// Lo stato è la lista dei server nelle impostazioni, non una copia: un
/// server spento in Impostazioni → Strumenti → Server MCP si vede spento
/// anche qui.
class CraftAgentSwitch extends ConsumerStatefulWidget {
  const CraftAgentSwitch({super.key, required this.app});

  final CraftApp app;

  @override
  ConsumerState<CraftAgentSwitch> createState() => _CraftAgentSwitchState();
}

class _CraftAgentSwitchState extends ConsumerState<CraftAgentSwitch> {
  /// Spento mentre salva: due clic svelti non si accavallano sulla stessa
  /// lista.
  bool _saving = false;

  Future<void> _toggle(bool on) async {
    setState(() => _saving = true);
    // Preso prima dell'attesa: dopo, questo context può non esserci più.
    final messenger = ScaffoldMessenger.of(context);
    final t = context.l10n;
    final List<String> clashes;
    try {
      clashes = await setCraftAgentEnabled(ref.read, widget.app.id, on);
    } catch (e) {
      // Il disco che rifiuta, le impostazioni non ancora lette: prima era un
      // errore asincrono che nessuno vedeva.
      final reason = e is StateError ? e.message : '$e';
      messenger.showSnackBar(
        SnackBar(content: Text(t.cafAgentSaveFailed(widget.app.name, reason))),
      );
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (clashes.isEmpty) return;
    // Il server dell'utente resta com'è: cosa farne è una scelta sua. La
    // pagina dei server non rinomina (ogni riga ha Attiva, Fidato, Su
    // richiesta e Togli, e «Aggiungi» rifiuta un nome che c'è già): prima
    // la frase diceva «rinominalo», e non si poteva.
    messenger.showSnackBar(
      SnackBar(content: Text(t.cafMcpClash(clashes.first, t.spMcpServers))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    final on = enabledCraftIds(servers).contains(widget.app.id);
    // Una voce sola per il lettore di schermo: «Usa con l'agente,
    // interruttore, acceso», non un interruttore senza nome.
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.l10n.cafUseWithAgent,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.75),
                fontSize: 12.5,
              ),
            ),
          ),
          Switch(
            key: ValueKey('craft-agent-${widget.app.id}'),
            value: on,
            onChanged: _saving ? null : _toggle,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
  }
}
