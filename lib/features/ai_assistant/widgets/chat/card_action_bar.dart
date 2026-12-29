import 'package:material_ui/material_ui.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';

/// La barra in fondo alle card della chat: chi rinuncia sempre a sinistra,
/// chi va avanti sempre a destra, la scelta speciale (consenti sempre) al
/// centro. Stretta, una sotto l'altra, con l'azione principale in cima.
class CardActionBar extends StatelessWidget {
  final Widget? start;
  final Widget? center;
  final Widget? end;

  /// Sotto questa larghezza i pulsanti vanno in colonna: di più, quando le
  /// loro parole sono lunghe.
  final double columnBelow;

  const CardActionBar({
    super.key,
    this.start,
    this.center,
    this.end,
    this.columnBelow = narrow,
  });

  static const narrow = 480.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < columnBelow) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final w in [end, center, start])
              if (w != null)
                Padding(padding: const EdgeInsets.only(top: 8), child: w),
          ],
        );
      }
      return Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: start ?? const SizedBox.shrink(),
            ),
          ),
          if (center case final c?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: c,
            ),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: end ?? const SizedBox.shrink(),
            ),
          ),
        ],
      );
    },
  );
}

/// Il pulsante che va avanti («Invia», «Avanti», «Consenti una volta»):
/// pieno, con la freccia in un cerchio a destra del testo.
class ForwardButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final Color color;
  final IconData arrow;

  const ForwardButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.color = HudTheme.accent,
    this.arrow = Icons.arrow_forward_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final on = onPressed != null;
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
        disabledForegroundColor: Colors.white.withValues(alpha: 0.4),
        padding: const EdgeInsets.fromLTRB(20, 10, 10, 10),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: on ? 0.22 : 0.06),
            ),
            child: Icon(arrow, size: 17),
          ),
        ],
      ),
    );
  }
}

/// Il pulsante di chi rinuncia («Salta», «Non consentire»): contorno
/// sottile, icona a sinistra.
class BackOffButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  const BackOffButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(
      foregroundColor: Colors.white.withValues(alpha: 0.85),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
    ),
    icon: Icon(icon, size: 17),
    label: Text(label),
  );
}

/// «Consenti sempre»: il pulsante speciale, con lo scudo e il lucchetto,
/// un bordo che sfuma dal viola al verde. Si vede solo dove la scelta si
/// ricorda davvero.
class AlwaysAllowButton extends StatelessWidget {
  final String label;

  /// Dove vale la scelta («in questo progetto»), piccolo sotto.
  final String? scope;
  final VoidCallback onPressed;

  const AlwaysAllowButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.scope,
  });

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(13.5),
      gradient: const LinearGradient(
        colors: [HudTheme.violetSoft, HudTheme.ok],
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.all(1.5),
      child: Material(
        color: const Color(0xFF1E1A3C),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 18, 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ShieldLockIcon(size: 26),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (scope != null)
                        Text(
                          scope!,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: HudTheme.ok.withValues(alpha: 0.9),
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Uno scudo pieno col lucchetto dentro.
class ShieldLockIcon extends StatelessWidget {
  final double size;

  const ShieldLockIcon({super.key, this.size = 24});

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        ShaderMask(
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [HudTheme.violetSoft, HudTheme.ok],
          ).createShader(r),
          child: Icon(Icons.shield_rounded, size: size, color: Colors.white),
        ),
        Padding(
          padding: EdgeInsets.only(bottom: size * 0.06),
          child: Icon(
            Icons.lock_rounded,
            size: size * 0.46,
            color: const Color(0xFF1E1A3C),
          ),
        ),
      ],
    ),
  );
}
