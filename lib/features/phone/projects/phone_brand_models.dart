import 'dart:convert';
import 'dart:typed_data';

import '../../ai_assistant/services/project_identity_service.dart';

/// Il brand di un progetto come lo manda il computer (`project.brand`, o
/// `project.identity` da un computer più vecchio: allora si guarda soltanto).
class PhoneBrandData {
  const PhoneBrandData({
    required this.identity,
    this.rev,
    this.canEdit = false,
    this.unreadable = false,
    this.applied = 'nothing',
    this.logos = const PhoneBrandFiles(),
    this.graphics = const PhoneBrandFiles(),
    this.fonts = const PhoneBrandFiles(),
    this.complete = true,
  });

  final ProjectIdentity? identity;

  /// Quale versione del file si è letta: torna al computer a ogni modifica.
  final String? rev;
  final bool canEdit;
  final bool unreadable;
  final String applied;
  final PhoneBrandFiles logos;
  final PhoneBrandFiles graphics;
  final PhoneBrandFiles fonts;

  /// Falso da un computer che non conosce `project.brand`: i file non si sanno.
  final bool complete;

  static PhoneBrandData fromJson(Map<String, Object?> raw) => PhoneBrandData(
    identity: phoneBrandIdentity(raw['identity']),
    rev: raw['rev'] as String?,
    canEdit: raw['canEdit'] == true && raw['unreadable'] != true,
    unreadable: raw['unreadable'] == true,
    applied: raw['applied']?.toString() ?? 'nothing',
    logos: PhoneBrandFiles.fromJson(raw['logos']),
    graphics: PhoneBrandFiles.fromJson(raw['graphics']),
    fonts: PhoneBrandFiles.fromJson(raw['fonts']),
  );

  /// La risposta di `project.identity`.
  static PhoneBrandData older(Map<String, Object?> raw) => PhoneBrandData(
    identity: phoneBrandIdentity(raw['identity']),
    complete: false,
  );
}

/// Un file del brand: il percorso che il computer riconosce, e il nome.
class PhoneBrandFile {
  const PhoneBrandFile(this.path, this.name, {this.main = false});

  final String path;
  final String name;

  /// Il logo principale.
  final bool main;
}

class PhoneBrandFiles {
  const PhoneBrandFiles({this.count = 0, this.files = const []});

  /// Quanti sono sul computer: [files] può averne di meno.
  final int count;
  final List<PhoneBrandFile> files;

  static PhoneBrandFiles fromJson(Object? raw) {
    if (raw is! Map || raw['files'] is! List) return const PhoneBrandFiles();
    final files = [
      for (final f in raw['files'] as List)
        if (f is Map && f['path'] is String && f['name'] is String)
          PhoneBrandFile(
            f['path'] as String,
            f['name'] as String,
            main: f['main'] == true,
          ),
    ];
    return PhoneBrandFiles(
      count: (raw['count'] as num?)?.toInt() ?? files.length,
      files: files,
    );
  }
}

/// L'identità dal JSON del computer. Null senza un nome o un colore primario
/// valido; un colore che manca prende quello che il primario suggerisce.
ProjectIdentity? phoneBrandIdentity(Object? raw) {
  if (raw is! Map) return null;
  final name = raw['name'], primary = _color(raw['primary']);
  if (name is! String || name.isEmpty || primary == null) return null;
  final base = ProjectIdentity.defaults(name: name, primary: primary);
  final colors = raw['colors'], fonts = raw['fonts'], logo = raw['logo'];
  SchemePair pair(String key, SchemePair old) {
    final p = colors is Map ? colors[key] : null;
    if (p is! Map) return old;
    return SchemePair(
      light: _color(p['light']) ?? old.light,
      dark: _color(p['dark']) ?? old.dark,
    );
  }

  String? font(String key) {
    final f = fonts is Map ? fonts[key] : null;
    return f is String && f.isNotEmpty ? f : null;
  }

  final png = logo is Map && logo['png'] == true;
  final svg = logo is Map && logo['svg'] == true;
  return base.copyWith(
    tagline: raw['tagline']?.toString() ?? '',
    secondary: _color(raw['secondary']),
    accent: _color(raw['accent']),
    schemes: ColorSchemes.values.asNameMap()['${raw['schemes']}'],
    background: pair('background', base.background),
    surface: pair('surface', base.surface),
    text: pair('text', base.text),
    fonts: IdentityFonts(
      display: font('display'),
      body: font('body'),
      mono: font('mono'),
    ),
    logo: png || svg
        ? IdentityLogo(
            png: png ? 'identity/logo.png' : null,
            svg: svg ? 'identity/logo.svg' : null,
          )
        : null,
  );
}

BrandColor? _color(Object? raw) =>
    raw is String ? BrandColor.tryParse(raw) : null;

/// Quello che [now] ha di diverso da [before], come lo vuole
/// `project.brand.set`: solo i campi toccati, così una modifica fatta intanto
/// sul computer a un altro campo resta. Vuoto: niente da mandare.
Map<String, Object?> phoneBrandChanges(
  ProjectIdentity? before,
  ProjectIdentity now,
) {
  final b = before;
  Map<String, Object?>? pair(SchemePair? old, SchemePair p) {
    final changed = {
      if (old?.light != p.light) 'light': p.light.hex,
      if (old?.dark != p.dark) 'dark': p.dark.hex,
    };
    return changed.isEmpty ? null : changed;
  }

  final colors = {
    'background': ?pair(b?.background, now.background),
    'surface': ?pair(b?.surface, now.surface),
    'text': ?pair(b?.text, now.text),
  };
  final fonts = {
    if (b?.fonts.display != now.fonts.display) 'display': now.fonts.display,
    if (b?.fonts.body != now.fonts.body) 'body': now.fonts.body,
    if (b?.fonts.mono != now.fonts.mono) 'mono': now.fonts.mono,
  };
  return {
    if (b?.name != now.name.trim()) 'name': now.name.trim(),
    if ((b?.tagline ?? '') != now.tagline.trim()) 'tagline': now.tagline.trim(),
    if (b?.primary != now.primary) 'primary': now.primary.hex,
    if (b == null || b.secondary != now.secondary)
      'secondary': now.secondary?.hex,
    if (b == null || b.accent != now.accent) 'accent': now.accent?.hex,
    if (b == null || b.schemes != now.schemes) 'schemes': now.schemes.name,
    if (colors.isNotEmpty) 'colors': colors,
    if (fonts.isNotEmpty) 'fonts': fonts,
  };
}

/// [changes] (di [phoneBrandChanges]) sopra [on], che il computer ha cambiato
/// intanto: quello che si vede mentre il nuovo salvataggio parte.
ProjectIdentity phoneBrandMerged(ProjectIdentity on, Map changes) {
  final colors = changes['colors'], fonts = changes['fonts'];
  SchemePair pair(String key, SchemePair old) {
    final p = colors is Map ? colors[key] : null;
    return SchemePair(
      light: _color(p is Map ? p['light'] : null) ?? old.light,
      dark: _color(p is Map ? p['dark'] : null) ?? old.dark,
    );
  }

  String? font(String key, String? old) =>
      fonts is Map && fonts.containsKey(key) ? fonts[key] as String? : old;

  return on.copyWith(
    name: changes['name'] as String?,
    tagline: changes['tagline'] as String?,
    primary: _color(changes['primary']),
    secondary: changes.containsKey('secondary')
        ? _color(changes['secondary'])
        : on.secondary,
    accent: changes.containsKey('accent')
        ? _color(changes['accent'])
        : on.accent,
    schemes: ColorSchemes.values.asNameMap()['${changes['schemes']}'],
    background: pair('background', on.background),
    surface: pair('surface', on.surface),
    text: pair('text', on.text),
    fonts: IdentityFonts(
      display: font('display', on.fonts.display),
      body: font('body', on.fonts.body),
      mono: font('mono', on.fonts.mono),
    ),
  );
}

/// Un'immagine del brand mandata dal computer; null se manca o non si legge.
Uint8List? phoneBrandImage(Map<String, Object?> result) {
  final image = result['image'];
  if (image is! Map || image['base64'] is! String) return null;
  try {
    return base64Decode(image['base64'] as String);
  } on FormatException {
    return null;
  }
}
