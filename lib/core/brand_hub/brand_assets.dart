/// Gli asset del brand di un progetto (piano 2026-11-15, hub del brand):
/// loghi, grafiche e font, letti come percorsi relativi alla radice del
/// progetto. Dart puro: nessun file si legge qui, lo fa lo scanner.
///
/// Il logo principale resta `identity/logo.png` (o `.svg`), per compatibilità
/// con `brand_apply`. Le varianti stanno in `identity/logos/`, le grafiche in
/// `identity/graphics/`, i font caricati in `identity/fonts/`.
library;

enum BrandAssetKind { logo, graphic, font, other }

enum FontSource { google, uploaded, system }

class BrandAssets {
  /// La cartella del Kit: gli asset del brand stanno in `.brainiac/identity/`,
  /// e i loro percorsi sono relativi a `.brainiac/`, come in `ProjectIdentity`.
  static const kitRoot = '.brainiac';

  /// Il file di [rel] (relativo a `.brainiac/`) dentro il progetto.
  static String fileIn(String projectPath, String rel) =>
      '$projectPath/$kitRoot/$rel';

  static const _logoRoot = 'identity/logos/';
  static const _graphicRoot = 'identity/graphics/';
  static const _fontRoot = 'identity/fonts/';
  static const _primaryLogos = ['identity/logo.png', 'identity/logo.svg'];

  static const _logoExt = {'png', 'svg'};
  static const _graphicExt = {'png', 'svg', 'jpg', 'jpeg', 'webp'};
  static const _fontExt = {'ttf', 'otf', 'woff', 'woff2'};

  final List<String> logos;
  final List<String> graphics;
  final List<String> fonts;

  const BrandAssets._({
    required this.logos,
    required this.graphics,
    required this.fonts,
  });

  /// Il logo principale: `logo.png`, altrimenti `logo.svg`, altrimenti nessuno.
  String? get primaryLogo {
    for (final p in _primaryLogos) {
      if (logos.contains(p)) return p;
    }
    return null;
  }

  /// Raggruppa [paths]: ordinati, senza doppioni, senza i file che non sono
  /// asset del brand.
  factory BrandAssets.fromPaths(Iterable<String> paths) {
    final logos = <String>{};
    final graphics = <String>{};
    final fonts = <String>{};
    for (final p in paths) {
      switch (classify(p)) {
        case BrandAssetKind.logo:
          logos.add(p);
        case BrandAssetKind.graphic:
          graphics.add(p);
        case BrandAssetKind.font:
          fonts.add(p);
        case BrandAssetKind.other:
          break;
      }
    }
    List<String> sorted(Set<String> s) => s.toList()..sort();
    return BrandAssets._(
      logos: sorted(logos),
      graphics: sorted(graphics),
      fonts: sorted(fonts),
    );
  }

  /// Che cosa è il file [path] (relativo alla radice del progetto).
  static BrandAssetKind classify(String path) {
    if (!_isSafe(path)) return BrandAssetKind.other;
    final ext = _ext(path);
    if (_primaryLogos.contains(path)) {
      return _logoExt.contains(ext)
          ? BrandAssetKind.logo
          : BrandAssetKind.other;
    }
    if (path.startsWith(_logoRoot) && _logoExt.contains(ext)) {
      return BrandAssetKind.logo;
    }
    if (path.startsWith(_graphicRoot) && _graphicExt.contains(ext)) {
      return BrandAssetKind.graphic;
    }
    if (path.startsWith(_fontRoot) && _fontExt.contains(ext)) {
      return BrandAssetKind.font;
    }
    return BrandAssetKind.other;
  }

  /// Un percorso del progetto: relativo, con `/`, senza salire di cartella.
  static bool _isSafe(String path) =>
      path.isNotEmpty &&
      !path.contains('\\') &&
      !path.startsWith('/') &&
      !path.split('/').contains('..');

  static String _ext(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot < path.lastIndexOf('/')) return '';
    return path.substring(dot + 1).toLowerCase();
  }
}

/// Un font del progetto. Un font Google o di sistema si identifica per la
/// famiglia; uno caricato ha il file in `identity/fonts/`.
class BrandFont {
  static const int maxFamilyChars = 60;

  final String family;
  final FontSource source;
  final String? file;

  const BrandFont({required this.family, required this.source, this.file});

  /// La voce di `identity.json`, o null se è rotta: niente si indovina.
  static BrandFont? tryParse(Object? json) {
    if (json is! Map) return null;
    final family = json['family'];
    if (family is! String) return null;
    final name = family.trim();
    if (name.isEmpty || name.length > maxFamilyChars) return null;
    final source = switch (json['source']) {
      'google' => FontSource.google,
      'uploaded' => FontSource.uploaded,
      'system' => FontSource.system,
      _ => null,
    };
    if (source == null) return null;
    final file = json['file'];
    if (source == FontSource.uploaded) {
      if (file is! String || !BrandAssets.classify(file).isFont) return null;
      return BrandFont(family: name, source: source, file: file);
    }
    return BrandFont(family: name, source: source);
  }

  Map<String, Object?> toJson() => {
    'family': family,
    'source': source.name,
    'file': ?file,
  };

  @override
  bool operator ==(Object other) =>
      other is BrandFont &&
      other.family == family &&
      other.source == source &&
      other.file == file;

  @override
  int get hashCode => Object.hash(family, source, file);
}

extension on BrandAssetKind {
  bool get isFont => this == BrandAssetKind.font;
}
