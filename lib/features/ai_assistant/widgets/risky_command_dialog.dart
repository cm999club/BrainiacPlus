import 'package:material_ui/material_ui.dart';

import '../../../core/services/notification_service.dart' show navigatorKey;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Asks the person whether the agent may run a command the decision engine
/// flagged as destructive. Same contract as the MCP and package dialogs:
/// no UI to ask through, or a dismissed dialog, is a «no».
Future<bool> confirmRiskyCommandDialog(String command, String reason) async {
  final context = navigatorKey.currentContext;
  if (context == null) return false;

  final approved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: Text(dialogContext.l10n.rcTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(dialogContext.l10n.rcBody),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(6),
              ),
              child: SelectableText(
                command,
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              dialogContext.l10n.rcWhy(reason),
              style: TextStyle(
                fontSize: 11,
                color: Colors.white.withValues(alpha: 0.55),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(dialogContext.l10n.rcDont),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(dialogContext.l10n.rcOnce),
        ),
      ],
    ),
  );
  return approved ?? false;
}
