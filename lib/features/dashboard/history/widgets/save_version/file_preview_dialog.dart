/// A click on a file of «Salva versione»: the document as it is now and
/// what changed in it, each with its search, and the next file one button
/// away (asked by the user on 2026-12-27).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../../core/git_history/diff_model.dart';
import '../../../../../core/git_history/history_reader.dart';
import '../../../../../core/git_history/save_selection.dart';
import '../../../../../core/l10n/l10n.dart';
import '../../../../../core/platform/primary_shortcut.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/code_editor/code_editor.dart';
import '../../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../ai_assistant/artifacts/chat_file_io.dart';
import '../../../../ai_assistant/artifacts/chat_file_row.dart' show fileIconOf;
import '../../../../ai_assistant/widgets/chat/markdown_text.dart';
import '../../history_providers.dart';
import '../history_style.dart';
import 'change_list_view.dart';
import 'diff_pane.dart';

/// Opens the preview on [files]\[[index]\]. [isIn] and [onPut] are the tick
/// of the list behind, moved from here too.
Future<void> showFilePreview(
  BuildContext context, {
  required String projectPath,
  required List<WorkingChange> files,
  required int index,
  required Map<String, FileStat> stats,
  required bool Function(WorkingChange) isIn,
  required void Function(WorkingChange change, bool inside) onPut,
}) => showRoomDialog<void>(
  context,
  builder: (_) => FilePreviewDialog(
    projectPath: projectPath,
    files: files,
    index: index,
    stats: stats,
    isIn: isIn,
    onPut: onPut,
  ),
);

enum PreviewTab { document, rendered, changes }

const _pictures = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp'};

/// The document side of a file, read once per file.
sealed class _Doc {
  const _Doc();
}

class _TextDoc extends _Doc {
  const _TextDoc({this.saved = false});

  /// From the last saved version: the file is not on the disk any more.
  final bool saved;
}

class _PictureDoc extends _Doc {
  const _PictureDoc(this.bytes);
  final Uint8List bytes;
}

class _NoDoc extends _Doc {
  const _NoDoc(this.icon, this.why);
  final IconData icon;
  final String why;
}

class FilePreviewDialog extends ConsumerStatefulWidget {
  const FilePreviewDialog({
    super.key,
    required this.projectPath,
    required this.files,
    required this.index,
    required this.stats,
    required this.isIn,
    required this.onPut,
  });

  final String projectPath;
  final List<WorkingChange> files;
  final int index;
  final Map<String, FileStat> stats;
  final bool Function(WorkingChange) isIn;
  final void Function(WorkingChange change, bool inside) onPut;

  @override
  ConsumerState<FilePreviewDialog> createState() => _FilePreviewDialogState();
}

class _FilePreviewDialogState extends ConsumerState<FilePreviewDialog> {
  final _text = CodeEditorController();
  final _editor = GlobalKey<CodeEditorState>();
  final _diffSearch = FocusNode(debugLabel: 'preview.diff.search');
  late int _i = widget.index;
  PreviewTab _tab = PreviewTab.document;
  _Doc? _doc;
  FileDiff? _diff;
  bool _diffRead = false;
  bool _copied = false;

  /// Each file read gets a number: an answer for one already left is
  /// thrown away.
  int _turn = 0;

  WorkingChange get _file => widget.files[_i];
  bool get _markdown => languageOfPath(_file.path) == 'md';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_turn == 0) unawaited(_read());
  }

  @override
  void dispose() {
    _text.dispose();
    _diffSearch.dispose();
    super.dispose();
  }

  void _go(int by) {
    final next = _i + by;
    if (next < 0 || next >= widget.files.length) return;
    setState(() {
      _i = next;
      _doc = null;
      _diff = null;
      _diffRead = false;
      _copied = false;
      if (_tab == PreviewTab.rendered && !_markdown) {
        _tab = PreviewTab.document;
      }
    });
    unawaited(_read());
  }

  Future<void> _read() async {
    final turn = ++_turn;
    final c = _file;
    final doc = await _readDoc(c, context.l10n);
    if (!mounted || turn != _turn) return;
    setState(() => _doc = doc);
    if (c.secret) {
      setState(() => _diffRead = true);
      return;
    }
    final diff = await ref
        .read(historyReaderProvider)
        .fileDiff(
          widget.projectPath,
          'HEAD',
          kWorkingTree,
          widget.stats[c.path] ?? FileStat(path: c.path, added: 0, removed: 0),
        );
    if (!mounted || turn != _turn) return;
    setState(() {
      _diff = diff;
      _diffRead = true;
    });
  }

  Future<_Doc> _readDoc(WorkingChange c, AppLocalizations l10n) async {
    // The owner may be showing the screen to someone: a key is not a
    // thing to open by a click on a list.
    if (c.secret) return _NoDoc(AppIcons.lock, l10n.saveVSecretNotShown);
    final path = p.join(widget.projectPath, c.path);
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      String to;
      try {
        to = Link(path).targetSync();
      } on FileSystemException {
        to = '?';
      }
      return _NoDoc(AppIcons.externalLink, l10n.saveVIsLink(to));
    }
    if (type == FileSystemEntityType.notFound) {
      final saved = await ref
          .read(historyReaderProvider)
          .savedText(widget.projectPath, c.path);
      if (saved == null) {
        return _NoDoc(AppIcons.delete, l10n.saveVDeletedNoText);
      }
      _load(saved, c.path);
      return const _TextDoc(saved: true);
    }
    if (_pictures.contains(p.extension(path).toLowerCase())) {
      try {
        final f = File(path);
        if (f.lengthSync() <= 32 << 20) return _PictureDoc(f.readAsBytesSync());
      } on FileSystemException {
        // Falls to the reader below, which says why.
      }
    }
    switch (loadChatFile(path)) {
      case final ChatFileText t:
        _load(t.text, c.path);
        return const _TextDoc();
      case final ChatFileUnavailable u:
        return _NoDoc(AppIcons.file, switch (u.problem) {
          ChatFileProblem.missing => l10n.chatFileMissing(c.path),
          ChatFileProblem.refused => l10n.chatFileRefused,
          ChatFileProblem.tooBig => l10n.chatFileTooBig(
            humanBytes(u.bytes ?? 0),
          ),
          ChatFileProblem.binary => l10n.saveVBinary,
          ChatFileProblem.unreadable => l10n.chatFileUnreadable(u.detail ?? ''),
        });
    }
  }

  void _load(String text, String path) {
    _text.language = languageOfPath(path);
    _text.load(text);
  }

  void _find() {
    if (_tab == PreviewTab.rendered) {
      setState(() => _tab = PreviewTab.document);
      WidgetsBinding.instance.addPostFrameCallback((_) => _find());
      return;
    }
    _tab == PreviewTab.changes
        ? _diffSearch.requestFocus()
        : _editor.currentState?.openFind();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = _file;
    final dir = p.posix.dirname(c.path);
    final (:word, color: _) = changeWords(c, l10n);
    final many = widget.files.length > 1;
    return CallbackShortcuts(
      bindings: {primaryActivator(LogicalKeyboardKey.keyF): _find},
      // The shortcut works from the start, before anything is clicked.
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: RoomDialog(
          autoFocus: false,
          closeKey: const ValueKey('hist.preview.close'),
          title: p.posix.basename(c.path),
          subtitle: [
            if (dir != '.') dir,
            word,
            if (many) l10n.saveVFileOf(_i + 1, widget.files.length),
          ].join(' · '),
          icon: fileIconOf(c.path),
          size: RoomDialogSize.gallery,
          maxHeight: 820,
          tight: true,
          top: _top(l10n),
          body: const [],
          panel: _content(l10n),
          leading: [
            if (many) ...[
              RoomAction(
                key: const ValueKey('hist.preview.prev'),
                label: l10n.saveVPrevFile,
                icon: AppIcons.chevronLeft,
                onPressed: _i == 0 ? null : () => _go(-1),
              ),
              RoomAction(
                key: const ValueKey('hist.preview.next'),
                label: l10n.saveVNextFile,
                icon: AppIcons.chevronRight,
                onPressed: _i == widget.files.length - 1 ? null : () => _go(1),
              ),
            ],
          ],
          cancel: RoomAction(
            key: const ValueKey('hist.preview.done'),
            label: l10n.saveVBackToVersion,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ),
    );
  }

  Widget _top(AppLocalizations l10n) {
    final c = _file;
    Widget tab(PreviewTab t, String label, IconData icon) => roomChoiceChip(
      key: ValueKey('hist.preview.tab.${t.name}'),
      label: label,
      selected: _tab == t,
      avatar: Icon(icon, size: 15),
      onSelected: (_) => setState(() => _tab = t),
    );
    final locked = SaveSelection.locked(c);
    final inside = widget.isIn(c);
    return Wrap(
      spacing: 14,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            tab(PreviewTab.document, l10n.saveVTabDocument, AppIcons.fileText),
            if (_markdown && _doc is _TextDoc)
              tab(
                PreviewTab.rendered,
                l10n.saveVTabRendered,
                AppIcons.visibilityOn,
              ),
            tab(PreviewTab.changes, l10n.saveVTabChanges, AppIcons.listChecks),
          ],
        ),
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            LineCounts(widget.stats[c.path]),
            // The changes have their search always in sight.
            if (_doc is _TextDoc && _tab != PreviewTab.changes)
              TextButton.icon(
                key: const ValueKey('hist.preview.search'),
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: _find,
                icon: const Icon(AppIcons.search, size: 14),
                label: Text(l10n.saveVFindInText),
              ),
            if (_doc is _TextDoc)
              TextButton.icon(
                key: const ValueKey('hist.preview.copy'),
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _text.text));
                  if (mounted) setState(() => _copied = true);
                },
                icon: Icon(_copied ? AppIcons.check : AppIcons.copy, size: 14),
                label: Text(_copied ? l10n.commonCopied : l10n.saveVCopyText),
              ),
            FilterChip(
              key: const ValueKey('hist.preview.in'),
              label: Text(
                inside ? l10n.saveVInVersion : l10n.saveVNotInVersion,
              ),
              selected: inside,
              checkmarkColor: Colors.white,
              labelStyle: const TextStyle(color: Colors.white),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onSelected: locked
                  ? null
                  : (v) {
                      widget.onPut(c, v);
                      setState(() {});
                    },
            ),
          ],
        ),
      ],
    );
  }

  Widget _content(AppLocalizations l10n) {
    if (_tab == PreviewTab.changes) return _changes(l10n);
    return switch (_doc) {
      null => _wait(),
      _NoDoc(:final icon, :final why) => _note(icon, why),
      _PictureDoc(:final bytes) => InteractiveViewer(
        maxScale: 8,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Image.memory(
              bytes,
              key: const ValueKey('hist.preview.picture'),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) =>
                  _note(AppIcons.fileImage, l10n.saveVBadPicture),
            ),
          ),
        ),
      ),
      _TextDoc(:final saved) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (saved)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: [
                  const Icon(AppIcons.info, size: 15, color: kText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.saveVDeletedShown,
                      style: const TextStyle(color: kText, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _tab == PreviewTab.rendered
                ? SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                    child: MarkdownText(_text.text, artifacts: false),
                  )
                : CodeEditor(key: _editor, controller: _text, readOnly: true),
          ),
        ],
      ),
    };
  }

  Widget _changes(AppLocalizations l10n) {
    if (!_diffRead) return _wait();
    if (_file.secret) return _note(AppIcons.lock, l10n.saveVSecretNotShown);
    final d = _diff;
    if (d == null) return _note(AppIcons.info, l10n.historyNoLinesChanged);
    if (d.binary) return _note(AppIcons.file, l10n.historyBinaryFile);
    if (d.tooBig) {
      final s = widget.stats[_file.path];
      return _note(
        AppIcons.file,
        l10n.historyFileTooBig('${(s?.added ?? 0) + (s?.removed ?? 0)}'),
      );
    }
    if (d.hunks.isEmpty) {
      return _note(AppIcons.info, l10n.historyNoLinesChanged);
    }
    return DiffPane(diff: d, searchFocus: _diffSearch);
  }

  Widget _wait() => const Center(
    child: SizedBox(
      width: 22,
      height: 22,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
  );

  Widget _note(IconData icon, String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 28, color: kTextDim),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 14,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
