import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/mcp/mcp_server_config.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../craft_mcp.dart';
import '../craft_mcp_controller.dart';
import '../craft_suite.dart';
import '../craft_window_link.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/dialogs/room_dialog.dart';

/// Whether agents work in the window of the app [id]; null when there is
/// nothing to say. Read when the page opens and again at each click on the
/// button: the permission is the other app's.
final craftWindowAccessProvider = FutureProvider.autoDispose
    .family<CraftWindowAccess?, String>((ref, id) async {
      final servers = ref.watch(
        extendedSettingsProvider.select((s) => s.mcpServers),
      );
      if (!enabledCraftIds(servers).contains(id)) return null;
      return craftWindowAccess(
        servers.firstWhere((s) => s.name == id && isCraftServer(s)),
      );
    });

/// Writes the person's permission, or takes it back with a null folder; a
/// seam for tests.
final letAgentsUseWindowProvider =
    Provider<Future<void> Function(McpServerConfig config, String? folder)>(
      (ref) => letAgentsUseWindow,
    );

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
    final row = MergeSemantics(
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
    final access = ref.watch(craftWindowAccessProvider(widget.app.id)).value;
    if (access == null) return row;
    final name = widget.app.name;
    return Row(
      children: [
        Expanded(child: row),
        IconButton(
          key: ValueKey('craft-window-${widget.app.id}'),
          onPressed: () => _explain(access),
          icon: Icon(
            access.allowed ? AppIcons.visibilityOn : AppIcons.visibilityOff,
            size: 16,
          ),
          color: access.allowed
              ? Colors.white.withValues(alpha: 0.75)
              : Colors.amber,
          tooltip: access.allowed
              ? context.l10n.cafWindowOpen(name)
              : context.l10n.cafWindowClosed(name),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        ),
      ],
    );
  }

  /// The permission is the person's: this says what it opens, and only the
  /// button of the dialog gives it or takes it back.
  Future<void> _explain(CraftWindowAccess access) async {
    final t = context.l10n;
    final name = widget.app.name;
    final folder = access.folder;
    final messenger = ScaffoldMessenger.of(context);
    final yes = await roomConfirm(
      context,
      title: access.allowed ? t.cafWindowOpen(name) : t.cafWindowClosed(name),
      icon: access.allowed ? AppIcons.visibilityOn : AppIcons.visibilityOff,
      body: [
        if (access.allowed)
          t.cafWindowTakeBack(folder)
        else ...[
          t.cafWindowWhy,
          access.fenced
              ? t.cafWindowAllows(name, folder)
              : t.cafWindowAllowsLoose(name, folder),
          access.ownWindow ? t.cafWindowOwn(name) : t.cafWindowOthers,
          t.cafWindowUndo,
        ],
      ].join('\n\n'),
      go: RoomAction(
        key: const ValueKey('craft-window-allow'),
        label: access.allowed ? t.cafWindowRevoke : t.cafWindowAllow,
        onPressed: () {},
        tone: RoomActionTone.primary,
      ),
      keepKey: const ValueKey('craft-window-keep'),
      keepLabel: t.commonCancel,
    );
    if (!yes || !mounted) return;
    String? failed;
    try {
      final servers = ref.read(extendedSettingsProvider).mcpServers;
      await ref.read(letAgentsUseWindowProvider)(
        servers.firstWhere((s) => s.name == widget.app.id && isCraftServer(s)),
        access.allowed ? null : folder,
      );
    } on CraftAppOpen {
      failed = t.cafWindowCloseFirst(name);
    } catch (e) {
      failed = t.cafWindowFailed(name, '$e');
    }
    if (failed != null) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
    if (mounted) ref.invalidate(craftWindowAccessProvider(widget.app.id));
  }
}
