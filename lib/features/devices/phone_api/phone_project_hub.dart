import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/services/bookkeeping_io.dart' show isOffLimitsToReaders;
import '../../../core/services/logo_raster.dart';
import '../../ai_assistant/services/outgoing_scrub.dart';
import '../../craft_apps/craft_suite.dart';
import '../../craft_apps/project_craft_link.dart';
import 'phone_session_api.dart' show PhoneApiError;

/// L'«Hub del progetto» del telefono: il riepilogo (`project.overview`),
/// i file in sola lettura (`project.files`) e l'anteprima di un file
/// (`project.file`).
///
/// Il telefono vede solo quello che una persona vede aprendo la cartella:
/// niente file e cartelle nascosti (`.git`, `.brainiac`, `.env…`), niente
/// chiavi (`*.key`, `*.pem`, `key.properties`…), niente link (né seguiti né
/// mostrati), niente dentro `~/.brainiac`. Il percorso che arriva dal
/// telefono è relativo al progetto, a pezzi: ogni pezzo si controlla sul
/// disco senza seguire link, così non si esce dal progetto.
class PhoneProjectHub {
  const PhoneProjectHub({
    this.offLimits = isOffLimitsToReaders,
    this.thumbnail = _thumbnail,
    this.scrub = _scrub,
    this.craftLinks = const ProjectCraftLinkStore(),
  });

  /// Se il PC non legge mai quel percorso (`~/.brainiac` e i segreti).
  final bool Function(String path) offLimits;

  /// Un'immagine rimpicciolita a [maxSide] come PNG; null se non si legge.
  final Future<RasterLogo?> Function(Uint8List bytes, int maxSide) thumbnail;

  /// Il filtro dei testi che escono dal cuore.
  final String Function(String text, String projectPath) scrub;

  final ProjectCraftLinkStore craftLinks;

  /// Le voci di una cartella che arrivano al telefono, al più.
  static const maxEntries = 400;

  /// I file recenti del riepilogo.
  static const recentCount = 8;

  /// Quante voci guarda al più la ricerca dei file recenti.
  static const recentScanBudget = 4000;
  static const recentDepth = 5;

  /// Il testo di un file che il telefono riceve, al più.
  static const maxTextBytes = 16 * 1024;

  /// Un'immagine più grande di così non si apre nemmeno.
  static const maxImageBytes = 25 * 1024 * 1024;

  /// Il lato più lungo dell'anteprima, e il suo tetto in byte.
  static const previewSide = 720;
  static const smallPreviewSide = 420;
  static const maxPreviewBytes = 320 * 1024;

  /// Le cartelle che un progetto creativo ha, nell'ordine del riepilogo.
  static const keyFolders = ['inbox', 'assets', 'exports'];

  /// Le cartelle pesanti e generate che la ricerca dei recenti salta: non
  /// sono il lavoro della persona. Si possono comunque aprire dall'elenco.
  static const _heavyDirs = {
    'node_modules',
    'build',
    'target',
    'dist',
    'Pods',
    'vendor',
    '__pycache__',
    'venv',
    'DerivedData',
  };

  static final _secretName = RegExp(
    r'(\.(key|pem|p12|pfx|jks|keystore|age|gpg|asc|kdbx)$)|'
    r'(^key\.properties$)|(^id_(rsa|dsa|ecdsa|ed25519)(\.pub)?$)|'
    r'(^credentials(\..*)?$)',
    caseSensitive: false,
  );

  static const _imageExt = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'};
  static const _textExt = {
    'md',
    'txt',
    'json',
    'yaml',
    'yml',
    'csv',
    'tsv',
    'toml',
    'ini',
    'xml',
    'svg',
    'html',
    'htm',
    'css',
    'scss',
    'js',
    'mjs',
    'ts',
    'tsx',
    'jsx',
    'dart',
    'py',
    'go',
    'rs',
    'swift',
    'kt',
    'java',
    'c',
    'h',
    'cc',
    'cpp',
    'sh',
    'rb',
    'php',
    'sql',
    'srt',
    'vtt',
    'log',
    'gitignore',
  };

  /// Se il telefono vede [name]: nascosti e chiavi no.
  static bool visibleName(String name) =>
      name.isNotEmpty && !name.startsWith('.') && !_secretName.hasMatch(name);

  /// `image`, `text` o `other`, dall'estensione.
  static String typeOf(String name) {
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    if (_imageExt.contains(ext)) return 'image';
    if (_textExt.contains(ext)) return 'text';
    return 'other';
  }

  /// Il percorso assoluto di [raw] (relativo a [project], `/` fra i pezzi;
  /// vuoto o null = la radice). Rifiuta `badPath` per ogni pezzo vuoto,
  /// `.`/`..`, nascosto o di una chiave, per un link e per ciò che il PC non
  /// legge mai.
  String resolve(String project, Object? raw) {
    if (raw == null || raw == '') return project;
    if (raw is! String ||
        raw.length > 1024 ||
        raw.contains('\\') ||
        raw.contains('\u0000') ||
        raw.startsWith('/')) {
      throw _badPath;
    }
    var path = project;
    for (final part in raw.split('/')) {
      if (part == '.' || part == '..' || !visibleName(part)) throw _badPath;
      path = '$path/$part';
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) throw _notFound;
      if (type == FileSystemEntityType.link) throw _badPath;
    }
    if (offLimits(path)) throw _badPath;
    return path;
  }

  /// `project.files`: le voci di una cartella, cartelle per prime.
  Map<String, Object?> list(String project, Object? rawDir) {
    final dirPath = resolve(project, rawDir);
    if (FileSystemEntity.typeSync(dirPath, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const PhoneApiError('badPath', 'Questa non è una cartella.');
    }
    final dirs = <Map<String, Object?>>[];
    final files = <Map<String, Object?>>[];
    var total = 0;
    try {
      for (final e in Directory(dirPath).listSync(followLinks: false)) {
        final name = e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (!visibleName(name) || e is Link) continue;
        total++;
        final stat = e.statSync();
        if (e is Directory) {
          dirs.add({
            'name': name,
            'kind': 'dir',
            'modifiedAt': _iso(stat.modified),
          });
        } else if (e is File) {
          files.add({
            'name': name,
            'kind': 'file',
            'type': typeOf(name),
            'size': stat.size,
            'modifiedAt': _iso(stat.modified),
          });
        }
      }
    } on FileSystemException {
      throw const PhoneApiError(
        'unreadable',
        'Il computer non riesce a leggere questa cartella.',
      );
    }
    int byName(Map<String, Object?> a, Map<String, Object?> b) =>
        (a['name'] as String).toLowerCase().compareTo(
          (b['name'] as String).toLowerCase(),
        );
    dirs.sort(byName);
    files.sort(byName);
    final entries = [...dirs, ...files];
    return {
      'dir': _relative(project, dirPath),
      'entries': entries.length > maxEntries
          ? entries.sublist(0, maxEntries)
          : entries,
      'truncated': total > maxEntries,
    };
  }

  /// `project.file`: un file con la sua anteprima. Un'immagine arriva
  /// rimpicciolita come PNG, un testo con i primi [maxTextBytes] (filtrati
  /// come ogni testo che esce dal cuore), il resto solo coi suoi dati.
  Future<Map<String, Object?>> preview(String project, Object? raw) async {
    if (raw == null || raw == '') throw _badPath;
    final path = resolve(project, raw);
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const PhoneApiError('badPath', 'Questo non è un file.');
    }
    final file = File(path);
    final stat = file.statSync();
    final name = path.substring(path.lastIndexOf('/') + 1);
    final type = typeOf(name);
    final base = <String, Object?>{
      'path': _relative(project, path),
      'name': name,
      'type': type,
      'size': stat.size,
      'modifiedAt': _iso(stat.modified),
    };
    try {
      if (type == 'image') {
        if (stat.size > maxImageBytes) return {...base, 'tooLarge': true};
        final bytes = await file.readAsBytes();
        var mini = await thumbnail(bytes, previewSide);
        if (mini != null && mini.png.length > maxPreviewBytes) {
          mini = await thumbnail(bytes, smallPreviewSide);
        }
        if (mini == null) return {...base, 'unreadable': true};
        if (mini.png.length > maxPreviewBytes) {
          return {...base, 'tooLarge': true};
        }
        return {
          ...base,
          'image': {
            'contentType': 'image/png',
            'width': mini.width,
            'height': mini.height,
            'base64': base64Encode(mini.png),
          },
        };
      }
      if (type == 'text') {
        final handle = await file.open();
        final Uint8List head;
        try {
          head = await handle.read(maxTextBytes);
        } finally {
          await handle.close();
        }
        if (head.contains(0)) return base;
        final text = utf8.decode(head, allowMalformed: true);
        return {
          ...base,
          'text': scrub(text, project),
          'truncated': stat.size > maxTextBytes,
        };
      }
    } on FileSystemException {
      return {...base, 'unreadable': true};
    }
    return base;
  }

  /// `project.overview`: il riepilogo del progetto per l'Hub. Il nome, il
  /// tipo e la descrizione li mette chi chiama (la scansione del PC).
  Map<String, Object?> overview(String project) {
    final link = craftLinks.read(project);
    return {
      'craftApps': [
        for (final id in link.apps)
          if (_suiteApp(id) case final app?)
            {'id': app.id, 'name': app.name, 'label': app.labelIt},
      ],
      'folders': [
        for (final name in keyFolders)
          if (_folderCount(project, name) case final count?)
            {'name': name, 'files': count},
      ],
      'recent': recent(project),
    };
  }

  /// I file cambiati per ultimi, dalla radice in giù (al più [recentDepth]
  /// livelli e [recentScanBudget] voci), senza nascosti, link e cartelle
  /// generate.
  List<Map<String, Object?>> recent(String project) {
    final found = <(String, FileStat)>[];
    var budget = recentScanBudget;
    void walk(String dir, int depth) {
      if (budget <= 0 || depth > recentDepth) return;
      List<FileSystemEntity> children;
      try {
        children = Directory(dir).listSync(followLinks: false);
      } on FileSystemException {
        return;
      }
      for (final e in children) {
        if (--budget <= 0) return;
        final name = e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (!visibleName(name) || e is Link) continue;
        if (e is Directory) {
          if (_heavyDirs.contains(name) || offLimits(e.path)) continue;
          walk(e.path, depth + 1);
        } else if (e is File) {
          found.add((e.path, e.statSync()));
        }
      }
    }

    walk(project, 1);
    found.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    return [
      for (final (path, stat) in found.take(recentCount))
        {
          'path': _relative(project, path),
          'name': path.substring(path.lastIndexOf('/') + 1),
          'type': typeOf(path),
          'size': stat.size,
          'modifiedAt': _iso(stat.modified),
        },
    ];
  }

  /// Quanti file (fino a 999) ha la cartella [name] del progetto; null se
  /// non c'è o è un link.
  int? _folderCount(String project, String name) {
    final path = '$project/$name';
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return null;
    }
    var count = 0;
    try {
      for (final e in Directory(
        path,
      ).listSync(recursive: true, followLinks: false)) {
        if (e is File && visibleName(e.uri.pathSegments.last)) count++;
        if (count >= 999) break;
      }
    } on FileSystemException {
      return count;
    }
    return count;
  }

  static CraftApp? _suiteApp(String id) {
    for (final app in craftSuite) {
      if (app.id == id) return app;
    }
    return null;
  }

  static String _relative(String project, String path) =>
      path == project ? '' : path.substring(project.length + 1);

  static String _iso(DateTime t) => t.toUtc().toIso8601String();

  static const _badPath = PhoneApiError(
    'badPath',
    'Questo file non si apre dal telefono.',
  );

  static const _notFound = PhoneApiError(
    'notFound',
    'Questo file non c\'è più.',
  );
}

Future<RasterLogo?> _thumbnail(Uint8List bytes, int maxSide) =>
    LogoRaster.decode(bytes, maxSide: maxSide);

String _scrub(String text, String projectPath) =>
    scrubOutgoing(text, projectPath: projectPath);
