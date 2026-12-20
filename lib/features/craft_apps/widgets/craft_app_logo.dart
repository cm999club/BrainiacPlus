import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../craft_colors.dart';
import '../craft_suite.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il logo di un'app: l'icona vera dal disco (`suite.icons`, PNG o SVG)
/// quando c'è, altrimenti una tessera piena del colore dell'app con
/// l'iniziale del nome. Nessun file di logo entra nel repo.
class CraftAppLogo extends StatelessWidget {
  const CraftAppLogo({
    super.key,
    required this.app,
    this.iconPath,
    this.size = 38,
    this.circle = false,
    this.dimmed = false,
  });

  final CraftApp app;

  /// L'icona installata, se il Launcher o Flatpak ne hanno messa una.
  final String? iconPath;
  final double size;

  /// Rotondo invece che a squadrato arrotondato (i bottoni).
  final bool circle;

  /// Non installata: disegnato sbiadito.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final tint = craftAppColor(app);
    final radius = BorderRadius.circular(circle ? size / 2 : size * 0.26);
    final tile = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: tint, borderRadius: radius),
      child: Text(
        craftInitialOf(app),
        style: TextStyle(
          // Chiaro su colori scuri, scuro sui chiari (il giallo di LightCraft).
          color: tint.computeLuminance() > 0.5 ? Colors.black87 : Colors.white,
          fontSize: size * 0.44,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
    final path = iconPath;
    Widget logo = tile;
    if (path != null) {
      final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
      logo = path.toLowerCase().endsWith('.svg')
          ? SvgPicture.file(
              File(path),
              width: size,
              height: size,
              placeholderBuilder: (_) => tile,
              errorBuilder: (_, _, _) => tile,
            )
          : Image.file(
              File(path),
              width: size,
              height: size,
              cacheWidth: px,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => tile,
            );
    }
    return Opacity(
      opacity: dimmed ? 0.55 : 1,
      child: ClipRRect(
        borderRadius: radius,
        child: SizedBox(width: size, height: size, child: logo),
      ),
    );
  }
}

/// L'iniziale del nome dell'app, per la tessera senza icona.
String craftInitialOf(CraftApp app) =>
    app.name.isEmpty ? '?' : app.name.substring(0, 1).toUpperCase();

/// Il bottone «Apri in NomeApp» come logo rotondo tinto del colore dell'app.
///
/// È un [TextButton] con [key] sopra, così chi cerca la chiave trova il
/// bottone stesso. Il suggerimento è «Apri in NomeApp», o [tooltip] quando
/// l'app non c'è (il rimando all'installazione). Senza [onPressed] il logo
/// resta, spento.
Widget craftOpenAppButton({
  required CraftApp app,
  required VoidCallback? onPressed,
  String? iconPath,
  Key? key,
  String? tooltip,
  double size = 30,
}) {
  final tint = craftAppColor(app);
  final enabled = onPressed != null;
  return Builder(
    builder: (context) => Tooltip(
      message: tooltip ?? context.l10n.cafOpenIn(app.name),
      child: TextButton(
        key: key,
        onPressed: onPressed,
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          fixedSize: Size.square(size),
          visualDensity: VisualDensity.compact,
          shape: CircleBorder(
            side: BorderSide(
              color: tint.withValues(alpha: enabled ? 0.6 : 0.2),
            ),
          ),
          backgroundColor: tint.withValues(alpha: 0.18),
          disabledBackgroundColor: tint.withValues(alpha: 0.06),
          overlayColor: tint.withValues(alpha: 0.2),
        ),
        child: CraftAppLogo(
          app: app,
          iconPath: iconPath,
          size: size - 8,
          circle: true,
          dimmed: !enabled,
        ),
      ),
    ),
  );
}
