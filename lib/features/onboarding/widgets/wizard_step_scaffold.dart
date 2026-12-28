import 'package:material_ui/material_ui.dart';

import '../../../core/window/page_title.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// L'impalcatura comune delle tappe 2-4 del wizard: occhiello monospace,
/// titolo, contenuto scrollabile e la riga di navigazione. Ogni tappa
/// resta così solo il proprio contenuto — stato reale e azioni.
class WizardStepScaffold extends StatelessWidget {
  final String eyebrow;
  final String title;
  final Widget child;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final VoidCallback? onBack;

  /// Stays in view under what scrolls, above the buttons.
  final Widget? footer;

  const WizardStepScaffold({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.child,
    required this.primaryLabel,
    required this.onPrimary,
    this.onBack,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                container: true,
                child: Text(
                  eyebrow,
                  style: const TextStyle(
                    color: Neon.lilac,
                    fontFamily: 'monospace',
                    fontSize: 11,
                    letterSpacing: 2.5,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              // Il titolo della tappa è quello della pagina: la barra del
              // wizard porta solo l'avanzamento.
              PageTitle(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Expanded(child: SingleChildScrollView(child: child)),
              if (footer != null) ...[const SizedBox(height: 12), footer!],
              const SizedBox(height: 12),
              Row(
                children: [
                  if (onBack != null)
                    TextButton(
                      onPressed: onBack,
                      style: TextButton.styleFrom(foregroundColor: Neon.lilac),
                      child: Text(context.l10n.commonBack),
                    ),
                  const Spacer(),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 180),
                    child: IntrinsicWidth(
                      child: NeonButton(
                        label: primaryLabel,
                        onPressed: onPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
