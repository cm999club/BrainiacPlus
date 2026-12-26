import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../controllers/ai_chat_controller.dart' show activeProjectProvider;
import '../../controllers/chat_scope.dart' show chatTaskRunningProvider;
import '../../controllers/chat_sessions_controller.dart';
import '../../services/chat_session_groups.dart';
import '../../services/chat_share.dart';
import '../../services/chat_share_files.dart';
import '../../services/chat_sessions_store.dart';
import '../agents/project_agents_section.dart';
import 'chat_share_dialog.dart';
import '../../../../core/utils/relative_time.dart';
import 'chat_sessions_menu.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The conversations, always in sight beside the chat — the list desktop
/// assistants keep on the left. The header menu stays for narrow windows,
/// where there is no room for a column.
///
/// Only the conversations: everything that is not a conversation moved to
/// the app's own sidebar (`lib/core/widgets/app_sidebar.dart`), reachable
/// with the hamburger from every page instead of from this one column.
class ChatSessionsSidebar extends ConsumerStatefulWidget {
  /// Inside a project page: see [ChatSessionsMenu.lockScope].
  final bool lockScope;

  const ChatSessionsSidebar({
    super.key,
    this.lockScope = false,
    this.panelWidth = ChatSessionsSidebar.width,
    this.onDetach,
    this.roomy = false,
  });

  /// Righe più grandi e leggibili: la pagina del progetto, dove l'elenco si
  /// apre e si chiude dalla sua icona a sinistra della chat.
  final bool roomy;

  /// Quanto è larga la colonna [roomy].
  static const roomyWidth = 300.0;

  /// La pagina del progetto la può staccare in una scheda sua: il
  /// pulsante accanto al titolo. Null = nessun pulsante.
  final VoidCallback? onDetach;

  /// Quanto è larga: la chat a tutta pagina la lascia scegliere.
  final double panelWidth;

  static const width = 260.0;

  @override
  ConsumerState<ChatSessionsSidebar> createState() =>
      _ChatSessionsSidebarState();
}

class _ChatSessionsSidebarState extends ConsumerState<ChatSessionsSidebar> {
  /// Il filtro vive nel widget, non nello stato persistito: è una domanda
  /// che ti fai adesso, non un'impostazione della conversazione.
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final project = ref.watch(activeProjectProvider);
    final state = ref.watch(chatSessionsProvider(project));
    final notifier = ref.read(chatSessionsProvider(project).notifier);
    // Un compito lavora nella conversazione aperta: cambiarla lo staccava.
    final held = ref.watch(chatTaskRunningProvider);
    // L'ordine lo possiede lo stato, non questo widget: lo leggono anche
    // il menu dell'intestazione e lo strumento MCP, e prima potevano
    // discordare.
    final all = state.byRecent;
    // Filtro sul titolo, insensibile a maiuscole e accenti di contorno.
    // Scorrere quindici righe per volta cercando una conversazione di
    // settimana scorsa era l'unico modo che c'era.
    final needle = _query.trim().toLowerCase();
    final sessions = needle.isEmpty
        ? all
        : all.where((s) => s.title.toLowerCase().contains(needle)).toList();

    // Le conversazioni per data dell'ultimo uso, con un titolo sopra ogni
    // gruppo: «Oggi», «Ieri», poi le più vecchie. La lista piatta non diceva
    // niente di quando si è parlato.
    final rows = <Object>[
      for (final g in groupRecent(sessions, DateTime.now())) ...[
        g.bucket,
        ...g.sessions,
      ],
    ];

    return SizedBox(
      width: widget.panelWidth,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Tooltip(
                message: held ? context.l10n.chatTaskRunningSwitch : '',
                child: FilledButton.icon(
                  onPressed: held ? null : notifier.newSession,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(context.l10n.chatNewChat),
                  style: FilledButton.styleFrom(
                    backgroundColor: HudTheme.accent.withValues(alpha: 0.18),
                    foregroundColor: HudTheme.accent,
                    minimumSize: const Size.fromHeight(42),
                    alignment: Alignment.centerLeft,
                  ),
                ),
              ),
            ),
            // Chi lavora in background al progetto sta con le conversazioni,
            // non dietro un'icona della testata (scelta dell'utente,
            // 2026-12-26). Fuori da un progetto non c'è.
            ProjectAgentsSection(roomy: widget.roomy),
            // Il campo compare solo quando c'è davvero qualcosa da
            // cercare: con tre conversazioni è un'altra riga di cromatura.
            if (all.length >= 6)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: TextField(
                  onChanged: (v) => setState(() => _query = v),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: context.l10n.chatSearchHint,
                    hintStyle: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 13,
                    ),
                    prefixIcon: Icon(
                      Icons.search,
                      size: 17,
                      color: Colors.white.withValues(alpha: 0.35),
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.05),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                widget.onDetach == null ? 4 : 0,
                widget.onDetach == null ? 12 : 4,
                widget.onDetach == null ? 6 : 0,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      needle.isEmpty
                          ? '${context.l10n.chatConversationsCaps} · ${all.length}'
                          : context.l10n.chatShownOf(
                              '${sessions.length}',
                              '${all.length}',
                            ),
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 2.4,
                        fontWeight: FontWeight.w700,
                        color: Colors.white.withValues(alpha: 0.6),
                      ),
                    ),
                  ),
                  if (widget.onDetach != null)
                    IconButton(
                      key: const ValueKey('chat-sessions-detach'),
                      tooltip: context.l10n.chatDetachSessions,
                      visualDensity: VisualDensity.compact,
                      iconSize: 16,
                      color: Colors.white.withValues(alpha: 0.6),
                      icon: const Icon(Icons.open_in_new),
                      onPressed: widget.onDetach,
                    ),
                ],
              ),
            ),
            if (sessions.isEmpty && needle.isNotEmpty)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      context.l10n.chatNoMatch(_query),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12.5,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final row = rows[i];
                    if (row is ChatBucket) {
                      return _BucketHeader(
                        row == ChatBucket.pinned
                            ? context.l10n.chatPinnedGroup
                            : row.label,
                      );
                    }
                    final s = row as ChatSessionMeta;
                    final active = s.id == state.activeId;
                    return _SessionTile(
                      roomy: widget.roomy,
                      title: s.title,
                      lastActivity: s.lastActivity,
                      active: active,
                      locked: held,
                      pinned: s.pinned,
                      onTap: () => notifier.select(s.id),
                      onPin: () => notifier.setPinned(s.id, !s.pinned),
                      onRename: () => showRenameChatDialog(
                        context,
                        notifier,
                        s.id,
                        s.title,
                      ),
                      onMove: () => showMoveChatDialog(
                        context,
                        ref,
                        fromProject: project,
                        sessionId: s.id,
                        title: s.title,
                        lockScope: widget.lockScope,
                      ),
                      onShare: () => showChatShareDialog(
                        context,
                        title: s.title,
                        identifier: ChatShare.identifier(
                          projectPath: project ?? '',
                          sessionId: s.id,
                        ),
                        write: () =>
                            exportChatShare(projectPath: project, session: s),
                      ),
                      onDelete: () => showDeleteChatDialog(
                        context,
                        notifier,
                        s.id,
                        s.title,
                      ),
                    );
                  },
                ),
              ),
            // Il piede con le destinazioni è salito nella sidebar
            // dell'app: la navigazione vive in un posto solo, e quelle
            // righe qui erano irraggiungibili sotto i 900px, dove questa
            // colonna non viene nemmeno costruita.
          ],
        ),
      ),
    );
  }
}

/// Una riga della lista: titolo sopra, quanto tempo fa sotto.
///
/// Prima diceva solo il titolo, e con venti conversazioni chiamate «Chat
/// 3», «Chat 7», «Chat 12» non c'era modo di scegliere.
/// Il registro è quello che `_RunRow` usa già nello storico esecuzioni:
/// titolo, sotto una riga quieta di contesto, il tempo a destra in
/// monospace.
class _SessionTile extends StatefulWidget {
  final String title;

  /// Un compito lavora nella conversazione aperta: niente cambi né azioni.
  final bool locked;

  /// Quando ci si è parlato l'ultima volta — la stessa chiave con cui la
  /// lista è ordinata. Mostrare la data di CREAZIONE accanto a un ordine
  /// per uso sarebbero due verità diverse sulla stessa riga.
  final DateTime lastActivity;
  final bool active;

  /// Fissata in cima: la riga porta la puntina, il menu offre di toglierla.
  final bool pinned;
  final VoidCallback onTap;
  final VoidCallback onPin;
  final VoidCallback onRename;
  final VoidCallback onMove;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  /// Testo e righe più grandi (vedi [ChatSessionsSidebar.roomy]).
  final bool roomy;

  const _SessionTile({
    this.roomy = false,
    required this.title,
    required this.lastActivity,
    required this.active,
    this.locked = false,
    this.pinned = false,
    required this.onTap,
    required this.onPin,
    required this.onRename,
    required this.onMove,
    required this.onShare,
    required this.onDelete,
  });

  @override
  State<_SessionTile> createState() => _SessionTileState();
}

class _SessionTileState extends State<_SessionTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    // Il menu resta montato sempre — toglierlo dall'albero gli toglierebbe
    // anche il posto nella navigazione da tastiera — ma si vede solo dove
    // serve. Prima erano venti «•••» in colonna lungo il bordo destro, a
    // contendere l'occhio all'unica cosa che stai leggendo: i titoli.
    final showMenu = active || _hover;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Material(
          color: active
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: widget.locked ? null : widget.onTap,
            child: Padding(
              padding: widget.roomy
                  ? const EdgeInsets.fromLTRB(14, 10, 4, 10)
                  : const EdgeInsets.fromLTRB(12, 6, 4, 6),
              child: Row(
                children: [
                  if (widget.pinned)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Icon(
                        Icons.push_pin,
                        size: 13,
                        color: HudTheme.accent.withValues(alpha: 0.8),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Il titolo intero a portata di puntatore: viene
                        // accorciato due volte, una dall'auto-titolo e una
                        // qui dentro 192px.
                        Tooltip(
                          message: widget.title,
                          waitDuration: const Duration(milliseconds: 600),
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: widget.roomy ? 15 : 13,
                              color: active
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: 0.78),
                              fontWeight: active
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        SizedBox(height: widget.roomy ? 3 : 1),
                        Text(
                          formatRelativeTime(widget.lastActivity),
                          style: TextStyle(
                            fontSize: widget.roomy ? 11.5 : 10.5,
                            fontFamily: 'monospace',
                            color: Colors.white.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Opacità, non montaggio condizionale: la riga non si
                  // riassesta quando il puntatore ci passa sopra.
                  AnimatedOpacity(
                    opacity: showMenu ? 1 : 0,
                    duration: const Duration(milliseconds: 120),
                    child: PopupMenuButton<VoidCallback>(
                      enabled: !widget.locked,
                      tooltip: widget.locked
                          ? context.l10n.chatTaskRunningSwitch
                          : context.l10n.chatSessionOptions,
                      // L'altezza della riga era decisa da QUESTO bottone:
                      // 40px di tocco attorno a 19px di testo. Vincolato,
                      // la riga la detta il contenuto.
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      icon: Icon(
                        Icons.more_horiz,
                        size: 17,
                        color: Colors.white.withValues(alpha: 0.45),
                      ),
                      onSelected: (action) => action(),
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: widget.onPin,
                          child: Text(
                            widget.pinned
                                ? context.l10n.chatUnpinMenu
                                : context.l10n.chatPinMenu,
                          ),
                        ),
                        PopupMenuItem(
                          value: widget.onRename,
                          child: Text(context.l10n.chatRenameMenu),
                        ),
                        PopupMenuItem(
                          value: widget.onMove,
                          child: Text(context.l10n.chatMoveMenu),
                        ),
                        PopupMenuItem(
                          value: widget.onShare,
                          child: Text(context.l10n.chatShareMenu),
                        ),
                        PopupMenuItem(
                          value: widget.onDelete,
                          child: Text(context.l10n.chatDeleteChat),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Il titolo di un gruppo della cronologia («Oggi», «Ieri»…). Non è una
/// conversazione: non si seleziona, non ha menu.
class _BucketHeader extends StatelessWidget {
  final String label;

  const _BucketHeader(this.label);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 10.5,
        letterSpacing: 1.4,
        fontWeight: FontWeight.w600,
        color: Colors.white.withValues(alpha: 0.6),
      ),
    ),
  );
}
