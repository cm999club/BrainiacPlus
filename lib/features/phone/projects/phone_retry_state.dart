import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Un errore con la via d'uscita: il motivo detto per una persona e un
/// «Riprova» alto come un dito. Senza, chi legge resta fermo su una frase.
class PhoneRetryState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const PhoneRetryState({
    super.key,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 15,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              key: const ValueKey('phone.retry'),
              onPressed: onRetry,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 52),
                padding: const EdgeInsets.symmetric(horizontal: 24),
                foregroundColor: HudTheme.accent,
                backgroundColor: HudTheme.accent.withValues(alpha: 0.16),
              ),
              icon: const Icon(AppIcons.refresh, size: 20),
              label: Text(context.l10n.commonRetry),
            ),
          ],
        ),
      ),
    );
  }
}
