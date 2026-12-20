import 'package:material_ui/material_ui.dart';

import '../../../core/services/notification_service.dart' show navigatorKey;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Asks the user to approve one call to an untrusted MCP server.
///
/// The arguments are shown verbatim on purpose: the MCP spec asks clients to
/// show tool inputs before the call leaves, so an attempt at data exfiltration
/// is visible rather than implied.
///
/// Returns false when there is no UI to ask through — a missing context means
/// nobody can answer, and silently proceeding would defeat the gate.
///
/// Uses [navigatorKey]: it used scaffoldMessengerKey, whose context sits
/// outside MaterialApp's Navigator, so showDialog threw and every call to an
/// untrusted server failed instead of asking (same bug the package dialog
/// had; now covered by confirmation_dialogs_test).
Future<bool> confirmMcpCallDialog(
  String server,
  String tool,
  String arguments,
) async {
  final context = navigatorKey.currentContext;
  if (context == null) return false;

  final approved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: Text(dialogContext.l10n.mcTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(dialogContext.l10n.mcBody(tool, server)),
            const SizedBox(height: 12),
            Text(dialogContext.l10n.mcArgs, style: TextStyle(fontSize: 12)),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                arguments.trim().isEmpty
                    ? dialogContext.l10n.mcNone
                    : arguments,
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              dialogContext.l10n.mcHint,
              style: TextStyle(
                fontSize: 11,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(dialogContext.l10n.mcDeny),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(dialogContext.l10n.mcAllowOnce),
        ),
      ],
    ),
  );
  // A dismissed dialog is a denial, never an approval.
  return approved ?? false;
}
