import 'package:material_ui/material_ui.dart';

/// A small tinted chip that says what a model can do («immagini»,
/// «strumenti», «ragionamento», «Legge immagini», «Solo testo») or where it
/// stands («In memoria · 18,8 GB»).
///
/// It was the private chip of «Modelli di Ollama»; «Leggere le immagini»
/// says what the chat engine reads with the same mark, so it lives here.
class CapabilityChip extends StatelessWidget {
  const CapabilityChip(this.text, this.color, {super.key});

  final String text;

  /// The tint and the text: white 70 % for a plain fact, a colour for a
  /// state.
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: color == Colors.white70 ? Colors.white70 : color,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
