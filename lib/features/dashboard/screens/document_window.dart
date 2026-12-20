import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/platform/window_bus.dart';
import '../../../core/widgets/code_editor/code_editor.dart';
import '../../ai_assistant/artifacts/chat_file_io.dart'
    show ChatFileText, loadChatFile, languageOfPath;
import '../controllers/window_bus_provider.dart' show WindowActions;
import '../widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The app shown in a detached document window — a real, free OS window (not an
/// in-app overlay). It runs in its own Flutter engine/isolate, so it shares no
/// state with the main app: it simply opens the file at its path, lets the user
/// edit it, and saves back to disk. That self-containment is exactly what a
/// document editor needs, and it lets each open document live in its own
/// window the user can move anywhere on the Linux desktop.
class DocumentWindowApp extends StatelessWidget {
  final String path;
  final String title;

  /// The project page this document was detached from. When set, the
  /// window offers «Fissa al progetto» to go back there.
  final String? project;

  const DocumentWindowApp({
    super.key,
    required this.path,
    required this.title,
    this.project,
  });

  /// Builds from the JSON argument handed to the sub-window by the launcher.
  factory DocumentWindowApp.fromArgument(String argument) {
    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(argument);
      data = decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      data = const {};
    }
    final path = data['path']?.toString() ?? '';
    final title = data['title']?.toString().isNotEmpty == true
        ? data['title'].toString()
        : (path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? 'Document');
    final project = data['project']?.toString();
    return DocumentWindowApp(
      path: path,
      title: title,
      project: (project?.isEmpty ?? true) ? null : project,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: title,
      theme: ThemeData.dark(
        useMaterial3: true,
      ).copyWith(scaffoldBackgroundColor: HudTheme.background),
      home: _DocumentEditor(path: path, title: title, project: project),
    );
  }
}

class _DocumentEditor extends StatefulWidget {
  final String path;
  final String title;
  final String? project;
  const _DocumentEditor({
    required this.path,
    required this.title,
    this.project,
  });

  @override
  State<_DocumentEditor> createState() => _DocumentEditorState();
}

class _DocumentEditorState extends State<_DocumentEditor> {
  final _controller = CodeEditorController();
  bool _unreadable = false;
  bool _dirty = false;

  PanelWindowBus? _bus;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.project != null) {
      _bus = PanelWindowBus(panelId: 'document');
      _bus!.join().ignore();
    }
  }

  @override
  void dispose() {
    _bus?.leave().ignore();
    _controller.dispose();
    super.dispose();
  }

  /// Back into the project page: unsaved edits are saved first, so the
  /// inline editor opens what you were looking at.
  Future<void> _dock() async {
    if (_dirty && !_unreadable) _save();
    await _bus?.send(WindowActions.dockDocument, {
      'project': widget.project,
      'path': widget.path,
    });
  }

  void _load() {
    _controller.language = languageOfPath(widget.path);
    switch (loadChatFile(widget.path)) {
      case ChatFileText(:final text):
        _controller.load(text);
        _unreadable = false;
      case _:
        _unreadable = true;
    }
    if (mounted) setState(() {});
  }

  void _save() {
    try {
      File(widget.path).writeAsStringSync(_controller.text);
      setState(() => _dirty = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.dwSaved(widget.title))),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.dwSaveFailed('$e'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _titleBar(),
          Expanded(
            child: _unreadable
                ? Center(
                    child: Text(
                      context.l10n.dwCannotOpen,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                      ),
                    ),
                  )
                : Container(
                    margin: const EdgeInsets.all(12),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: HudTheme.accent.withValues(alpha: 0.12),
                      ),
                    ),
                    child: CodeEditor(
                      controller: _controller,
                      autofocus: true,
                      onChanged: (_) {
                        if (!_dirty) setState(() => _dirty = true);
                      },
                      onSave: () {
                        if (_dirty && !_unreadable) _save();
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _titleBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.9),
        border: Border(
          bottom: BorderSide(color: HudTheme.accent.withValues(alpha: 0.2)),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.description_outlined, color: HudTheme.ok, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  widget.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: HudTheme.accent,
                    fontFamily: 'monospace',
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
          if (_dirty)
            Container(
              margin: const EdgeInsets.only(right: 10),
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: HudTheme.amber,
                shape: BoxShape.circle,
              ),
            ),
          if (widget.project != null) ...[
            TextButton.icon(
              onPressed: _dock,
              icon: const Icon(Icons.push_pin_outlined, size: 16),
              label: Text(context.l10n.dwDock),
              style: TextButton.styleFrom(foregroundColor: Colors.white),
            ),
            const SizedBox(width: 8),
          ],
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _dirty ? HudTheme.accent : Colors.white24,
              foregroundColor: HudTheme.background,
            ),
            onPressed: (_dirty && !_unreadable) ? _save : null,
            icon: const Icon(Icons.save_outlined, size: 16),
            label: Text(context.l10n.commonSave),
          ),
        ],
      ),
    );
  }
}
