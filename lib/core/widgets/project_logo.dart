import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../features/ai_assistant/services/project_identity_service.dart';
import '../../features/dashboard/widgets/hud/hud_theme.dart';
import '../services/brand_apply/project_probe.dart' show readProjectBytes;
import '../theme/contrast.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// A project's own mark: its PNG logo, or — without one — a monogram, the
/// first letter of its name on its primary colour (the HUD accent for a
/// project with no identity yet). A rounded square of [size].
///
/// The widget draws what it is given: [identity] comes from the caller (the
/// screen watches `projectIdentityProvider`), so a save shows at once and
/// the logo asks nothing of the disk in `build`. The PNG is read when the
/// logo it points to changes — a new path, digest or save of the identity —
/// never on a rebuild. An SVG is not drawn: it is never decoded, and the
/// monogram stands in.
class ProjectLogo extends StatefulWidget {
  final String projectPath;
  final double size;

  /// The project's identity; null while it has none (or is not known).
  final ProjectIdentity? identity;

  /// What the project is called, for the letter of one without an identity;
  /// null = its folder's name.
  final String? title;

  const ProjectLogo({
    super.key,
    required this.projectPath,
    this.title,
    this.size = 22,
    this.identity,
  });

  /// Forgets the PNGs read so far. Tests only: the cache is keyed by the
  /// logo's digest, so nothing in the app needs this.
  @visibleForTesting
  static void clearCache() => _LogoBytes.clear();

  /// The letter that stands for the project: the first of [name], else of
  /// the project folder's name; `?` when both are empty.
  static String monogram(String? name, String projectPath) {
    for (final source in [name ?? '', p.basename(projectPath)]) {
      final s = source.trim();
      if (s.isNotEmpty) return String.fromCharCode(s.runes.first).toUpperCase();
    }
    return '?';
  }

  @override
  State<ProjectLogo> createState() => _ProjectLogoState();
}

class _ProjectLogoState extends State<ProjectLogo> {
  Uint8List? _bytes;
  String? _loadedFor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ProjectLogo old) {
    super.didUpdateWidget(old);
    _load();
  }

  /// Reads the PNG when — and only when — it is not the one already read.
  void _load() {
    final logo = widget.identity?.logo;
    final png = logo?.png;
    final key = png == null
        ? null
        : '${widget.projectPath}|$png|${logo!.pngDigest}|'
              '${widget.identity!.updatedAt?.microsecondsSinceEpoch}';
    if (key == _loadedFor) return;
    _loadedFor = key;
    _bytes = png == null ? null : _LogoBytes.read(widget.projectPath, logo!);
  }

  @override
  Widget build(BuildContext context) {
    final identity = widget.identity;
    final size = widget.size;
    final fill = identity?.primary.color ?? HudTheme.accent;
    final radius = BorderRadius.circular(size * 0.22);
    final letter = ProjectLogo.monogram(
      identity?.name ?? widget.title,
      widget.projectPath,
    );

    Widget monogram() => DecoratedBox(
      decoration: BoxDecoration(color: fill, borderRadius: radius),
      child: Center(
        child: Text(
          letter,
          style: TextStyle(
            color: onColor(fill),
            fontSize: size * 0.56,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
      ),
    );

    final bytes = _bytes;
    Widget mark = monogram();
    if (bytes != null) {
      // Decoded no bigger than it is drawn: a 2048 px logo in a 22 px slot
      // would otherwise sit in the image cache at full size.
      final pixels = (size * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1))
          .ceil();
      final logo = identity!.logo!;
      final tall = (logo.height ?? 0) > (logo.width ?? 0);
      mark = ClipRRect(
        borderRadius: radius,
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          cacheWidth: tall ? null : pixels,
          cacheHeight: tall ? pixels : null,
          errorBuilder: (_, _, _) => monogram(),
        ),
      );
    }
    return Semantics(
      image: true,
      label: context.l10n.ctLogoOf(
        identity?.name ?? widget.title ?? p.basename(widget.projectPath),
      ),
      child: ExcludeSemantics(
        child: SizedBox.square(dimension: size, child: mark),
      ),
    );
  }
}

/// The PNGs read so far, by project, file and digest: the header and every
/// other place that shows the same logo share one buffer — and so one
/// decoded image in Flutter's image cache. A logo without a digest (an
/// identity edited by hand) is read each time it is asked for and not kept:
/// nothing says when it changes.
class _LogoBytes {
  static const int _limit = 16;
  static final LinkedHashMap<String, Uint8List> _cache = LinkedHashMap();

  static void clear() => _cache.clear();

  /// The bytes of [logo]'s PNG under [projectPath]'s `.brainiac/`; null when
  /// the file cannot be read, is over 4 MB or is behind a symbolic link
  /// (`readProjectBytes`): the monogram then stands in.
  static Uint8List? read(String projectPath, IdentityLogo logo) {
    final digest = logo.pngDigest;
    final key = '$projectPath|${logo.png}|$digest';
    final hit = digest == null ? null : _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit; // most recent last
      return hit;
    }
    // The project's own file only: not through a symbolic link, at most
    // 4 MB (the import cap), a regular file.
    final bytes = readProjectBytes(projectPath, '.brainiac/${logo.png!}');
    if (bytes == null) return null;
    if (digest != null) {
      _cache[key] = bytes;
      if (_cache.length > _limit) _cache.remove(_cache.keys.first);
    }
    return bytes;
  }
}
