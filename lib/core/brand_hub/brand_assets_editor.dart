import 'dart:io';

import 'package:path/path.dart' as p;

import '../services/bookkeeping_io.dart';
import '../services/posix_fd.dart';
import '../services/brand_apply/project_probe.dart' show safeProjectPath;
import 'brand_assets.dart';
import 'brand_assets_scanner.dart';

/// Modifica degli asset del brand (piano 2026-11-15, hub in modifica): importa,
/// imposta il logo principale, elimina. Lavora solo dentro `identity/` del
/// progetto, e solo su file del tipo giusto: un file di codice non si tocca
/// mai da qui. I link simbolici non si seguono, né in ingresso né in uscita.
/// Test seam, `debug…` like `debugTrustedBinDirs` (a guard test scans lib):
/// called after a kit source passed its checks and before it is opened; a
/// test swaps a folder of the path for a link here.
void Function(String sourcePath)? debugBrandBeforeSourceOpen;

/// Called by `import` right after the picked file passed its plain-file
/// check: a test swaps the file for a link here.
void Function(String sourcePath)? debugBrandAfterPickCheck;

/// Like [debugBrandBeforeSourceOpen], between the open and the read.
void Function(String sourcePath)? debugBrandAfterSourceOpen;

class BrandAssetsEditor {
  BrandAssetsEditor._();

  static const _folderOf = {
    BrandAssetKind.logo: 'identity/logos',
    BrandAssetKind.graphic: 'identity/graphics',
    BrandAssetKind.font: 'identity/fonts',
  };

  /// Copia [sourcePath] nella cartella del suo [kind] e dà il percorso relativo
  /// nuovo. Il nome è ripulito; se è già preso ne prende un numero, mai
  /// sovrascrive. Un file di tipo sbagliato o un link è rifiutato, prima di
  /// creare alcunché.
  static Future<String> import({
    required String projectPath,
    required String sourcePath,
    required BrandAssetKind kind,
  }) async {
    if (BrandAssetsScanner.linkedReason(projectPath) != null) {
      throw ArgumentError.value(
        projectPath,
        'projectPath',
        BrandAssetsScanner.linkedReason(projectPath),
      );
    }
    final folder = _folderOf[kind];
    if (folder == null) {
      throw ArgumentError.value(kind, 'kind', 'not an importable kind');
    }
    if (FileSystemEntity.typeSync(sourcePath, followLinks: false) !=
        FileSystemEntityType.file) {
      throw ArgumentError.value(sourcePath, 'sourcePath', 'not a plain file');
    }
    debugBrandAfterPickCheck?.call(sourcePath);
    final name = _cleanName(sourcePath);
    final candidate = 'identity/${folder.split('/').last}/$name';
    if (BrandAssets.classify(candidate) != kind) {
      throw ArgumentError.value(
        sourcePath,
        'sourcePath',
        'not a ${kind.name} file',
      );
    }
    // Before anything is made: a linked `identity/graphics` would put the
    // folder, and the copy, wherever the link points.
    _checked(projectPath, '$folder/$name');
    final dir = Directory(BrandAssets.fileIn(projectPath, folder))
      ..createSync(recursive: true);
    final rel = _freeName(dir, name, folder);
    writeBookkeepingBytes(
      BrandAssets.fileIn(projectPath, rel),
      _readInside(projectPath, sourcePath, picked: true),
    );
    return rel;
  }

  /// Fa del logo-variante [variantPath] il logo principale: lo copia in
  /// `identity/logo.<ext>`. La variante resta dov'è.
  static Future<void> makePrimary(
    String projectPath,
    String variantPath,
  ) async {
    if (BrandAssets.classify(variantPath) != BrandAssetKind.logo ||
        !variantPath.startsWith('identity/logos/')) {
      throw ArgumentError.value(
        variantPath,
        'variantPath',
        'not a logo variant',
      );
    }
    final ext = variantPath.split('.').last;
    final from = _inside(projectPath, variantPath);
    final to = _checked(projectPath, 'identity/logo.$ext');
    writeBookkeepingBytes(to, _readInside(projectPath, from.path));
  }

  /// Tiene il logo principale [rel] fra le varianti, prima che un altro ne
  /// prenda il posto; niente se una variante è già uguale.
  static Future<void> keepPrimary(String projectPath, String rel) async {
    final from = _inside(projectPath, rel);
    final bytes = _readInside(projectPath, from.path);
    for (final other in BrandAssetsScanner.scanNow(projectPath).logos) {
      if (other == rel) continue;
      final file = _inside(projectPath, other);
      if (file.lengthSync() == bytes.length &&
          _same(file.readAsBytesSync(), bytes)) {
        return;
      }
    }
    await import(
      projectPath: projectPath,
      sourcePath: from.path,
      kind: BrandAssetKind.logo,
    );
  }

  static bool _same(List<int> a, List<int> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Toglie un file del brand. Un percorso fuori da `identity/`, o di un tipo
  /// che non è del brand, è rifiutato.
  static Future<void> delete(String projectPath, String rel) async {
    if (BrandAssets.classify(rel) == BrandAssetKind.other) {
      throw ArgumentError.value(rel, 'rel', 'not a brand file');
    }
    _inside(projectPath, rel).deleteSync();
  }

  /// Il file di [rel] dentro il progetto, se è un file vero e non un link.
  static File _inside(String projectPath, String rel) {
    final file = File(BrandAssets.fileIn(projectPath, rel));
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw ArgumentError.value(rel, 'rel', 'not a plain file in the project');
    }
    _checked(projectPath, rel);
    return file;
  }

  /// The path of [rel] (of the kit) inside the project, or an
  /// [ArgumentError] when it, or a folder on the way, is a link, or it lies
  /// outside the project: a link planted in a project can point anywhere.
  static String _checked(String projectPath, String rel) =>
      safeProjectPath(projectPath, '${BrandAssets.kitRoot}/$rel') ??
      (throw ArgumentError.value(rel, 'rel', 'goes through a link'));

  /// The bytes of [path], read through ONE descriptor, and judged from where
  /// that descriptor really points, never from a second lookup of the name:
  /// no real path, or one inside the app's own state (`~/.brainiac`), is
  /// refused for every file; a kit source, and a [picked] file whose path
  /// lies under the project, must really be inside it. Only the person's
  /// own pick outside the project may come from anywhere else.
  static List<int> _readInside(
    String projectPath,
    String path, {
    bool picked = false,
  }) {
    final root = Directory(projectPath).resolveSymbolicLinksSync();
    final lexicalRoot = p.normalize(p.absolute(projectPath));
    final mustBeInside =
        !picked ||
        p.isWithin(lexicalRoot, p.normalize(p.absolute(path))) ||
        p.isWithin(root, p.normalize(p.absolute(path)));
    if (!posixFdSupported) {
      final real = File(path).resolveSymbolicLinksSync();
      if (isOffLimitsToReaders(real) ||
          (mustBeInside && !p.isWithin(root, real))) {
        throw ArgumentError.value(path, 'path', 'outside the project');
      }
      return File(path).readAsBytesSync();
    }
    debugBrandBeforeSourceOpen?.call(path);
    final fd = openFd(path, oRdonly | oCloexec);
    try {
      debugBrandAfterSourceOpen?.call(path);
      final real = fdRealPath(fd);
      if (real == null ||
          isOffLimitsToReaders(real) ||
          (mustBeInside && !p.isWithin(root, real))) {
        throw ArgumentError.value(path, 'path', 'outside the project');
      }
      return readAllFd(fd, path);
    } finally {
      closeFd(fd);
    }
  }

  /// Il nome del file pulito: solo lettere, cifre, `-` e `.` per l'estensione.
  static String _cleanName(String path) {
    final base = p.basename(path);
    final dot = base.lastIndexOf('.');
    final stem = dot <= 0 ? base : base.substring(0, dot);
    final ext = dot <= 0 ? '' : base.substring(dot + 1).toLowerCase();
    final cleanStem = stem
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final safeStem = cleanStem.isEmpty ? 'asset' : cleanStem;
    final safeExt = ext.replaceAll(RegExp(r'[^a-z0-9]'), '');
    return safeExt.isEmpty ? safeStem : '$safeStem.$safeExt';
  }

  /// Il primo nome libero in [dir]: `name`, poi `stem-2.ext`, `stem-3.ext`…
  static String _freeName(Directory dir, String name, String folder) {
    final dot = name.lastIndexOf('.');
    final stem = dot < 0 ? name : name.substring(0, dot);
    final ext = dot < 0 ? '' : name.substring(dot);
    var candidate = name;
    var n = 2;
    while (File('${dir.path}/$candidate').existsSync()) {
      candidate = '$stem-$n$ext';
      n++;
    }
    return '$folder/$candidate';
  }
}
