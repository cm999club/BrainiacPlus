import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../dashboard/controllers/projects_provider.dart';
import '../../../dashboard/providers/project_title_provider.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../controllers/ai_chat_controller.dart';
import '../../controllers/chat_scope.dart';

/// Where the chat is working, said in words and changed on purpose.
///
/// Replaces the «Lavoro in: rete7 ✕» banner, whose ✕ silently moved the
/// tools to the sandbox AND swapped the visible conversation for the
/// global one. Here the label always says the scope — «Chat libera» or the
/// project — with what it means, and the menu changes it explicitly.
/// [locked] inside a project page: that page is the project.
class ChatScopeSelector extends ConsumerWidget {
  final bool locked;

  const ChatScopeSelector({super.key, this.locked = false});

  static String nameOf(String path) =>
      path.split('/').where((s) => s.isNotEmpty).last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = ref.watch(activeProjectProvider);
    final free = path == null;
    final label = free
        ? context.l10n.chatFreeChat
        : ref.watch(projectTitleProvider(path));
    final meaning = free
        ? context.l10n.scopeFreeMeaning
        : context.l10n.scopeProjectMeaning;

    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: HudTheme.indigo.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HudTheme.indigo.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            free ? Icons.forum_outlined : Icons.folder_open_rounded,
            size: 15,
            color: Colors.white,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            locked ? Icons.lock_outline : Icons.expand_more_rounded,
            size: 15,
            color: Colors.white.withValues(alpha: 0.7),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Row(
        children: [
          if (locked)
            Tooltip(message: context.l10n.scopeLocked(label), child: chip)
          else
            PopupMenuButton<String>(
              tooltip: context.l10n.scopeWhere,
              onSelected: (v) => chooseChatScope(ref, v.isEmpty ? null : v),
              itemBuilder: (context) {
                final projects =
                    ref.read(workspaceProjectsProvider).valueOrNull ?? const [];
                return [
                  CheckedPopupMenuItem(
                    value: '',
                    checked: free,
                    child: Text(context.l10n.chatFreeChat),
                  ),
                  if (projects.isNotEmpty) const PopupMenuDivider(),
                  for (final p in projects)
                    CheckedPopupMenuItem(
                      value: p.path,
                      checked: p.path == path,
                      child: Text(p.title),
                    ),
                ];
              },
              child: chip,
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              meaning,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 11.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
