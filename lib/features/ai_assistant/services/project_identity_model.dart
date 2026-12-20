import 'dart:convert';

import '../../../core/theme/primary_palette.dart';

// The identity as data: colours, logo, fonts, the ledger of what the Kit has
// applied, and the parser that refuses anything that is not one. Pure Dart,
// no `dart:ui` and no Flutter — the MCP server compiles this file, and it
// composes the same identity block as the app. What needs the engine (a
// `Color`, decoding a logo) lives in `project_identity_service.dart`.

/// A brand colour: `#RRGGBB`, always uppercase. Built only through
/// [tryParse] / [BrandColor.new] / [BrandColor.fromRgb], so a value of this
/// type is always well-formed. Pure Dart: the `Color` it can be turned into
/// (`color`) and made from (`brandColorFromColor`) belong to the `dart:ui`
/// face, `project_identity_service.dart`.
class BrandColor {
  /// `#RRGGBB`, uppercase.
  final String hex;

  const BrandColor._(this.hex);

  /// [hex] normalised; throws [FormatException] when it is not `#RRGGBB`.
  factory BrandColor(String hex) =>
      tryParse(hex) ?? (throw FormatException('Not a #RRGGBB colour', hex));

  /// The colour `0xRRGGBB`; anything above the low 24 bits (an alpha byte)
  /// is dropped.
  factory BrandColor.fromRgb(int argb) {
    final rgb = argb & 0xFFFFFF;
    return BrandColor._(
      '#${rgb.toRadixString(16).toUpperCase().padLeft(6, '0')}',
    );
  }

  static final RegExp _pattern = RegExp(r'^#[0-9a-fA-F]{6}$');

  /// `#RRGGBB` in either case (normalised to uppercase); null for anything
  /// else — `#FFF`, a name, no `#`, surrounding spaces, null.
  static BrandColor? tryParse(String? value) =>
      value != null && _pattern.hasMatch(value)
      ? BrandColor._(value.toUpperCase())
      : null;

  /// The colour as `0xRRGGBB`.
  int get rgb => int.parse(hex.substring(1), radix: 16);

  @override
  bool operator ==(Object other) => other is BrandColor && other.hex == hex;

  @override
  int get hashCode => hex.hashCode;

  @override
  String toString() => hex;
}

/// A colour for each scheme.
class SchemePair {
  final BrandColor light;
  final BrandColor dark;

  const SchemePair({required this.light, required this.dark});

  Map<String, dynamic> _toJson() => {'light': light.hex, 'dark': dark.hex};

  @override
  bool operator ==(Object other) =>
      other is SchemePair && other.light == light && other.dark == dark;

  @override
  int get hashCode => Object.hash(light, dark);
}

/// Which colour schemes the project ships.
enum ColorSchemes { both, light, dark }

/// The two formats a project's logo is stored in; it may have both.
enum LogoKind { png, svg }

/// The project's logo as files under `.brainiac/identity/`: paths relative to
/// `.brainiac/`. The PNG (canonical: the one that can be resized and read for
/// colours) and the SVG (kept verbatim, for the places that take vectors) are
/// independent and may both be present; saving or removing one leaves the
/// other as it is.
class IdentityLogo {
  final String? png;
  final String? svg;

  /// Pixel size of the PNG; null without one. The SVG is never decoded.
  final int? width;
  final int? height;

  /// FNV-1a 32 bit, 8 lowercase hex characters, of the stored PNG's bytes.
  /// It tells two logos apart when path and size are the same, so a swapped
  /// PNG makes the fingerprints that consume the logo stale. Null for a logo
  /// not written by the Kit (a hand-edited identity).
  final String? pngDigest;

  /// The same for the stored SVG's bytes.
  final String? svgDigest;

  /// True only for the sentinel `ProjectIdentity.copyWith` uses to tell
  /// «keep» from «clear».
  final bool _keep;

  const IdentityLogo({
    this.png,
    this.svg,
    this.width,
    this.height,
    this.pngDigest,
    this.svgDigest,
  }) : _keep = false;

  const IdentityLogo._keepSentinel()
    : png = null,
      svg = null,
      width = null,
      height = null,
      pngDigest = null,
      svgDigest = null,
      _keep = true;

  /// A copy with the given fields replaced; left out (null) means kept. To
  /// drop a format with its size and digest, use [without].
  IdentityLogo copyWith({
    String? png,
    String? svg,
    int? width,
    int? height,
    String? pngDigest,
    String? svgDigest,
  }) => IdentityLogo(
    png: png ?? this.png,
    svg: svg ?? this.svg,
    width: width ?? this.width,
    height: height ?? this.height,
    pngDigest: pngDigest ?? this.pngDigest,
    svgDigest: svgDigest ?? this.svgDigest,
  );

  /// This logo without [kind]: for the PNG, its path, size and digest; for
  /// the SVG, its path and digest. Null when nothing is left.
  IdentityLogo? without(LogoKind kind) {
    final rest = switch (kind) {
      LogoKind.png => IdentityLogo(svg: svg, svgDigest: svgDigest),
      LogoKind.svg => IdentityLogo(
        png: png,
        width: width,
        height: height,
        pngDigest: pngDigest,
      ),
    };
    return rest.png == null && rest.svg == null ? null : rest;
  }

  /// Each digest is written only when there is one: an identity without them
  /// reads and writes exactly the shape of the Kit spec §1.
  Map<String, dynamic> _toJson() => {
    'png': png,
    'svg': svg,
    'width': width,
    'height': height,
    if (pngDigest != null) 'pngDigest': pngDigest,
    if (svgDigest != null) 'svgDigest': svgDigest,
  };

  @override
  bool operator ==(Object other) =>
      other is IdentityLogo &&
      other.png == png &&
      other.svg == svg &&
      other.width == width &&
      other.height == height &&
      other.pngDigest == pngDigest &&
      other.svgDigest == svgDigest;

  @override
  int get hashCode =>
      Object.hash(png, svg, width, height, pngDigest, svgDigest);
}

/// Font family names only; the font files are the user's to add.
class IdentityFonts {
  final String? display;
  final String? body;
  final String? mono;

  const IdentityFonts({this.display, this.body, this.mono});

  bool get isEmpty => display == null && body == null && mono == null;

  Map<String, dynamic> _toJson() => {
    'display': display,
    'body': body,
    'mono': mono,
  };

  @override
  bool operator ==(Object other) =>
      other is IdentityFonts &&
      other.display == display &&
      other.body == body &&
      other.mono == mono;

  @override
  int get hashCode => Object.hash(display, body, mono);
}

/// The identity fields each generator consumes, by generator id. A change to
/// a field a generator does not consume leaves its fingerprint — and so its
/// «applied» ledger entry — alone: a new accent colour makes the theme stale,
/// not the icons. Field names: `name`, `tagline`, `logo` (both formats with
/// their sizes and digests), `logoPng` (the PNG's path alone), `colors` (all
/// six), `primary`, `schemes`, `fonts`. An id missing here hashes everything.
///
/// The README takes `logoPng`: its region names the PNG by its path and never
/// shows the SVG, so a swapped PNG, a new size or an SVG added or removed do
/// not touch it — and a README the user edited since stays «salto».
///
/// Each list is what the generator's files depend on, no more (the property
/// test in generators_test.dart holds every entry to it): flutter.icons
/// paints the maskable icons on the primary and writes the name in the web
/// manifest; Vite's Apple touch icon and Next's apple-icon sit on the
/// primary; the other web icons are the logo alone.
const Map<String, List<String>> identityFieldsByGenerator = {
  'readme': ['name', 'tagline', 'logoPng', 'colors'],
  'flutter.theme': _themeFields,
  'flutter.icons': ['logo', 'primary', 'name'],
  'vite.tokens': _themeFields,
  'vite.icons': _paddedIconFields,
  'next.tokens': _themeFields,
  'next.icons': _paddedIconFields,
  'astro.tokens': _themeFields,
  'astro.icons': _logoOnly,
  'static.tokens': _themeFields,
  'static.icons': _logoOnly,
  'wxt.icons': _logoOnly,
};

const List<String> _themeFields = ['colors', 'schemes', 'fonts'];
const List<String> _paddedIconFields = ['logo', 'primary'];
const List<String> _logoOnly = ['logo'];
const List<String> _allFields = [
  'name',
  'tagline',
  'logo',
  'colors',
  'schemes',
  'fonts',
];

/// Where each tokens generator writes its file, relative to the project: what
/// `identityBlock` tells the agent to use once the ledger says it was applied.
///
/// `next.tokens` is the default only: Next's `brand.css` goes in the App
/// Router folder, which is the root `app/` when the project has one
/// (`nextAppDir`). [ProjectIdentityService.tokenFileOf] gives the real path.
const Map<String, String> identityTokenFiles = {
  'flutter.theme': 'lib/brand/brand_tokens.dart',
  'vite.tokens': 'src/brand/tokens.css',
  'next.tokens': 'src/app/brand.css',
  'astro.tokens': 'src/styles/brand.css',
  'static.tokens': 'css/brand.css',
};

/// A project's brand identity: what it is called, how it looks, what it has
/// already been applied to. The immutable value behind
/// `.brainiac/identity.json`; JSON shape and limits in the Kit spec §1.
class ProjectIdentity {
  /// 1–60 characters.
  final String name;

  /// 0–80 characters.
  final String tagline;
  final IdentityLogo? logo;
  final BrandColor primary;
  final BrandColor? secondary;
  final BrandColor? accent;
  final SchemePair background;
  final SchemePair surface;
  final SchemePair text;
  final ColorSchemes schemes;
  final IdentityFonts fonts;

  /// `{generatorId: fingerprint}` of what the Kit has written to the project.
  final Map<String, String> applied;

  /// When the Kit last saved it (UTC); null for an identity not yet saved.
  final DateTime? updatedAt;

  static const int maxNameChars = 60;
  static const int maxTaglineChars = 80;

  ProjectIdentity({
    required this.name,
    this.tagline = '',
    this.logo,
    required this.primary,
    this.secondary,
    this.accent,
    required this.background,
    required this.surface,
    required this.text,
    this.schemes = ColorSchemes.both,
    this.fonts = const IdentityFonts(),
    Map<String, String> applied = const {},
    this.updatedAt,
  }) : applied = Map.unmodifiable(applied);

  static const IdentityLogo _keepLogo = IdentityLogo._keepSentinel();
  static const BrandColor _keepColor = BrandColor._('#KEEP');

  /// A fresh identity for [name]: the six colours derived from [primary] with
  /// the rules of `derivePrimaryPalette` (what `suggestFromPrimary` applies to
  /// an existing identity), both schemes, no logo, no fonts.
  static ProjectIdentity defaults({
    required String name,
    required BrandColor primary,
  }) {
    final p = derivePrimaryPalette(primary.rgb);
    return ProjectIdentity(
      name: name,
      primary: primary,
      secondary: BrandColor.fromRgb(p.secondary),
      accent: BrandColor.fromRgb(p.accent),
      background: SchemePair(
        light: BrandColor.fromRgb(p.backgroundLight),
        dark: BrandColor.fromRgb(p.backgroundDark),
      ),
      surface: SchemePair(
        light: BrandColor.fromRgb(p.surfaceLight),
        dark: BrandColor.fromRgb(p.surfaceDark),
      ),
      text: SchemePair(
        light: BrandColor.fromRgb(p.textLight),
        dark: BrandColor.fromRgb(p.textDark),
      ),
    );
  }

  /// A copy with the given fields replaced. Left out means kept; for the
  /// three optional pieces — [logo], [secondary], [accent] — an explicit
  /// `null` clears them. [updatedAt] cannot be cleared: saving stamps it.
  ProjectIdentity copyWith({
    String? name,
    String? tagline,
    IdentityLogo? logo = _keepLogo,
    BrandColor? primary,
    BrandColor? secondary = _keepColor,
    BrandColor? accent = _keepColor,
    SchemePair? background,
    SchemePair? surface,
    SchemePair? text,
    ColorSchemes? schemes,
    IdentityFonts? fonts,
    Map<String, String>? applied,
    DateTime? updatedAt,
  }) => ProjectIdentity(
    name: name ?? this.name,
    tagline: tagline ?? this.tagline,
    logo: (logo?._keep ?? false) ? this.logo : logo,
    primary: primary ?? this.primary,
    secondary: identical(secondary, _keepColor) ? this.secondary : secondary,
    accent: identical(accent, _keepColor) ? this.accent : accent,
    background: background ?? this.background,
    surface: surface ?? this.surface,
    text: text ?? this.text,
    schemes: schemes ?? this.schemes,
    fonts: fonts ?? this.fonts,
    applied: applied ?? this.applied,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'schema': 1,
    'name': name,
    'tagline': tagline,
    'logo': logo?._toJson(),
    'colors': {
      'primary': primary.hex,
      'secondary': secondary?.hex,
      'accent': accent?.hex,
      'background': background._toJson(),
      'surface': surface._toJson(),
      'text': text._toJson(),
    },
    'schemes': schemes.name,
    'fonts': fonts._toJson(),
    'applied': Map<String, String>.of(applied),
    'updatedAt': updatedAt == null ? null : _iso(updatedAt!),
  };

  /// `2026-10-18T10:22:00Z`: UTC, no fraction unless there is one.
  static String _iso(DateTime t) {
    final u = t.toUtc();
    if (u.millisecond != 0 || u.microsecond != 0) return u.toIso8601String();
    String two(int n) => n.toString().padLeft(2, '0');
    final year = u.year.toString().padLeft(4, '0');
    return '$year-${two(u.month)}-${two(u.day)}T'
        '${two(u.hour)}:${two(u.minute)}:${two(u.second)}Z';
  }

  /// Defensive parse: the identity [json] describes, or null when it is not
  /// one — schema other than 1, a malformed colour, a name or tagline over
  /// the limit, anything of the wrong type. Never a half identity. Missing
  /// optional pieces (tagline, logo, secondary, accent, fonts, applied,
  /// updatedAt, schemes) take their defaults; `name`, `primary` and the three
  /// colour pairs are required.
  static ProjectIdentity? tryFromJson(Object? json) {
    try {
      return _parse(json);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static Never _bad(String why) => throw FormatException(why);

  static Map<String, dynamic> _object(Object? v, String what) {
    if (v is Map) return Map<String, dynamic>.from(v);
    _bad('$what is not an object');
  }

  static ProjectIdentity _parse(Object? json) {
    final root = _object(json, 'identity');
    if (root['schema'] is! int || root['schema'] != 1) _bad('schema');

    final name = root['name'];
    if (name is! String ||
        name.trim().isEmpty ||
        name.runes.length > maxNameChars) {
      _bad('name');
    }
    final tagline = root['tagline'] ?? '';
    if (tagline is! String || tagline.runes.length > maxTaglineChars) {
      _bad('tagline');
    }

    final colors = _object(root['colors'], 'colors');
    BrandColor color(Object? v) {
      final c = v is String ? BrandColor.tryParse(v) : null;
      return c ?? _bad('colour $v');
    }

    BrandColor? optionalColor(Object? v) => v == null ? null : color(v);
    SchemePair pair(Object? v, String what) {
      final m = _object(v, what);
      return SchemePair(light: color(m['light']), dark: color(m['dark']));
    }

    final schemesRaw = root['schemes'];
    final schemes = schemesRaw == null
        ? ColorSchemes.both
        : ColorSchemes.values.firstWhere(
            (s) => s.name == schemesRaw,
            orElse: () => _bad('schemes'),
          );

    final appliedRaw = root['applied'];
    final applied = <String, String>{};
    if (appliedRaw != null) {
      for (final entry in _object(appliedRaw, 'applied').entries) {
        final v = entry.value;
        if (entry.key.isEmpty || v is! String) _bad('applied');
        applied[entry.key] = v;
      }
    }

    final updatedRaw = root['updatedAt'];
    DateTime? updatedAt;
    if (updatedRaw != null) {
      updatedAt = updatedRaw is String ? DateTime.tryParse(updatedRaw) : null;
      if (updatedAt == null) _bad('updatedAt');
      updatedAt = updatedAt.toUtc();
    }

    return ProjectIdentity(
      name: name,
      tagline: tagline,
      logo: _parseLogo(root['logo']),
      primary: color(colors['primary']),
      secondary: optionalColor(colors['secondary']),
      accent: optionalColor(colors['accent']),
      background: pair(colors['background'], 'background'),
      surface: pair(colors['surface'], 'surface'),
      text: pair(colors['text'], 'text'),
      schemes: schemes,
      fonts: _parseFonts(root['fonts']),
      applied: applied,
      updatedAt: updatedAt,
    );
  }

  // The logo files live in `.brainiac/identity/` and nowhere else: a path
  // that could climb out of it would let a hand-edited (or agent-proposed)
  // file make the Kit read or delete something that is not the logo.
  static final RegExp _pngPath = RegExp(r'^identity/[A-Za-z0-9._-]+\.png$');
  static final RegExp _svgPath = RegExp(r'^identity/[A-Za-z0-9._-]+\.svg$');
  static final RegExp _digest = RegExp(r'^[0-9a-f]{8}$');

  static IdentityLogo? _parseLogo(Object? v) {
    if (v == null) return null;
    final m = _object(v, 'logo');
    String? path(Object? p, RegExp pattern) {
      if (p == null) return null;
      if (p is String && pattern.hasMatch(p)) return p;
      _bad('logo path $p');
    }

    int? size(Object? n) {
      if (n == null) return null;
      if (n is int && n > 0) return n;
      _bad('logo size $n');
    }

    String? digest(Object? d) {
      if (d == null) return null;
      if (d is String && _digest.hasMatch(d)) return d;
      _bad('logo digest $d');
    }

    final logo = IdentityLogo(
      png: path(m['png'], _pngPath),
      svg: path(m['svg'], _svgPath),
      width: size(m['width']),
      height: size(m['height']),
      pngDigest: digest(m['pngDigest']),
      svgDigest: digest(m['svgDigest']),
    );
    return logo.png == null && logo.svg == null ? null : logo;
  }

  // Family names end up quoted in generated source (`fontFamily: '…'`, CSS
  // `font-family`), so nothing that could close the quote or the statement.
  static final RegExp _familyName = RegExp(
    r'''^[^\x00-\x1F\x7F"'`\\$<>{};]+$''',
  );

  static IdentityFonts _parseFonts(Object? v) {
    if (v == null) return const IdentityFonts();
    final m = _object(v, 'fonts');
    String? family(Object? f) {
      if (f == null) return null;
      if (f is! String) _bad('font $f');
      final trimmed = f.trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.runes.length > 60 || !_familyName.hasMatch(trimmed)) {
        _bad('font $f');
      }
      return trimmed;
    }

    return IdentityFonts(
      display: family(m['display']),
      body: family(m['body']),
      mono: family(m['mono']),
    );
  }

  /// FNV-1a 32 bit, as 8 lowercase hex characters, of the fields generator
  /// [generatorId] consumes (see [identityFieldsByGenerator]); an unknown id
  /// hashes everything that describes the brand (not the ledger or the
  /// timestamp, which change on every apply and save).
  ///
  /// `logo` counts with its paths, size and both digests, so swapping the
  /// PNG, or the SVG, for another of the same size makes the generators that
  /// consume the logo stale, and only those; `logoPng` is the PNG's path
  /// alone (the README's).
  String fingerprintFor(String generatorId) {
    final json = toJson();
    final values = <String, Object?>{
      'name': name,
      'tagline': tagline,
      'logo': json['logo'],
      'logoPng': logo?.png,
      'colors': json['colors'],
      'primary': primary.hex,
      'schemes': schemes.name,
      'fonts': json['fonts'],
    };
    final fields = identityFieldsByGenerator[generatorId] ?? _allFields;
    final parts = <String, Object?>{for (final f in fields) f: values[f]};
    return fnv1a32Hex(utf8.encode(jsonEncode(parts)));
  }

  @override
  bool operator ==(Object other) =>
      other is ProjectIdentity &&
      jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// FNV-1a 32 of [bytes], 8 lowercase hex characters — the same algorithm as
/// `ProjectSourcesService.idFor`, which feeds it the UTF-8 bytes of a text.
String fnv1a32Hex(List<int> bytes) {
  var h = 0x811c9dc5;
  for (final b in bytes) {
    h ^= b;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(8, '0');
}
