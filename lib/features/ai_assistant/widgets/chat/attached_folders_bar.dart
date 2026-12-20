import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/services/bookkeeping_io.dart' show appHomeDir;
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../dashboard/controllers/projects_provider.dart';
import '../../controllers/ai_chat_controller.dart' show activeProjectProvider;
import '../../controllers/chat_sessions_controller.dart';
import '../../services/attached_roots.dart';

/// Quante cartelle una conversazione può allegare: ognuna allunga il
/// prompt e allarga quello che il modello può leggere.
const kMaxAttachedFolders = 8;

/// Allega [path] alla conversazione attiva, se si può: altrimenti dice
/// perché, in una riga in basso. Vero se allegata (o già c'era).
Future<bool> attachFolderToChat(
  BuildContext context,
  WidgetRef ref,
  String path,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l10n = context.l10n;
  void say(String text) =>
      messenger?.showSnackBar(SnackBar(content: Text(text)));

  final project = ref.read(activeProjectProvider);
  final norm = p.normalize(path);
  if (project != null && p.equals(p.normalize(project), norm)) {
    say(l10n.chatFolderIsProject);
    return false;
  }
  final home = appHomeDir();
  if (home == null) return false;
  if (attachRootRefusal(norm, home: home) case final why?) {
    say(l10n.chatFolderRefused(why));
    return false;
  }
  final notifier = ref.read(chatSessionsProvider(project).notifier);
  final state = ref.read(chatSessionsProvider(project));
  final current = [
    for (final s in state.sessions)
      if (s.id == state.activeId) ...s.attachedFolders,
  ];
  if (current.any((c) => p.equals(c, norm))) return true;
  if (current.length >= kMaxAttachedFolders) {
    say(l10n.chatFolderLimit(kMaxAttachedFolders));
    return false;
  }
  await notifier.setAttachedFolders(state.activeId, [...current, norm]);
  return true;
}

/// Toglie [path] dalla conversazione attiva.
Future<void> detachFolderFromChat(WidgetRef ref, String path) async {
  final project = ref.read(activeProjectProvider);
  final state = ref.read(chatSessionsProvider(project));
  final current = [
    for (final s in state.sessions)
      if (s.id == state.activeId) ...s.attachedFolders,
  ];
  await ref.read(chatSessionsProvider(project).notifier).setAttachedFolders(
    state.activeId,
    [
      for (final c in current)
        if (c != path) c,
    ],
  );
}

/// Accende o spegne la scrittura dell'agente in [root]. Accendere chiede
/// conferma (dice dove e cosa resta fuori); spegnere no.
Future<void> toggleFolderWritable(
  BuildContext context,
  WidgetRef ref,
  AttachedRoot root,
) async {
  final project = ref.read(activeProjectProvider);
  final state = ref.read(chatSessionsProvider(project));
  final notifier = ref.read(chatSessionsProvider(project).notifier);
  if (root.writable) {
    await notifier.setFolderWritable(
      state.activeId,
      root.path,
      writable: false,
    );
    return;
  }
  final l10n = context.l10n;
  final ok = await roomConfirm(
    context,
    title: l10n.chatFolderWriteTitle(root.alias),
    body: l10n.chatFolderWriteBody(root.path),
    icon: Icons.edit_outlined,
    keepKey: const ValueKey('chat.attachedFolder.write.keep'),
    keepLabel: l10n.chatAttachCancel,
    dialogKey: const ValueKey('chat.attachedFolder.write'),
    go: RoomAction(
      key: const ValueKey('chat.attachedFolder.write.go'),
      label: l10n.chatFolderWriteGo,
      icon: Icons.edit_outlined,
      onPressed: () {},
    ),
  );
  if (!ok) return;
  await notifier.setFolderWritable(state.activeId, root.path, writable: true);
}

/// «Cartella del PC»: il selettore di sistema.
Future<void> pickFolderForChat(BuildContext context, WidgetRef ref) async {
  final dir = await FilePicker.platform.getDirectoryPath(
    dialogTitle: context.l10n.chatAttachFolder,
  );
  if (dir == null || !context.mounted) return;
  await attachFolderToChat(context, ref, dir);
}

/// «Un altro progetto»: i progetti della plancia, salvo quello della chat
/// e quelli già allegati.
Future<void> pickProjectForChat(BuildContext context, WidgetRef ref) async {
  final picked = await showRoomDialog<String>(
    context,
    builder: (context) => const _ProjectPickerDialog(),
  );
  if (picked == null || !context.mounted) return;
  await attachFolderToChat(context, ref, picked);
}

class _ProjectPickerDialog extends ConsumerWidget {
  const _ProjectPickerDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(activeProjectProvider);
    final attached = {
      for (final r in ref.watch(activeChatAttachedRootsProvider)) r.path,
    };
    final projects = ref.watch(workspaceProjectsProvider);
    final list = (projects.valueOrNull ?? const [])
        .where(
          (w) =>
              (current == null ||
                  !p.equals(p.normalize(w.path), p.normalize(current))) &&
              !attached.contains(p.normalize(w.path)),
        )
        .toList();
    return RoomDialog(
      title: l10n.chatAttachProject,
      subtitle: l10n.chatAttachedReadOnlyHint,
      icon: Icons.folder_copy_outlined,
      size: RoomDialogSize.regular,
      maxHeight: 520,
      cancel: RoomAction(
        key: const ValueKey('chat.attachProject.cancel'),
        label: l10n.chatAttachCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      body: [
        if (projects.isLoading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(l10n.chatAttachNoProjects),
          )
        else
          for (final w in list)
            ListTile(
              key: ValueKey('chat.attachProject.${w.path}'),
              dense: true,
              leading: const Icon(Icons.folder_outlined, size: 18),
              title: Text(w.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                w.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
              onTap: () => Navigator.of(context).pop(w.path),
            ),
      ],
    );
  }
}

/// La riga sopra il composer con le cartelle allegate alla conversazione:
/// `@nome` con la cartella vera nel suggerimento e ✕ per toglierla. Niente
/// riga senza cartelle.
class AttachedFoldersBar extends ConsumerWidget {
  const AttachedFoldersBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roots = ref.watch(activeChatAttachedRootsProvider);
    if (roots.isEmpty) return const SizedBox.shrink();
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Tooltip(
            message: l10n.chatAttachedReadOnlyHint,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.visibility_outlined,
                  size: 13,
                  color: Colors.white60,
                ),
                const SizedBox(width: 4),
                Text(
                  l10n.chatAttachedReadOnly,
                  style: const TextStyle(color: Colors.white60, fontSize: 11.5),
                ),
              ],
            ),
          ),
          for (final r in roots) _FolderChip(root: r),
        ],
      ),
    );
  }
}

class _FolderChip extends ConsumerWidget {
  final AttachedRoot root;
  const _FolderChip({required this.root});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final color = root.writable ? HudTheme.accentGlow : HudTheme.violetSoft;
    return Tooltip(
      message: root.writable
          ? '${root.path} · ${l10n.chatFolderWritable}'
          : root.path,
      child: Container(
        key: ValueKey('chat.attachedFolder.${root.path}'),
        padding: const EdgeInsets.only(left: 8, right: 4, top: 3, bottom: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: root.writable ? 0.16 : 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.4)),
          boxShadow: root.writable
              ? [BoxShadow(color: color.withValues(alpha: 0.18), blurRadius: 8)]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              root.writable
                  ? Icons.drive_file_rename_outline
                  : Icons.folder_outlined,
              size: 13,
              color: color,
            ),
            const SizedBox(width: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(
                '@${root.alias}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.9),
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(width: 2),
            IconButton(
              key: ValueKey('chat.attachedFolder.write.${root.path}'),
              tooltip: root.writable
                  ? l10n.chatFolderWriteOff
                  : l10n.chatFolderWriteOn,
              iconSize: 13,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              padding: EdgeInsets.zero,
              isSelected: root.writable,
              icon: Icon(
                root.writable ? Icons.edit : Icons.edit_outlined,
                color: root.writable ? color : Colors.white54,
              ),
              onPressed: () => toggleFolderWritable(context, ref, root),
            ),
            IconButton(
              tooltip: l10n.chatDetachFolder,
              iconSize: 13,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.close, color: Colors.white70),
              onPressed: () => detachFolderFromChat(ref, root.path),
            ),
          ],
        ),
      ),
    );
  }
}
