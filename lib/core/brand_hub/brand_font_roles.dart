import 'dart:convert';
import 'dart:io';

import '../services/brand_apply/project_probe.dart' show projectPathHasLink;
import 'brand_assets.dart';
import 'brand_assets_scanner.dart';

/// I ruoli dei font del brand: a quale testo serve quale font, e da dove
/// viene (Google Fonts, di sistema, o un file caricato). La famiglia di ogni
/// ruolo resta in `identity.json`; qui sta la fonte, in `identity/fonts.json`.
enum FontRole {
  display('Titoli'),
  body('Testo'),
  mono('Codice');

  final String label;

  const FontRole(this.label);
}

/// Il ruolo → font. Un ruolo senza voce è «non impostato», non un default
/// inventato.
class BrandFontRoles {
  final Map<FontRole, BrandFont> _byRole;

  const BrandFontRoles([this._byRole = const {}]);

  BrandFont? of(FontRole role) => _byRole[role];

  /// Una copia con [role] impostato a [font], o tolto se è null: gli altri
  /// ruoli restano com'erano.
  BrandFontRoles withRole(FontRole role, BrandFont? font) => BrandFontRoles({
    for (final e in _byRole.entries)
      if (e.key != role) e.key: e.value,
    role: ?font,
  });

  /// Le voci leggibili; quelle rotte si scartano una per una.
  factory BrandFontRoles.fromJson(Object? json) {
    if (json is! Map) return const BrandFontRoles();
    final out = <FontRole, BrandFont>{};
    for (final role in FontRole.values) {
      final font = BrandFont.tryParse(json[role.name]);
      if (font != null) out[role] = font;
    }
    return BrandFontRoles(out);
  }

  /// Solo i ruoli impostati.
  Map<String, Object?> toJson() => {
    for (final e in _byRole.entries) e.key.name: e.value.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is BrandFontRoles &&
      other._byRole.length == _byRole.length &&
      _byRole.entries.every((e) => other._byRole[e.key] == e.value);

  @override
  int get hashCode => Object.hashAllUnordered(
    _byRole.entries.map((e) => Object.hash(e.key, e.value)),
  );
}

/// Legge e scrive `identity/fonts.json`. Un file rotto non si perde: si mette
/// da parte come `fonts.json.bad-<ms>`, poi si riparte vuoti.
class BrandFontRolesStore {
  BrandFontRolesStore._();

  static const _name = 'fonts.json';

  /// Whether the roles file is behind a symbolic link (`.brainiac`, or the
  /// `identity/` folder or the file itself): then it is neither read nor
  /// written, as the identity's own file is not.
  static bool _linked(String projectPath) =>
      BrandAssetsScanner.linkedReason(projectPath) != null ||
      projectPathHasLink(projectPath, 'identity/$_name');

  static BrandFontRoles load(String projectPath) {
    if (_linked(projectPath)) return const BrandFontRoles();
    final file = File(BrandAssets.fileIn(projectPath, 'identity/$_name'));
    if (!file.existsSync()) return const BrandFontRoles();
    try {
      return BrandFontRoles.fromJson(jsonDecode(file.readAsStringSync()));
    } catch (_) {
      file.renameSync(
        '${file.path}.bad-${DateTime.now().millisecondsSinceEpoch}',
      );
      return const BrandFontRoles();
    }
  }

  static void save(String projectPath, BrandFontRoles roles) {
    if (_linked(projectPath)) {
      throw StateError('il file dei font passa da un collegamento simbolico');
    }
    final dir = Directory(BrandAssets.fileIn(projectPath, 'identity'))
      ..createSync(recursive: true);
    File('${dir.path}/$_name').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(roles.toJson()),
    );
  }
}
