import 'package:material_ui/material_ui.dart';

import '../../../../../core/widgets/logo_tile.dart';
import 'mcp_server_brand.dart';

/// The icon of an MCP server ([McpBrand]) as a tile of [size]: the official
/// logo on its white tile, or a glass tile that glows in the brand's tint
/// with the icon or the monogram on it. [status], when given, is a dot in
/// the corner (the colour of the server's pill); [dimmed] for a server that
/// is switched off.
///
/// Decorative for screen readers: the server's name is always next to it.
class McpServerAvatar extends StatelessWidget {
  const McpServerAvatar({
    super.key,
    required this.brand,
    this.size = 40,
    this.status,
    this.dimmed = false,
  });

  final McpBrand brand;
  final double size;
  final Color? status;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final tint = brand.tint;
    final radius = BorderRadius.circular(size * 0.28);
    final logo = brand.logo;
    final Widget face;
    if (logo != null) {
      face = LogoTile(
        asset: logo.asset,
        label: logo.label,
        size: size,
        radius: radius,
      );
    } else {
      final icon = brand.icon;
      face = Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tint.withValues(alpha: 0.34),
              tint.withValues(alpha: 0.08),
            ],
          ),
          border: Border.all(color: tint.withValues(alpha: 0.55)),
        ),
        child: icon != null
            ? Icon(icon, size: size * 0.5, color: _onTile(tint))
            : Text(
                brand.monogram ?? '?',
                maxLines: 1,
                style: TextStyle(
                  color: _onTile(tint),
                  fontSize: size * 0.36,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  height: 1,
                ),
              ),
      );
    }
    final glowing = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        // Il neon della pagina: un alone del colore del server, più tenue
        // a server spento.
        boxShadow: [
          BoxShadow(
            color: tint.withValues(alpha: dimmed ? 0.08 : 0.3),
            blurRadius: size * 0.4,
            spreadRadius: -size * 0.06,
          ),
        ],
      ),
      child: face,
    );
    final dot = status;
    final dotSize = (size * 0.3).clamp(8.0, 14.0);
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: dimmed ? Opacity(opacity: 0.45, child: glowing) : glowing,
            ),
            if (dot != null)
              Positioned(
                right: -dotSize * 0.25,
                bottom: -dotSize * 0.25,
                child: Container(
                  key: const ValueKey('mcp.avatar.status'),
                  width: dotSize,
                  height: dotSize,
                  decoration: BoxDecoration(
                    color: dot,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFF0B0F1E),
                      width: dotSize * 0.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: dot.withValues(alpha: 0.6),
                        blurRadius: dotSize * 0.6,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The tint lightened toward white, so the icon reads on its own glow.
  static Color _onTile(Color tint) => Color.lerp(tint, Colors.white, 0.35)!;
}
