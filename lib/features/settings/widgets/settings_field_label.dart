import 'package:material_ui/material_ui.dart';

import 'settings_text.dart';

/// L'etichetta sopra un campo dentro una card, con la sua icona: «Chrome da
/// avviare», «Profilo», «NotebookLM».
///
/// Le etichette nude ([SettingsText.fieldLabel]) in una card lunga si
/// confondevano con le righe d'aiuto sotto: l'icona dice dove comincia un
/// campo nuovo, come le testate delle card e le righe con l'interruttore.
class SettingsFieldLabel extends StatelessWidget {
  final IconData icon;

  /// Instead of [icon]: the official sign of the product it is about.
  final Widget? art;
  final String text;

  const SettingsFieldLabel(
    this.text, {
    super.key,
    required this.icon,
    this.art,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        art ?? Icon(icon, size: 14, color: Colors.white.withValues(alpha: 0.7)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: SettingsText.fieldLabel.copyWith(
              color: Colors.white.withValues(alpha: 0.85),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
