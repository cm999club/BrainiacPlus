import 'dart:io';

import 'brand_assets.dart';
import 'brand_assets_editor.dart';
import 'brand_font_roles.dart';

/// «Sostituisci» for a brand file: the new file takes the old one's place in
/// the roles that pointed at it (a font in Titoli, Testo or Codice), and the
/// old file leaves the brand. The order is the safe one: the new file is
/// written, the roles are repointed and saved, and only then the old file is
/// removed. A failure on the way puts the project back as it was.
///
/// The primary logo is not replaced here: it is a copy the identity record
/// (`identity.json`, its path, size and digest) points at, and only the
/// identity editor writes that record. Refused with an [ArgumentError].
class BrandAssetsReplacer {
  BrandAssetsReplacer._();

  static const _primaryLogos = {'identity/logo.png', 'identity/logo.svg'};

  /// Puts [sourcePath] in place of [rel] of the project at [projectPath] and
  /// returns the new file's path, relative to `.brainiac/`.
  ///
  /// [familyOf] gives the family the kit names for a role, when it names one:
  /// it is what the role's font is called from then on, not the old file's.
  static Future<String> replace(
    String projectPath,
    String rel,
    String sourcePath,
    BrandAssetKind kind, {
    String? Function(FontRole role)? familyOf,
  }) async {
    if (_primaryLogos.contains(rel)) {
      throw ArgumentError.value(
        rel,
        'rel',
        'the primary logo changes only from the identity editor',
      );
    }
    final before = BrandFontRolesStore.load(projectPath);
    final roles = [
      for (final role in FontRole.values)
        if (before.of(role)?.file == rel) role,
    ];

    // Refuses an unreadable source before anything is written.
    final newRel = await BrandAssetsEditor.import(
      projectPath: projectPath,
      sourcePath: sourcePath,
      kind: kind,
    );
    final newFile = File(BrandAssets.fileIn(projectPath, newRel));
    try {
      if (roles.isNotEmpty) {
        var next = before;
        for (final role in roles) {
          final font = before.of(role)!;
          next = next.withRole(
            role,
            BrandFont(
              family: familyOf?.call(role) ?? font.family,
              source: font.source,
              file: newRel,
            ),
          );
        }
        BrandFontRolesStore.save(projectPath, next);
      }
      await BrandAssetsEditor.delete(projectPath, rel);
    } catch (_) {
      // The way back: the roles as they were, the new file gone. A save that
      // fails again leaves the old roles file as it is, and says nothing more.
      if (roles.isNotEmpty) {
        try {
          BrandFontRolesStore.save(projectPath, before);
        } catch (_) {}
      }
      try {
        if (newFile.existsSync()) newFile.deleteSync();
      } catch (_) {}
      rethrow;
    }
    return newRel;
  }
}
