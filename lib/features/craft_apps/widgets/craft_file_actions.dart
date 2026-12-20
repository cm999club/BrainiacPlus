import 'dart:async' show unawaited;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kPrimaryMouseButton;
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/file_transfer.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il menu «⋮» di una riga-file: copia il percorso, copia il file negli
/// appunti (solo dove c'è il runner Linux) e rivela la cartella.
class CraftFileMenu extends StatelessWidget {
  const CraftFileMenu({super.key, required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<_FileAction>(
      key: ValueKey('craft.file.menu.$path'),
      tooltip: context.l10n.cafFileActions,
      icon: const Icon(Icons.more_vert, size: 18, color: Colors.white70),
      onSelected: (action) => _run(context, action),
      itemBuilder: (_) => [
        PopupMenuItem(
          key: ValueKey('craft.file.copyPath'),
          value: _FileAction.copyPath,
          child: Text(context.l10n.cafCopyPath),
        ),
        if (FileTransfer.nativeHere)
          PopupMenuItem(
            key: ValueKey('craft.file.copyFile'),
            value: _FileAction.copyFile,
            child: Text(context.l10n.cafCopyFile),
          ),
        PopupMenuItem(
          key: ValueKey('craft.file.reveal'),
          value: _FileAction.reveal,
          child: Text(context.l10n.cafOpenFolder),
        ),
      ],
    );
  }

  Future<void> _run(BuildContext context, _FileAction action) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.l10n;
    switch (action) {
      case _FileAction.copyPath:
        final ok = await FileTransfer.copyPath(path);
        messenger?.showSnackBar(
          SnackBar(content: Text(ok ? t.cafPathCopied : t.cafPathCopyFailed)),
        );
      case _FileAction.copyFile:
        final ok = await FileTransfer.copyFiles([path]);
        messenger?.showSnackBar(
          SnackBar(content: Text(ok ? t.cafFileCopied : t.cafFileCopyFailed)),
        );
      case _FileAction.reveal:
        final ok = await FileTransfer.revealFolder(path);
        messenger?.showSnackBar(
          SnackBar(
            content: Text(ok ? t.cafFolderOpened : t.cafFolderOpenFailed),
          ),
        );
    }
  }
}

enum _FileAction { copyPath, copyFile, reveal }

/// Rende trascinabile [child] verso un'altra app. Il gesto parte quando il
/// mouse si sposta oltre una piccola soglia con il tasto premuto; sul runner
/// Linux lo avvia il canale nativo, altrove non fa nulla.
class CraftFileDraggable extends StatefulWidget {
  const CraftFileDraggable({
    super.key,
    required this.path,
    required this.child,
  });

  final String path;
  final Widget child;

  /// Quanto il mouse deve spostarsi, in pixel logici, prima del trascinamento.
  static const double slop = 6;

  @override
  State<CraftFileDraggable> createState() => _CraftFileDraggableState();
}

class _CraftFileDraggableState extends State<CraftFileDraggable> {
  Offset? _down;
  bool _started = false;

  @override
  Widget build(BuildContext context) {
    if (!FileTransfer.nativeHere) return widget.child;
    return Listener(
      onPointerDown: (e) {
        // Solo il tasto principale: un clic destro non è un trascinamento.
        if (e.kind == PointerDeviceKind.mouse &&
            (e.buttons & kPrimaryMouseButton) == 0) {
          return;
        }
        _down = e.position;
        _started = false;
      },
      onPointerMove: (e) {
        final down = _down;
        if (down == null || _started) return;
        if ((e.position - down).distance < CraftFileDraggable.slop) return;
        _started = true;
        unawaited(FileTransfer.startDrag(widget.path));
      },
      onPointerUp: (_) => _down = null,
      onPointerCancel: (_) => _down = null,
      child: widget.child,
    );
  }
}
