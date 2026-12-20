import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import '../../../core/services/logo_raster.dart';
import 'project_identity_model.dart';
import 'project_identity_store.dart';

// The identity is split by what it needs. The model (`BrandColor`,
// `ProjectIdentity`, the parser) and the store (file IO and the prompt block)
// are pure Dart, so the MCP server can compose the same block as the app;
// this file is the face for code that has the Flutter engine, and re-exports
// the two so that everything imports one name.
export '../../../core/services/logo_raster.dart' show LogoRefusal;
export 'project_identity_model.dart';
export 'project_identity_store.dart';

/// The `Color` of a [BrandColor] (opaque).
extension BrandColorUi on BrandColor {
  Color get color => Color(0xFF000000 | rgb);
}

/// The brand colour of [c], alpha dropped.
BrandColor brandColorFromColor(Color c) => BrandColor.fromRgb(c.toARGB32());

/// The identity service of the app: the pure [ProjectIdentityStore] (read,
/// write, the prompt block) plus what needs the Flutter engine — importing a
/// logo, which decodes images. The MCP server uses the store alone.
class ProjectIdentityService extends ProjectIdentityStore {
  const ProjectIdentityService({
    super.clock,
    this.maxStoredLogoBytes = LogoRaster.maxInputBytes,
  });

  /// The largest PNG [saveLogo] stores: 4 MB, what every reader of the logo
  /// (`readProjectBytes`: the icons, the header, «Estrai dal logo») allows.
  /// Tests lower it to reach the refusal.
  final int maxStoredLogoBytes;

  /// The sides a raster logo is stored at, tried in order until its PNG is
  /// under [maxStoredLogoBytes]: a photo-like JPEG of 1 MB can become a PNG
  /// of 12 MB at 2048 px.
  static const List<int> _storedSides = [
    LogoRaster.defaultMaxSide,
    1536,
    1024,
    768,
    512,
  ];

  /// [bytes] decoded as a PNG under [maxStoredLogoBytes], at the largest of
  /// [_storedSides] that keeps it there. [raster] null and [tooDetailed]
  /// false: not an image; [tooDetailed]: an image too big even at 512 px.
  Future<({RasterLogo? raster, bool tooDetailed})> _storable(
    Uint8List bytes,
  ) async {
    // The picture's own longest side, once a decode shows it was not scaled:
    // a side at or above it would decode the same picture again.
    int? longest;
    for (final side in _storedSides) {
      if (longest != null && side >= longest) continue;
      final raster = await LogoRaster.decode(bytes, maxSide: side);
      if (raster == null) return (raster: null, tooDetailed: false);
      if (raster.png.length <= maxStoredLogoBytes) {
        return (raster: raster, tooDetailed: false);
      }
      final got = math.max(raster.width, raster.height);
      if (got < side) longest = got;
    }
    return (raster: null, tooDetailed: true);
  }

  /// What [saveLogo] would make of [bytes] named [fileName], without writing
  /// anything and without needing an identity: [LogoKind.svg] for an SVG
  /// document under an `.svg` name, [LogoKind.png] for anything else that
  /// decodes as an image (PNG, JPG, WebP, …), null for the rest — empty or
  /// over [LogoRaster.maxInputBytes], not an image, an `.svg` that is not
  /// one, a raster under an `.svg` name. A caller that has to create the
  /// identity before the logo asks this first, so a file that is not a logo
  /// leaves nothing behind.
  Future<LogoKind?> inspectLogoBytes(
    Uint8List bytes, {
    required String fileName,
  }) async => (await inspectLogo(bytes, fileName: fileName)).kind;

  /// [inspectLogoBytes] with the reason when it is null, so the panel can say
  /// more than «Formato non riconosciuto»: over 4 MB, a picture that declares
  /// more than [LogoRaster.defaultMaxPixels] pixels (read from its header), a
  /// picture whose PNG stays over [maxStoredLogoBytes] even at 512 px, or not
  /// a logo at all. Exactly one of the two is set.
  Future<({LogoKind? kind, LogoRefusal? refusal})> inspectLogo(
    Uint8List bytes, {
    required String fileName,
  }) async {
    const unrecognised = (kind: null, refusal: LogoRefusal.unrecognised);
    try {
      if (bytes.isEmpty) return unrecognised;
      if (bytes.length > LogoRaster.maxInputBytes) {
        return (kind: null, refusal: LogoRefusal.tooLarge);
      }
      if (_isSvgName(fileName)) {
        return _looksLikeSvg(bytes)
            ? (kind: LogoKind.svg, refusal: null)
            : unrecognised;
      }
      final stored = await _storable(bytes);
      if (stored.raster != null) return (kind: LogoKind.png, refusal: null);
      if (stored.tooDetailed) {
        return (kind: null, refusal: LogoRefusal.tooDetailed);
      }
      final declared = await LogoRaster.declaredSize(bytes);
      return declared != null &&
              declared.width * declared.height > LogoRaster.defaultMaxPixels
          ? (kind: null, refusal: LogoRefusal.tooManyPixels)
          : unrecognised;
    } catch (_) {
      return unrecognised;
    }
  }

  static bool _isSvgName(String fileName) =>
      fileName.trim().toLowerCase().endsWith('.svg');

  /// Makes [bytes] the project's PNG or SVG logo, whichever [fileName]'s
  /// extension says, and records it in `identity.json` (path, digest of the
  /// stored bytes, and for a PNG its size). The logo of the other format, if
  /// there is one, is left exactly as it is: a project may have both.
  ///
  ///  - `.svg` (any case): kept byte for byte at
  ///    `.brainiac/identity/logo.svg`, never decoded. The first 4 KB must
  ///    show an `<svg` root, or a `<?xml` prolog followed by an `<svg`
  ///    element, after an optional UTF-8 byte order mark and whitespace;
  ///    UTF-16 files are not accepted. No PNG is made from it.
  ///  - anything else: decoded by [LogoRaster.decode] (PNG, JPG, WebP, …) and
  ///    stored as `.brainiac/identity/logo.png`, scaled down to 2048 px on
  ///    its longest side — or to 1536, 1024, 768 or 512 px, the first that
  ///    keeps the PNG under [maxStoredLogoBytes] (a photo-like JPEG grows as
  ///    a PNG); refused when even 512 px does not.
  ///
  /// The file is replaced by rename, so a failed write never leaves half a
  /// logo, and false — the file is empty or over [LogoRaster.maxInputBytes]
  /// (4 MB), is not a logo, the project has no readable identity (the logo is
  /// a part of one; a corrupt file is never overwritten), the logo file or a
  /// folder above it is a symbolic link, or a write fails — means nothing
  /// changed: no file and no JSON.
  Future<bool> saveLogo(
    String projectPath,
    Uint8List bytes, {
    required String fileName,
  }) async {
    try {
      if (bytes.isEmpty || bytes.length > LogoRaster.maxInputBytes) {
        return false;
      }
      if (load(projectPath) == null) return false;

      final isSvg = _isSvgName(fileName);
      final kind = isSvg ? LogoKind.svg : LogoKind.png;
      final Uint8List stored;
      final RasterLogo? raster;
      if (isSvg) {
        if (!_looksLikeSvg(bytes)) return false;
        stored = bytes;
        raster = null;
      } else {
        raster = (await _storable(bytes)).raster;
        if (raster == null) return false;
        stored = raster.png;
      }

      // Nothing awaits from here: the identity read now is the one written.
      final identity = load(projectPath);
      if (identity == null) return false;
      final digest = fnv1a32Hex(stored);
      final current = identity.logo ?? const IdentityLogo();
      final logo = isSvg
          ? current.copyWith(svg: 'identity/logo.svg', svgDigest: digest)
          : current.copyWith(
              png: 'identity/logo.png',
              width: raster!.width,
              height: raster.height,
              pngDigest: digest,
            );
      final next = identity.copyWith(logo: logo);
      if (ProjectIdentity.tryFromJson(next.toJson()) == null) return false;

      return ProjectIdentityStore.replaceFile(
        projectPath,
        ProjectIdentityStore.fileNameOf(kind),
        stored,
        () => save(projectPath, next),
      );
    } catch (_) {
      return false;
    }
  }

  static final RegExp _svgRoot = RegExp(r'^<svg[\s/>]');
  static final RegExp _svgElement = RegExp(r'<svg[\s/>]');

  /// How much of a file [_looksLikeSvg] reads: an `<svg` further down is not
  /// worth believing, and the check stays cheap on a 4 MB file.
  static const int _svgSniffBytes = 4096;

  /// Whether [bytes] are an SVG document, judged by their first 4 KB only: a
  /// sanity check on what the user picked, not a validation.
  static bool _looksLikeSvg(Uint8List bytes) {
    final head = Uint8List.sublistView(
      bytes,
      0,
      bytes.length < _svgSniffBytes ? bytes.length : _svgSniffBytes,
    );
    final bom =
        head.length >= 3 &&
        head[0] == 0xEF &&
        head[1] == 0xBB &&
        head[2] == 0xBF;
    final text = latin1
        .decode(bom ? Uint8List.sublistView(head, 3) : head, allowInvalid: true)
        .trimLeft();
    return _svgRoot.hasMatch(text) ||
        (text.startsWith('<?xml') && _svgElement.hasMatch(text));
  }
}
