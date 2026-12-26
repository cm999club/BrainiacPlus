import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/graph/source_changes_provider.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../ai_assistant/controllers/ai_chat_controller.dart';
import '../providers/project_title_provider.dart';
import 'hud/projects_panel.dart' show rescanProjects;

/// Whether the project at [path] can take another name: only one with a
/// manifest has a place to keep it.
bool canRenameProject(String path) => ProjectManifest.load(path) != null;

/// «Cambia nome»: asks for the project's new name and keeps it in its
/// manifest. The folder stays where it is, so nothing that points to it
/// breaks. Answers whether the name changed.
Future<bool> renameProject(
  BuildContext context,
  WidgetRef ref,
  String path,
) async {
  final said = await showRoomDialog<String>(
    context,
    builder: (_) => _RenameDialog(path: path),
  );
  final title = ProjectManifest.cleanTitle(said);
  final manifest = ProjectManifest.load(path);
  if (title == null || manifest == null || title == projectTitleOf(path)) {
    return false;
  }
  manifest.copyWith(title: title).save(path);
  final saved = ProjectManifest.load(path)?.title == title;
  if (!context.mounted) return saved;
  if (!saved) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(context.l10n.prnFailed)));
    return false;
  }
  ref.invalidate(projectTitleProvider(path));
  if (ref.read(activeProjectProvider) == path) {
    ref.read(aiChatControllerProvider.notifier).refreshGreeting();
  }
  // The page of the project reads its manifest again.
  ref.read(sourceChangesProvider).wroteFile(ProjectManifest.fileFor(path).path);
  rescanProjects(ref);
  return true;
}

class _RenameDialog extends StatefulWidget {
  final String path;
  const _RenameDialog({required this.path});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: projectTitleOf(widget.path));

  @override
  void initState() {
    super.initState();
    _name.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _name.text.length,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (ProjectManifest.cleanTitle(_name.text) == null) return;
    Navigator.of(context).pop(_name.text);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return ValueListenableBuilder(
      valueListenable: _name,
      builder: (context, _, _) => RoomDialog(
        key: const ValueKey('project.rename'),
        icon: AppIcons.edit,
        title: t.prnTitle,
        body: [
          TextField(
            key: const ValueKey('project.rename.name'),
            controller: _name,
            autofocus: true,
            maxLength: ProjectManifest.maxTitle,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            decoration: InputDecoration(
              labelText: t.prnName,
              counterText: '',
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 10),
          Text(
            t.prnFolderStays(folderNameOf(widget.path)),
            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
          ),
        ],
        cancel: RoomAction(
          key: const ValueKey('project.rename.cancel'),
          label: t.commonCancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        primary: RoomAction(
          key: const ValueKey('project.rename.save'),
          label: t.commonSave,
          tone: RoomActionTone.primary,
          onPressed: ProjectManifest.cleanTitle(_name.text) == null
              ? null
              : _save,
        ),
      ),
    );
  }
}
