import 'package:material_ui/material_ui.dart';

import '../../../core/services/notification_service.dart' show navigatorKey;
import '../models/package_intent.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Chiede alla persona di approvare un'azione sui pacchetti.
///
/// La frase mostrata è [PackageIntent.describe] — la stessa da cui nasce
/// l'esecuzione, mai il riassunto del modello. Dopo il sì arriva comunque il
/// dialogo di polkit: questa è la conferma dell'INTENZIONE, quella è
/// l'autenticazione.
///
/// False quando non c'è una UI a cui chiedere: nessuno può rispondere, e
/// procedere in silenzio annullerebbe il cancello. Usa [navigatorKey], non
/// scaffoldMessengerKey: MaterialApp costruisce ScaffoldMessenger FUORI dal
/// suo Navigator, e showDialog con quel context lanciava "Navigator
/// operation requested with a context that does not include a Navigator" —
/// verificato, non un'ipotesi (mai stato coperto da un test prima d'ora).
Future<bool> confirmPackageActionDialog(PackageIntent intent) async {
  final context = navigatorKey.currentContext;
  if (context == null) return false;

  final approved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: Text(dialogContext.l10n.pkcTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            intent.describe,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Text(
            dialogContext.l10n.pkcHint,
            style: TextStyle(
              fontSize: 12,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(dialogContext.l10n.commonNo),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(dialogContext.l10n.pkcGo),
        ),
      ],
    ),
  );
  return approved ?? false;
}
