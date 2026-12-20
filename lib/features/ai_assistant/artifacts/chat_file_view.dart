import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart' show Neon;
import '../widgets/chat/markdown_text.dart';
import 'artifact_scope.dart';
import 'chat_file_io.dart';
import 'chat_file_row.dart' show fileIconOf;
import '../../../core/widgets/code_editor/code_editor.dart';
import 'doc_editor.dart';

/// Un file vero aperto nel pannello della chat: si legge colorato (un
/// Markdown anche disegnato), «Modifica» lo rende un campo di testo, e
/// «Salva» (o Ctrl+S) lo riscrive sul disco. Solo su un clic della
/// persona: niente si salva da solo.
///
/// Se nel frattempo il file è cambiato sul disco (l'agente, un editor),
/// «Salva» non scrive sopra: lo dice e chiede «Sovrascrivi».
class ChatFileView extends StatefulWidget {
  final String path;
  final VoidCallback? onClose;

  const ChatFileView({super.key, required this.path, this.onClose});

  @override
  State<ChatFileView> createState() => _ChatFileViewState();
}

enum _Notice { none, saved, changedOnDisk, refused, failed }

class _ChatFileViewState extends State<ChatFileView> {
  ChatFileLoad? _load;
  final _text = CodeEditorController();
  bool _editing = false;
  bool _copied = false;
  bool _confirmClose = false;
  _Notice _notice = _Notice.none;
  String? _failure;

  ArtifactController? _scope;

  String get _key => ArtifactController.fileKey(widget.path);
  ChatFileText? get _file => switch (_load) {
    final ChatFileText f => f,
    _ => null,
  };
  bool get _dirty => _file != null && _text.text != _file!.text;
  bool get _markdown => languageOfPath(widget.path) == 'md';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = ArtifactScope.maybeOf(context);
    if (_load == null) _read(rebuild: false);
  }

  @override
  void didUpdateWidget(ChatFileView old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      _editing = false;
      _confirmClose = false;
      _notice = _Notice.none;
      _read();
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _read({bool rebuild = true}) {
    final load = loadChatFile(widget.path);
    _text.language = languageOfPath(widget.path);
    final draft = _scope?.draft(_key);
    _load = load;
    if (load is ChatFileText) {
      _text.load(draft ?? load.text);
      // Una bozza lasciata a metà riapre il file in modifica.
      _editing = draft != null;
    }
    if (rebuild) setState(() {});
  }

  void _changed(String text) {
    final original = _file?.text;
    _scope?.setDraft(_key, text == original ? null : text);
    if (_notice != _Notice.none) _notice = _Notice.none;
    setState(() {});
  }

  void _save({bool overwrite = false}) {
    final file = _file;
    if (file == null || !_dirty) return;
    final result = saveChatFile(
      widget.path,
      _text.text,
      readAt: file.modified,
      overwrite: overwrite,
    );
    setState(() {
      switch (result.outcome) {
        case ChatFileSaveOutcome.saved:
          _load = ChatFileText(
            path: file.path,
            text: _text.text,
            modified: result.modified ?? DateTime.now(),
            bytes: _text.text.length,
          );
          _scope?.setDraft(_key, null);
          _notice = _Notice.saved;
          if (_confirmClose) {
            _confirmClose = false;
            widget.onClose?.call();
          }
        case ChatFileSaveOutcome.changedOnDisk:
          _notice = _Notice.changedOnDisk;
        case ChatFileSaveOutcome.refused:
          _notice = _Notice.refused;
        case ChatFileSaveOutcome.failed:
          _notice = _Notice.failed;
          _failure = result.detail;
      }
    });
  }

  void _discard() {
    _scope?.setDraft(_key, null);
    setState(() {
      _text.load(_file?.text ?? '');
      _editing = false;
      _notice = _Notice.none;
    });
  }

  void _close() {
    if (_dirty) {
      setState(() => _confirmClose = true);
      return;
    }
    widget.onClose?.call();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _text.text));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final folder = p
        .dirname(widget.path)
        .replaceFirst(RegExp(r'^/home/[^/]+'), '~');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
          child: Row(
            children: [
              Icon(fileIconOf(widget.path), size: 18, color: Neon.periwinkle),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            p.basename(widget.path),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (_dirty) UnsavedDot(tooltip: l10n.chatFileUnsaved),
                      ],
                    ),
                    Text(
                      _file == null
                          ? folder
                          : '$folder · ${humanBytes(_file!.bytes)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  key: const ValueKey('chatfile.close'),
                  tooltip: l10n.artifactClose,
                  onPressed: _close,
                  icon: const Icon(AppIcons.close, size: 18),
                  color: Colors.white70,
                ),
            ],
          ),
        ),
        if (_file != null) _toolbar(context),
        if (_confirmClose) _closeBar(context),
        if (_noticeText(context) case final text?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    text,
                    key: const ValueKey('chatfile.notice'),
                    style: TextStyle(
                      color: _notice == _Notice.saved ? Neon.lilac : Neon.peach,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                if (_notice == _Notice.changedOnDisk)
                  docAction(
                    key: 'chatfile.overwrite',
                    icon: AppIcons.save,
                    label: l10n.chatFileOverwrite,
                    onPressed: () => _save(overwrite: true),
                  ),
              ],
            ),
          ),
        Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
        Expanded(child: _body(context)),
      ],
    );
  }

  Widget _toolbar(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          docAction(
            key: 'chatfile.mode',
            icon: _editing ? AppIcons.read : AppIcons.edit,
            label: _editing ? l10n.chatFileRead : l10n.chatFileEdit,
            onPressed: () => setState(() => _editing = !_editing),
          ),
          docAction(
            key: 'chatfile.save',
            icon: AppIcons.save,
            label: l10n.chatFileSave,
            strong: _dirty,
            onPressed: _dirty ? _save : null,
          ),
          if (_dirty)
            docAction(
              key: 'chatfile.discard',
              icon: AppIcons.undo,
              label: l10n.chatFileDiscard,
              onPressed: _discard,
            ),
          docAction(
            key: 'chatfile.copy',
            icon: _copied ? AppIcons.check : AppIcons.copy,
            label: _copied ? l10n.artifactCopied : l10n.artifactCopy,
            onPressed: _copy,
          ),
        ],
      ),
    );
  }

  Widget _closeBar(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      key: const ValueKey('chatfile.confirmClose'),
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: Neon.orange.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Neon.orange.withValues(alpha: 0.45)),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            l10n.chatFileCloseUnsaved,
            style: const TextStyle(color: Neon.peach, fontSize: 13),
          ),
          docAction(
            key: 'chatfile.closeSave',
            icon: AppIcons.save,
            label: l10n.chatFileSave,
            strong: true,
            onPressed: _save,
          ),
          docAction(
            key: 'chatfile.closeDiscard',
            icon: AppIcons.undo,
            label: l10n.chatFileDiscard,
            onPressed: () {
              _discard();
              widget.onClose?.call();
            },
          ),
          docAction(
            key: 'chatfile.closeCancel',
            icon: AppIcons.edit,
            label: l10n.commonCancel,
            onPressed: () => setState(() => _confirmClose = false),
          ),
        ],
      ),
    );
  }

  String? _noticeText(BuildContext context) {
    final l10n = context.l10n;
    return switch (_notice) {
      _Notice.none => null,
      _Notice.saved => l10n.chatFileSaved,
      _Notice.changedOnDisk => l10n.chatFileChangedOnDisk,
      _Notice.refused => l10n.chatFileRefused,
      _Notice.failed => l10n.artifactSaveFailed(_failure ?? ''),
    };
  }

  Widget _body(BuildContext context) {
    final load = _load;
    if (load == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (load is ChatFileUnavailable) {
      final l10n = context.l10n;
      final text = switch (load.problem) {
        ChatFileProblem.missing => l10n.chatFileMissing(widget.path),
        ChatFileProblem.refused => l10n.chatFileRefused,
        ChatFileProblem.tooBig => l10n.chatFileTooBig(
          humanBytes(load.bytes ?? 0),
        ),
        ChatFileProblem.binary => l10n.chatFileBinary,
        ChatFileProblem.unreadable => l10n.chatFileUnreadable(
          load.detail ?? '',
        ),
      };
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
          text,
          key: const ValueKey('chatfile.unavailable'),
          style: TextStyle(color: Colors.white.withValues(alpha: 0.75)),
        ),
      );
    }
    if (_markdown && !_editing) {
      return SingleChildScrollView(
        key: ValueKey('chatfile.body.${widget.path}'),
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
        child: MarkdownText(_text.text, artifacts: false),
      );
    }
    // Lo stesso editor da IDE della pagina del progetto: in sola lettura
    // finché non si sceglie «Modifica».
    return CodeEditor(
      key: ValueKey('chatfile.body.${widget.path}'),
      controller: _text,
      readOnly: !_editing,
      autofocus: _editing,
      onChanged: _changed,
      onSave: _save,
    );
  }
}
