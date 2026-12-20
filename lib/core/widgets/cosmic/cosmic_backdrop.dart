import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

/// I colori del mondo «Neon cosmico» (telefono, benvenuto e nuovo progetto): lo spazio di notte, i
/// neon caldi e freddi, il vetro sopra.
abstract final class Neon {
  static const night = Color(0xFF0B0717);
  static const deep = Color(0xFF140A2E);
  static const nebula = Color(0xFF2A1258);
  static const violet = Color(0xFF7D44F1);
  static const orange = Color(0xFFFF7A1A);
  static const coral = Color(0xFFF2604F);
  static const magenta = Color(0xFFE040FB);
  static const blue = Color(0xFF3B5BFF);

  /// Le versioni chiare, per il testo e le stelle: sulla notte passano
  /// il 4,5:1.
  static const lilac = Color(0xFFC9B5FF);
  static const peach = Color(0xFFFFC79A);
  static const periwinkle = Color(0xFF9FB0FF);

  /// I cinque neon in fila, per dare un colore a ogni scheda.
  static const accents = [violet, orange, magenta, blue, coral];

  static const buttonGradient = LinearGradient(colors: [violet, magenta]);
  static const warmGradient = LinearGradient(colors: [orange, coral]);
}

/// Se le stelle si muovono: no nei test (un'animazione infinita non si
/// ferma mai: `pumpAndSettle` non finirebbe). Un test che vuole il moto
/// lo accende qui.
abstract final class CosmicMotion {
  static bool enabled = !Platform.environment.containsKey('FLUTTER_TEST');
}

/// Vero se in questo punto dell'albero le animazioni girano: no con
/// «Rimuovi animazioni» del sistema.
bool cosmicMotion(BuildContext context) =>
    CosmicMotion.enabled &&
    !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

/// Lo sfondo: una nebulosa viola, due bagliori (arancio in basso, magenta
/// in alto) e un campo di stelle che brillano piano.
class CosmicBackdrop extends StatefulWidget {
  final Widget child;

  /// Dove sta il centro della nebulosa (0,0 il centro dello schermo).
  final Alignment focus;
  final int seed;

  /// Il campo di stelle: i test misurano qui che il cielo non si muova.
  @visibleForTesting
  static const skyKey = ValueKey('cosmic-sky');

  const CosmicBackdrop({
    super.key,
    required this.child,
    this.focus = const Alignment(0, -0.5),
    this.seed = 7,
  });

  @override
  State<CosmicBackdrop> createState() => _CosmicBackdropState();
}

class _CosmicBackdropState extends State<CosmicBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _twinkle = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );
  late final List<_Star> _stars = _Star.field(widget.seed, 70);

  @override
  void dispose() {
    _twinkle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = cosmicMotion(context);
    if (motion && !_twinkle.isAnimating) {
      _twinkle.repeat();
    } else if (!motion && _twinkle.isAnimating) {
      _twinkle.stop();
    }
    // Quando una schermata sposta la nebulosa (un passo nuovo), ci scivola:
    // un salto di colore fa sembrare che lo sfondo «cambi».
    final sky = TweenAnimationBuilder<Alignment>(
      tween: AlignmentTween(end: widget.focus),
      duration: motion ? const Duration(milliseconds: 600) : Duration.zero,
      curve: Curves.easeInOutCubic,
      builder: (context, focus, stars) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: focus,
            radius: 1.3,
            colors: const [Neon.nebula, Neon.deep, Neon.night],
            stops: const [0, 0.45, 1],
          ),
        ),
        child: stars,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const _Glow(
            alignment: Alignment(-1.4, 0.75),
            color: Neon.orange,
            size: 320,
          ),
          const _Glow(
            alignment: Alignment(1.4, -0.75),
            color: Neon.magenta,
            size: 300,
          ),
          ExcludeSemantics(
            child: RepaintBoundary(
              child: CustomPaint(
                key: CosmicBackdrop.skyKey,
                painter: _StarPainter(_stars, _twinkle),
              ),
            ),
          ),
        ],
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        _KeyboardProofLayer(child: sky),
        widget.child,
      ],
    );
  }
}

/// Tiene il cielo fermo quando si apre la tastiera.
///
/// Uno `Scaffold` accorcia il suo corpo dell'altezza della tastiera: il
/// contenuto deve accorciarsi (così il campo resta sopra i tasti), il cielo
/// no, altrimenti nebulosa, bagliori e stelle si schiacciano e scivolano
/// verso l'alto a ogni apertura. Qui il cielo resta alto quanto il corpo
/// più la tastiera (letta dalla finestra, perché lo `Scaffold` la toglie
/// dal `MediaQuery` del corpo), ancorato in alto, e la parte sotto i tasti
/// si taglia. Senza tastiera, o dentro un dialogo sul computer, non cambia
/// niente.
class _KeyboardProofLayer extends StatelessWidget {
  final Widget child;

  const _KeyboardProofLayer({required this.child});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final view = View.maybeOf(context);
      if (view == null || !box.hasBoundedHeight) return child;
      final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
      final screen = view.physicalSize.height / view.devicePixelRatio;
      // Mai più alto dello schermo: uno Scaffold che non si accorcia
      // (`resizeToAvoidBottomInset: false`) è già alto tutto lo schermo.
      final height = math.min(box.maxHeight + keyboard, screen);
      if (height <= box.maxHeight) return child;
      return ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: height,
          maxHeight: height,
          child: child,
        ),
      );
    },
  );
}

class _Glow extends StatelessWidget {
  final Alignment alignment;
  final Color color;
  final double size;

  const _Glow({
    required this.alignment,
    required this.color,
    required this.size,
  });

  @override
  Widget build(BuildContext context) => Align(
    alignment: alignment,
    child: IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color.withValues(alpha: 0.32), color.withValues(alpha: 0)],
          ),
        ),
      ),
    ),
  );
}

class _Star {
  final double x, y, size, phase;
  final Color color;

  const _Star(this.x, this.y, this.size, this.phase, this.color);

  /// Sempre le stesse stelle per lo stesso [seed]: lo schermo non cambia
  /// cielo a ogni ridisegno.
  static List<_Star> field(int seed, int count) {
    final r = math.Random(seed);
    const colors = [Colors.white, Neon.lilac, Neon.peach, Neon.periwinkle];
    return [
      for (var i = 0; i < count; i++)
        _Star(
          r.nextDouble(),
          r.nextDouble(),
          r.nextDouble() < 0.15 ? 1.6 : 1.0,
          r.nextDouble(),
          colors[r.nextInt(colors.length)],
        ),
    ];
  }
}

class _StarPainter extends CustomPainter {
  final List<_Star> stars;
  final Animation<double> t;

  _StarPainter(this.stars, this.t) : super(repaint: t);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final glow = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    for (final s in stars) {
      final wave = math.sin(2 * math.pi * (t.value + s.phase));
      final alpha = 0.3 + 0.7 * (0.5 + 0.5 * wave);
      final at = Offset(s.x * size.width, s.y * size.height);
      glow.color = s.color.withValues(alpha: alpha * 0.5);
      paint.color = s.color.withValues(alpha: alpha);
      canvas
        ..drawCircle(at, s.size * 2, glow)
        ..drawCircle(at, s.size, paint);
    }
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.stars != stars;
}

/// Una lastra di vetro sopra lo spazio: sfocatura, bordo chiaro e, se
/// [glow] c'è, un alone del suo colore.
class NeonGlass extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? glow;
  final Color? border;
  final double fill;

  /// Il colore del vetro al posto del bianco velato: un vetro scuro per
  /// ciò che galleggia sopra altro (un dialogo), dove il testo deve leggersi.
  final Color? tint;

  const NeonGlass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = 20,
    this.glow,
    this.border,
    this.fill = 0.07,
    this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          if (glow != null)
            BoxShadow(color: glow!.withValues(alpha: 0.45), blurRadius: 24),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: shape,
              color: tint ?? Colors.white.withValues(alpha: fill),
              border: Border.all(
                color: border ?? Colors.white.withValues(alpha: 0.18),
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Un campo di testo di vetro: pieno di bianco velato, angoli tondi, e il
/// bordo che si accende di [accent] quando ha il fuoco. Etichetta e aiuto
/// restano chiari sulla notte.
InputDecoration neonFieldDecoration({
  required String label,
  String? hint,
  String? helper,
  int helperMaxLines = 2,
  Color accent = Neon.violet,
}) {
  OutlineInputBorder edge(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    labelText: label,
    hintText: hint,
    helperText: helper,
    helperMaxLines: helperMaxLines,
    filled: true,
    fillColor: Colors.white.withValues(alpha: 0.06),
    labelStyle: const TextStyle(color: Neon.lilac),
    floatingLabelStyle: TextStyle(
      color: Color.lerp(accent, Colors.white, 0.55),
    ),
    hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
    helperStyle: TextStyle(
      color: Colors.white.withValues(alpha: 0.68),
      fontSize: 12.5,
      height: 1.35,
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    border: edge(Colors.white.withValues(alpha: 0.18)),
    enabledBorder: edge(Colors.white.withValues(alpha: 0.18)),
    disabledBorder: edge(Colors.white.withValues(alpha: 0.08)),
    focusedBorder: edge(accent, 1.6),
  );
}

/// Il pulsante principale: una barra di neon, 56 px, il testo bianco.
class NeonButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Gradient gradient;
  final bool busy;

  const NeonButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.gradient = Neon.buttonGradient,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled || busy ? 1 : 0.45,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              if (enabled)
                BoxShadow(
                  color: gradient.colors.first.withValues(alpha: 0.5),
                  blurRadius: 28,
                  offset: const Offset(0, 8),
                ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: enabled ? onPressed : null,
              child: SizedBox(
                height: 56,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (busy)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    else if (icon != null)
                      Icon(icon, size: 20, color: Colors.white),
                    if (busy || icon != null) const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Una scheda da scegliere (un potere, un tipo di progetto): icona su un
/// tondo di neon, titolo e una riga; scelta, si accende col suo colore.
class NeonChoiceTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String blurb;
  final Color color;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  const NeonChoiceTile({
    super.key,
    required this.icon,
    required this.title,
    required this.blurb,
    required this.color,
    required this.selected,
    required this.onTap,
    this.dimmed = false,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '$title. $blurb',
      excludeSemantics: true,
      child: Opacity(
        opacity: dimmed ? 0.6 : 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: Colors.white.withValues(alpha: selected ? 0.14 : 0.06),
            border: Border.all(
              color: selected ? color : Colors.white.withValues(alpha: 0.14),
            ),
            boxShadow: [
              if (selected)
                BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 22),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NeonIconBadge(icon: icon, color: color),
                    const SizedBox(height: 8),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      blurb,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// L'icona su un quadrato di neon col suo alone.
class NeonIconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;

  const NeonIconBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 38,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(size / 3.2),
      boxShadow: [
        BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 16),
      ],
    ),
    child: Icon(icon, size: size * 0.55, color: Colors.white),
  );
}

/// La riga piccola maiuscola sopra un gruppo («COSA TROVI DENTRO»).
class NeonEyebrow extends StatelessWidget {
  final String text;

  const NeonEyebrow(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(
      color: Neon.lilac,
      fontSize: 12,
      fontWeight: FontWeight.w600,
      letterSpacing: 1.2,
    ),
  );
}
