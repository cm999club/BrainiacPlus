import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../services/chat_share.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Apre il dialogo «Condividi chat» (piano 2026-11-15, condivisione). [write]
/// scrive il file Markdown della chat e dà il suo percorso.
Future<void> showChatShareDialog(
  BuildContext context, {
  required String title,
  required String identifier,
  required Future<String> Function() write,
}) => showRoomDialog<void>(
  context,
  builder: (_) =>
      _ChatShareDialog(title: title, identifier: identifier, write: write),
);

class _ChatShareDialog extends StatefulWidget {
  final String title;
  final String identifier;
  final Future<String> Function() write;

  const _ChatShareDialog({
    required this.title,
    required this.identifier,
    required this.write,
  });

  @override
  State<_ChatShareDialog> createState() => _ChatShareDialogState();
}

class _ChatShareDialogState extends State<_ChatShareDialog> {
  String? _path;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _writeFile();
  }

  Future<void> _writeFile() async {
    try {
      final path = await widget.write();
      if (mounted) setState(() => _path = path);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Il prompt per l'altro assistente. Lo dà solo a file scritto: senza
  /// percorso punterebbe a niente.
  String get _prompt =>
      ChatShare.prompt(filePath: _path ?? '', identifier: widget.identifier);

  void _copy(String text) => Clipboard.setData(ClipboardData(text: text));

  @override
  Widget build(BuildContext context) {
    final close = RoomAction(
      key: const ValueKey('chatShare.close'),
      label: context.l10n.commonClose,
      onPressed: () => Navigator.of(context).pop(),
      tone: RoomActionTone.plain,
    );
    return RoomDialog(
      title: context.l10n.shareTitle(widget.title),
      subtitle: context.l10n.shareIntro,
      size: RoomDialogSize.regular,
      cancel: close,
      body: [
        _label(context.l10n.shareId),
        Text(
          widget.identifier,
          style: const TextStyle(color: Colors.white, fontSize: 13),
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          key: const ValueKey('chatShare.copyId'),
          onPressed: () => _copy(widget.identifier),
          icon: const Icon(Icons.copy, size: 16),
          label: Text(context.l10n.shareCopyId),
        ),
        const SizedBox(height: 16),
        _label(context.l10n.shareFile),
        if (_error != null)
          Text(
            context.l10n.shareWriteFailed('$_error'),
            style: const TextStyle(color: HudTheme.danger, fontSize: 13),
          )
        else if (_path == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(minHeight: 2),
          )
        else ...[
          Text(
            _path!,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            key: const ValueKey('chatShare.copyPath'),
            onPressed: () => _copy(_path!),
            icon: const Icon(Icons.copy, size: 16),
            label: Text(context.l10n.shareCopyPath),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('chatShare.copyPrompt'),
            onPressed: () => _copy(_prompt),
            icon: const Icon(AppIcons.automation, size: 16),
            label: Text(context.l10n.shareCopyPrompt),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          context.l10n.shareLocalNote,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 12,
          ),
        ),
      ],
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.6),
        fontSize: 10.5,
        letterSpacing: 1.6,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}
