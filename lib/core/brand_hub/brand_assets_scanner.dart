import 'dart:io';

import 'brand_assets.dart';

/// Legge gli asset del brand dalla cartella `identity/` di un progetto.
/// Solo elenco di file: non apre né decodifica niente. I link simbolici non
/// si seguono, perché potrebbero puntare fuori dal progetto.
class BrandAssetsScanner {
  BrandAssetsScanner._();

  static const _root = 'identity';

  /// La lista, letta adesso. Sincrona di proposito: la cartella `identity/` è
  /// poca roba, e i widget test non lasciano passare l'IO asincrona reale.
  static BrandAssets scanNow(String projectPath) {
    if (linkedReason(projectPath) != null) {
      return BrandAssets.fromPaths(const []);
    }
    final dir = Directory(BrandAssets.fileIn(projectPath, _root));
    if (!dir.existsSync()) return BrandAssets.fromPaths(const []);
    final prefix = '$projectPath/${BrandAssets.kitRoot}/';
    final paths = <String>[];
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final full = entity.path;
      if (!full.startsWith(prefix)) continue;
      paths.add(full.substring(prefix.length).replaceAll(r'\', '/'));
    }
    return BrandAssets.fromPaths(paths);
  }

  static Future<BrandAssets> scan(String projectPath) async =>
      scanNow(projectPath);

  /// Why the brand folder cannot be read or written, if a link is in the way:
  /// `.brainiac` or `.brainiac/identity` is a symbolic link. Null when clean.
  static String? linkedReason(String projectPath) {
    final kit = '$projectPath/${BrandAssets.kitRoot}';
    if (FileSystemEntity.typeSync(kit, followLinks: false) ==
        FileSystemEntityType.link) {
      return '${BrandAssets.kitRoot} è un collegamento simbolico';
    }
    final root = BrandAssets.fileIn(projectPath, _root);
    if (FileSystemEntity.typeSync(root, followLinks: false) ==
        FileSystemEntityType.link) {
      return '$_root è un collegamento simbolico';
    }
    return null;
  }
}
