import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// An app's icon from disk: PNG or SVG, any other format or a broken file
/// falls back to [fallback] on [tint]. Decoded at the size it is drawn, so
/// a 512 px PNG in a list of hundreds costs what a 48 px one does.
class AppIconImage extends StatelessWidget {
  const AppIconImage({
    super.key,
    required this.path,
    required this.fallback,
    this.size = 48,
    this.tint = const Color(0xFF6366F1),
    this.dimmed = false,
  });

  final String? path;
  final IconData fallback;
  final double size;
  final Color tint;

  /// Not installed: drawn faded.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.22);
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: dimmed ? 0.10 : 0.20),
        borderRadius: radius,
      ),
      child: Icon(
        fallback,
        size: size * 0.52,
        color: dimmed ? Colors.white.withValues(alpha: 0.4) : tint,
      ),
    );
    final file = path;
    if (file == null) return placeholder;
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final Widget image = file.toLowerCase().endsWith('.svg')
        ? SvgPicture.file(
            File(file),
            width: size,
            height: size,
            placeholderBuilder: (_) => placeholder,
            errorBuilder: (_, _, _) => placeholder,
          )
        : Image.file(
            File(file),
            width: size,
            height: size,
            cacheWidth: px,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => placeholder,
          );
    return Opacity(
      opacity: dimmed ? 0.55 : 1,
      child: SizedBox(width: size, height: size, child: image),
    );
  }
}
