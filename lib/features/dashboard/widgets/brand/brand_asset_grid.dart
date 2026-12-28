import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/brand_hub/brand_assets.dart';
import '../../../../core/brand_hub/brand_image_size.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';

/// An image of the brand as it is, SVG included, on a checkerboard that shows
/// where it is transparent.
class BrandAssetPicture extends StatelessWidget {
  const BrandAssetPicture({
    super.key,
    required this.projectPath,
    required this.rel,
    this.fit = BoxFit.contain,
    this.padding = EdgeInsets.zero,
  });

  /// Over this an SVG is not drawn: parsing it would hold up the window.
  static const maxSvgBytes = 1024 * 1024;

  final String projectPath;
  final String rel;
  final BoxFit fit;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final file = File(BrandAssets.fileIn(projectPath, rel));
    final broken = Center(
      child: Tooltip(
        message: context.l10n.bdUnreadable,
        child: Icon(AppIcons.fileImage, size: 26, color: GlassInk.soft),
      ),
    );
    return CustomPaint(
      painter: const _Checkerboard(),
      child: Padding(
        padding: padding,
        child: SizedBox.expand(
          child: rel.toLowerCase().endsWith('.svg')
              ? _drawable(file)
                    ? SvgPicture.file(
                        file,
                        fit: fit,
                        errorBuilder: (_, _, _) => broken,
                        placeholderBuilder: (_) => const SizedBox.shrink(),
                      )
                    : broken
              : Image.file(file, fit: fit, errorBuilder: (_, _, _) => broken),
        ),
      ),
    );
  }

  static bool _drawable(File file) {
    try {
      return file.lengthSync() <= maxSvgBytes;
    } on FileSystemException {
      return false;
    }
  }
}

class _Checkerboard extends CustomPainter {
  const _Checkerboard();

  @override
  void paint(Canvas canvas, Size size) {
    const side = 10.0;
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = const Color(0xFF8E8AA6));
    final light = Paint()..color = const Color(0xFFA9A5BF);
    for (var y = 0; y * side < size.height; y++) {
      for (var x = y.isEven ? 0 : 1; x * side < size.width; x += 2) {
        canvas.drawRect(Rect.fromLTWH(x * side, y * side, side, side), light);
      }
    }
  }

  @override
  bool shouldRepaint(_Checkerboard old) => false;
}

/// The shape and size of an image, read from the start of its file.
({int width, int height})? readBrandImageSize(String path) {
  RandomAccessFile? file;
  try {
    file = File(path).openSync();
    return brandImageSize(file.readSync(brandImageHeadBytes));
  } on FileSystemException {
    return null;
  } finally {
    file?.closeSync();
  }
}

/// The brand's images as a gallery: big pictures, the name under each, what
/// can be done from ⋯, and the place for a new one at the end.
class BrandAssetGrid extends StatelessWidget {
  const BrandAssetGrid({
    super.key,
    required this.projectPath,
    required this.files,
    required this.sizes,
    required this.addLabel,
    required this.onAdd,
    required this.onOpen,
    required this.onDelete,
    this.onMakePrimary,
    this.primary,
    this.cover = false,
    this.side = 150,
  });

  final String projectPath;
  final List<String> files;
  final Map<String, ({int width, int height})?> sizes;
  final String addLabel;

  /// Null while something else is being written.
  final VoidCallback? onAdd;
  final ValueChanged<String> onOpen;
  final ValueChanged<String> onDelete;
  final ValueChanged<String>? onMakePrimary;

  /// The project's logo, marked as such.
  final String? primary;

  /// The pictures fill their square (graphics) or fit in it (logos).
  final bool cover;

  /// About how wide a square is.
  final double side;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final columns = ((box.maxWidth + gap) / (side + gap)).round().clamp(2, 8);
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final rel in files)
            SizedBox(width: width, child: _card(context, rel, width)),
          SizedBox(
            width: width,
            child: _AddCard(label: addLabel, height: width, onTap: onAdd),
          ),
        ],
      );
    },
  );

  Widget _card(BuildContext context, String rel, double width) {
    final name = rel.split('/').last;
    final isPrimary = rel == primary;
    final size = sizes[rel];
    final t = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          label: name,
          child: Material(
            color: Colors.transparent,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: isPrimary
                    ? KitTone.action
                    : Colors.white.withValues(alpha: 0.28),
                width: isPrimary ? 3 : 1,
              ),
            ),
            child: SizedBox(
              key: ValueKey('asset.thumb.$rel'),
              height: width,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BrandAssetPicture(
                    projectPath: projectPath,
                    rel: rel,
                    fit: cover ? BoxFit.cover : BoxFit.contain,
                    padding: cover ? EdgeInsets.zero : const EdgeInsets.all(14),
                  ),
                  Material(
                    type: MaterialType.transparency,
                    child: InkWell(onTap: () => onOpen(rel)),
                  ),
                ],
              ),
            ),
          ),
        ),
        Row(
          children: [
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Tooltip(
                    message: rel,
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    isPrimary
                        ? t.bhPrimaryCaps
                        : size == null || name.toLowerCase().endsWith('.svg')
                        ? name.split('.').last.toUpperCase()
                        : '${size.width}×${size.height}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isPrimary ? Colors.white : GlassInk.soft,
                      fontSize: 11.5,
                      fontWeight: isPrimary ? FontWeight.w700 : null,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuButton<VoidCallback>(
              key: ValueKey('asset.menu.$rel'),
              tooltip: t.bhActions,
              icon: Icon(AppIcons.moreHorizontal, size: 18),
              onSelected: (go) => go(),
              itemBuilder: (_) => [
                if (onMakePrimary != null && !isPrimary)
                  PopupMenuItem(
                    value: () => onMakePrimary!(rel),
                    child: Text(t.bhMakePrimary),
                  ),
                PopupMenuItem(
                  value: () => onDelete(rel),
                  child: Text(t.bhDeleteEllipsis),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _AddCard extends StatelessWidget {
  const _AddCard({
    required this.label,
    required this.height,
    required this.onTap,
  });

  final String label;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: const _Dashes(),
    child: Material(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(AppIcons.add, size: 28, color: Colors.white),
                const SizedBox(height: 8),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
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

/// A dashed frame: a place still empty.
class _Dashes extends CustomPainter {
  const _Dashes();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(18),
        ),
      );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Colors.white.withValues(alpha: 0.55);
    for (final metric in path.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 11) {
        canvas.drawPath(metric.extractPath(at, at + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => false;
}
