import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/heading_semantics.dart';

/// Una sezione delle schede del telefono nel «Vetro morbido» sopra lo
/// spazio: il quadratino di neon con l'icona, il titolo letto come
/// intestazione, e il contenuto. Con [onTap] tutta la lastra si tocca e a
/// destra compare la freccia.
///
/// Una regola sola per Home, Macchina, Progetti e Attività: le lastre
/// si somigliano, e il colore dice di che cosa si parla.
class PhoneGlassSection extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget child;

  /// Il neon della sezione: il quadratino dell'icona e, con [glow], l'alone.
  final Color color;

  /// Accende l'alone attorno alla lastra: per ciò che chiede attenzione.
  final bool glow;

  /// Accanto al titolo, a destra (un numero, una parola di stato).
  final Widget? trailing;

  final VoidCallback? onTap;

  const PhoneGlassSection({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.color = Neon.violet,
    this.glow = false,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final head = Row(
      children: [
        NeonIconBadge(icon: icon, color: color, size: 30),
        const SizedBox(width: 10),
        Expanded(
          child: HeadingSemantics(
            level: 2,
            child: Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        ?trailing,
        if (onTap != null) ...[
          const SizedBox(width: 4),
          const Icon(AppIcons.chevronRight, size: 18, color: Colors.white54),
        ],
      ],
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [head, const SizedBox(height: 12), child],
    );
    final glass = NeonGlass(
      padding: const EdgeInsets.all(14),
      radius: 20,
      fill: 0.08,
      glow: glow ? color : null,
      border: glow ? color.withValues(alpha: 0.55) : null,
      child: body,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: onTap == null
          ? glass
          : Semantics(
              button: true,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: onTap,
                  child: glass,
                ),
              ),
            ),
    );
  }
}

/// Un pallino di stato col suo alone: verde acceso, ambra in controllo,
/// rosso spento.
class PhoneStatusDot extends StatelessWidget {
  final Color color;
  final double size;

  const PhoneStatusDot({super.key, required this.color, this.size = 9});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      boxShadow: [
        BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 8),
      ],
    ),
  );
}
