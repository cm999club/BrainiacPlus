import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/cosmic/cosmic_backdrop.dart' show Neon;

/// Un pulsante della barra del pannello: piccolo, chiaro sul vetro.
Widget docAction({
  required String key,
  required IconData icon,
  required String label,
  required VoidCallback? onPressed,
  bool strong = false,
}) => TextButton.icon(
  key: ValueKey(key),
  onPressed: onPressed,
  icon: Icon(icon, size: 15),
  label: Text(label),
  style: TextButton.styleFrom(
    foregroundColor: strong ? Colors.white : Colors.white70,
    backgroundColor: strong ? Neon.violet.withValues(alpha: 0.55) : null,
    disabledForegroundColor: Colors.white30,
    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
    visualDensity: VisualDensity.compact,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  ),
);

/// Il pallino «modificato, non salvato» accanto al titolo.
class UnsavedDot extends StatelessWidget {
  final String tooltip;
  const UnsavedDot({super.key, required this.tooltip});

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Semantics(
      label: tooltip,
      child: Container(
        key: const ValueKey('doc.unsaved'),
        width: 8,
        height: 8,
        margin: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Neon.orange,
          boxShadow: [
            BoxShadow(color: Neon.orange.withValues(alpha: 0.6), blurRadius: 6),
          ],
        ),
      ),
    ),
  );
}
