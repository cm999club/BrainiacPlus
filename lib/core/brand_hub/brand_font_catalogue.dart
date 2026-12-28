import 'brand_font_roles.dart';

/// Families offered while a name is being typed, and three pairs ready to
/// take. All of them are on Google Fonts under an open licence; the app only
/// writes their names: it downloads nothing.
abstract final class BrandFontCatalogue {
  static const _sans = [
    'Archivo',
    'Barlow',
    'DM Sans',
    'Figtree',
    'IBM Plex Sans',
    'Inter',
    'Lato',
    'Lexend',
    'Manrope',
    'Montserrat',
    'Noto Sans',
    'Nunito',
    'Open Sans',
    'Outfit',
    'Plus Jakarta Sans',
    'Poppins',
    'Public Sans',
    'Raleway',
    'Roboto',
    'Rubik',
    'Sora',
    'Source Sans 3',
    'Space Grotesk',
    'Syne',
    'Urbanist',
    'Work Sans',
  ];
  static const _serif = [
    'Bitter',
    'Cormorant Garamond',
    'DM Serif Display',
    'EB Garamond',
    'Fraunces',
    'Instrument Serif',
    'Libre Baskerville',
    'Lora',
    'Merriweather',
    'Playfair Display',
    'Source Serif 4',
  ];
  static const _mono = [
    'DM Mono',
    'Fira Code',
    'IBM Plex Mono',
    'Inconsolata',
    'JetBrains Mono',
    'Roboto Mono',
    'Source Code Pro',
    'Space Mono',
    'Ubuntu Mono',
  ];

  static List<String> forRole(FontRole role) => switch (role) {
    FontRole.mono => _mono,
    FontRole.display => [..._sans, ..._serif],
    FontRole.body => [..._sans, ..._serif],
  };

  /// What [typed] may be the beginning of: names that start with it first,
  /// then those with a word that does. Nothing for a name already whole.
  static List<String> suggest(FontRole role, String typed, {int max = 6}) {
    final all = forRole(role);
    final q = typed.trim().toLowerCase();
    if (all.any((f) => f.toLowerCase() == q)) return const [];
    final starts = [
      for (final f in all)
        if (f.toLowerCase().startsWith(q)) f,
    ];
    final words = [
      for (final f in all)
        if (!starts.contains(f) && f.toLowerCase().contains(' $q')) f,
    ];
    return [...starts, ...words].take(max).toList();
  }

  static const pairings = [
    BrandFontPairing('modern', 'Space Grotesk', 'Inter', 'JetBrains Mono'),
    BrandFontPairing('elegant', 'Playfair Display', 'Lora', 'DM Mono'),
    BrandFontPairing('friendly', 'Poppins', 'Nunito', 'Fira Code'),
  ];
}

/// Three families that go together: titles, text and code.
class BrandFontPairing {
  const BrandFontPairing(this.id, this.display, this.body, this.mono);

  final String id;
  final String display;
  final String body;
  final String mono;
}
