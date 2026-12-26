import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../dashboard/controllers/projects_provider.dart';
import '../../controllers/ai_chat_controller.dart' show activeProjectProvider;
import '../../controllers/chat_scope.dart';
import '../../controllers/chat_sessions_controller.dart';
import '../../services/chat_session_move.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Compact chat-session switcher for the panel header: lists the sessions of
/// the active project (check on the current one) plus new/rename/delete.
/// Selecting a session swaps the history store, which rebuilds the chat
/// controller with that conversation — same mechanism as switching project.
class ChatSessionsMenu extends ConsumerWidget {
  /// Inside a project page: a moved conversation leaves, the page stays.
  final bool lockScope;

  const ChatSessionsMenu({super.key, this.lockScope = false});

  static const _newValue = '\u0000new';
  static const _renameValue = '\u0000rename';
  static const _moveValue = '\u0000move';
  static const _deleteValue = '\u0000delete';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = ref.watch(activeProjectProvider);
    final state = ref.watch(chatSessionsProvider(project));
    final notifier = ref.read(chatSessionsProvider(project).notifier);
    final active = state.sessions.where((s) => s.id == state.activeId).toList();
    final activeTitle = active.isEmpty ? 'Chat' : active.first.title;
    // Cambiare, spostare o cancellare la conversazione sotto un compito che
    // lavora la staccava a metà: il menu aspetta che finisca.
    final held = ref.watch(chatTaskRunningProvider);

    return PopupMenuButton<String>(
      enabled: !held,
      tooltip: held
          ? context.l10n.chatTaskRunningSwitch
          : context.l10n.chatConversations,
      icon: const Icon(Icons.forum_outlined, color: Colors.white70, size: 18),
      onSelected: (value) {
        switch (value) {
          case _newValue:
            notifier.newSession();
          case _renameValue:
            showRenameChatDialog(
              context,
              notifier,
              state.activeId,
              activeTitle,
            );
          case _moveValue:
            showMoveChatDialog(
              context,
              ref,
              fromProject: project,
              sessionId: state.activeId,
              title: activeTitle,
              lockScope: lockScope,
            );
          case _deleteValue:
            showDeleteChatDialog(
              context,
              notifier,
              state.activeId,
              activeTitle,
            );
          default:
            notifier.select(value);
        }
      },
      itemBuilder: (context) => [
        // byRecent, non la lista grezza: stesso ordine della sidebar.
        for (final s in state.byRecent)
          CheckedPopupMenuItem<String>(
            value: s.id,
            checked: s.id == state.activeId,
            child: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        const PopupMenuDivider(),
        // Plain Rows, not ListTiles: a ListTile inside a PopupMenuItem grabs
        // the hit test and the item's onSelected never fires.
        PopupMenuItem<String>(
          value: _newValue,
          child: Row(
            children: [
              Icon(Icons.add, size: 18),
              SizedBox(width: 10),
              Text(context.l10n.chatNewChat),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: _renameValue,
          child: Row(
            children: [
              Icon(Icons.edit_outlined, size: 18),
              SizedBox(width: 10),
              Text(context.l10n.chatRenameMenu),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: _moveValue,
          child: Row(
            children: [
              Icon(Icons.drive_file_move_outline, size: 18),
              SizedBox(width: 10),
              Text(context.l10n.chatMoveMenu),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: _deleteValue,
          child: Row(
            children: [
              Icon(Icons.delete_outline, size: 18),
              SizedBox(width: 10),
              Text(context.l10n.chatDeleteChat),
            ],
          ),
        ),
      ],
    );
  }
}

/// Rinomina una conversazione. Condiviso dal menu e dalla barra laterale.
void showRenameChatDialog(
  BuildContext context,
  ChatSessionsController notifier,
  String sessionId,
  String currentTitle,
) {
  final controller = TextEditingController(text: currentTitle);
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.chatRenameTitle),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(hintText: context.l10n.chatTitleHint),
        onSubmitted: (_) {
          notifier.rename(sessionId, controller.text);
          Navigator.of(context).pop();
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        TextButton(
          onPressed: () {
            notifier.rename(sessionId, controller.text);
            Navigator.of(context).pop();
          },
          child: Text(context.l10n.commonSave),
        ),
      ],
    ),
  );
}

/// Elimina una conversazione, dopo averlo chiesto.
void showDeleteChatDialog(
  BuildContext context,
  ChatSessionsController notifier,
  String sessionId,
  String title,
) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.chatDeleteChat),
      content: Text(context.l10n.chatDeleteBody(title)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        TextButton(
          onPressed: () {
            notifier.deleteSession(sessionId);
            Navigator.of(context).pop();
          },
          child: Text(context.l10n.commonDelete),
        ),
      ],
    ),
  );
}

/// Sposta una conversazione in un altro perimetro: la chat libera o un
/// progetto. Condiviso dal menu e dalla barra laterale.
///
/// Fuori da una pagina progetto la chat segue la conversazione nel nuovo
/// perimetro; dentro ([lockScope]) la pagina resta sul suo progetto e lo
/// dice uno snackbar.
Future<void> showMoveChatDialog(
  BuildContext context,
  WidgetRef ref, {
  required String? fromProject,
  required String sessionId,
  required String title,
  bool lockScope = false,
}) async {
  final projects = ref.read(workspaceProjectsProvider).valueOrNull ?? const [];
  final destinations = <(String?, String)>[
    if (fromProject != null) (null, context.l10n.chatFreeChat),
    for (final p in projects)
      if (p.path != fromProject) (p.path, p.title),
  ];
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l10n = context.l10n;
  final picked = await showDialog<(String?, String)>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(context.l10n.chatMoveTitle(title)),
      children: [
        for (final d in destinations)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(d),
            child: Row(
              children: [
                Icon(
                  d.$1 == null ? Icons.forum_outlined : Icons.folder_open,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text(d.$2),
              ],
            ),
          ),
        if (destinations.isEmpty)
          Padding(
            padding: EdgeInsets.all(16),
            child: Text(context.l10n.chatNoOtherPlace),
          ),
      ],
    ),
  );
  if (picked == null) return;
  final (toProject, label) = picked;
  await moveChatSession(
    from: ref.read(chatSessionsProvider(fromProject).notifier),
    to: ref.read(chatSessionsProvider(toProject).notifier),
    sessionId: sessionId,
    fromProject: fromProject,
    toProject: toProject,
    resolveDir: ref.read(chatSessionsDirProvider),
  );
  if (!lockScope) chooseChatScope(ref, toProject);
  messenger?.showSnackBar(SnackBar(content: Text(l10n.chatMovedTo(label))));
}
