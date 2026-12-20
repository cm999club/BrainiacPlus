import 'dart:convert';
import 'dart:io';

import 'phone_session_client.dart';

/// Una fotografia dello schermo dell'app: PNG e misura in pixel.
typedef PhoneScreenShot = ({List<int> png, int width, int height});

/// Quello che l'agente del PC può fare **sul telefono**: dire chi è,
/// elencare, leggere e scrivere file dentro una cartella sola, la privata
/// dell'app. Nessuna shell, nessun file condiviso, nessun permesso Android
/// nuovo.
///
/// Ogni percorso arriva da fuori (dal modello, che legge pagine web) e non
/// è fidato: relativo, senza `..`, e anche dopo aver risolto i collegamenti
/// simbolici deve restare dentro la cartella.
///
/// Solo per la persona al computer (Impostazioni → Telefoni, mai offerto al
/// modello): `phone.screen`, la fotografia dello schermo **dell'app**, e i
/// dettagli del telefono in `phone.info`. Ogni fotografia chiamata lo dice
/// sul telefono ([onScreenWatched]).
class PhoneToolHost {
  PhoneToolHost({
    required Future<Directory> Function() root,
    Future<String?> Function()? deviceName,
    Future<Map<String, String>> Function()? details,
    Future<PhoneScreenShot?> Function(int width)? captureScreen,
    this.onScreenWatched,
  }) : _root = root,
       _deviceName = deviceName,
       _details = details,
       _captureScreen = captureScreen;

  final Future<Directory> Function() _root;
  final Future<String?> Function()? _deviceName;
  final Future<Map<String, String>> Function()? _details;
  final Future<PhoneScreenShot?> Function(int width)? _captureScreen;

  /// Chiamato a ogni fotografia data al computer, perché il telefono lo
  /// mostri.
  final void Function()? onScreenWatched;

  /// Larghezze che il computer può chiedere per lo schermo, in pixel.
  static const minScreenWidth = 160;
  static const maxScreenWidth = 540;

  static const maxReadChars = 100000;
  static const maxWriteChars = 200000;
  static const maxListEntries = 200;
  static const _maxCountedFiles = 5000;

  Future<Map<String, Object?>> handle(
    String method,
    Map<String, Object?> params,
  ) async {
    switch (method) {
      case 'phone.info':
        return _info();
      case 'phone.list':
        return _list(params['path']);
      case 'phone.read':
        return _read(params['path']);
      case 'phone.write':
        return _write(params['path'], params['content']);
      case 'phone.screen':
        return _screen(params['width']);
      default:
        throw PhoneApiException(
          'unknownMethod',
          'Il telefono non conosce «$method».',
        );
    }
  }

  Future<Directory> _workspace() async {
    final dir = await _root();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  Future<Map<String, Object?>> _info() async {
    final dir = await _workspace();
    var files = 0;
    try {
      for (final e in dir.listSync(recursive: true, followLinks: false)) {
        if (e is File && ++files >= _maxCountedFiles) break;
      }
    } catch (_) {}
    return {
      'name': await _deviceName?.call() ?? 'telefono',
      'platform': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
      // Dice dove lavora, non il percorso vero: il modello non ne ha bisogno.
      'workspace': 'cartella privata dell\'app',
      'files': files,
      if (_details != null) 'details': await _safeDetails(),
    };
  }

  Future<Map<String, String>> _safeDetails() async {
    try {
      return await _details!();
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, Object?>> _screen(Object? rawWidth) async {
    final capture = _captureScreen;
    if (capture == null) {
      throw const PhoneApiException(
        'noScreen',
        'Questo telefono non mostra il suo schermo.',
      );
    }
    final width = (rawWidth is num ? rawWidth.round() : 360).clamp(
      minScreenWidth,
      maxScreenWidth,
    );
    final shot = await capture(width);
    if (shot == null) {
      throw const PhoneApiException(
        'noScreen',
        'Lo schermo del telefono non è pronto: riprova fra un momento.',
      );
    }
    onScreenWatched?.call();
    return {
      'png': base64Encode(shot.png),
      'width': shot.width,
      'height': shot.height,
    };
  }

  Future<Map<String, Object?>> _list(Object? raw) async {
    final root = await _workspace();
    final dir = raw == null || (raw is String && raw.trim().isEmpty)
        ? root
        : Directory(await _resolve(root, raw));
    final type = FileSystemEntity.typeSync(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      throw const PhoneApiException('notFound', 'Cartella non trovata.');
    }
    if (type != FileSystemEntityType.directory) {
      throw const PhoneApiException('notADir', 'Questo non è una cartella.');
    }
    final entries = <Map<String, Object?>>[];
    var truncated = false;
    final all = dir.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final e in all) {
      if (e is Link) continue;
      if (entries.length >= maxListEntries) {
        truncated = true;
        break;
      }
      final name = e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      entries.add(
        e is Directory
            ? {'name': name, 'type': 'dir'}
            : {'name': name, 'type': 'file', 'size': (e as File).lengthSync()},
      );
    }
    return {'entries': entries, if (truncated) 'truncated': true};
  }

  Future<Map<String, Object?>> _read(Object? raw) async {
    final root = await _workspace();
    final path = await _resolve(root, raw, mustName: true);
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      throw const PhoneApiException('notFound', 'File non trovato.');
    }
    if (type != FileSystemEntityType.file) {
      throw const PhoneApiException('notAFile', 'Questo non è un file.');
    }
    final file = File(path);
    final length = file.lengthSync();
    // Fino a 4 byte per carattere: poi si taglia ai caratteri.
    final cap = maxReadChars * 4;
    final raf = file.openSync();
    final List<int> bytes;
    try {
      bytes = raf.readSync(length > cap ? cap : length);
    } finally {
      raf.closeSync();
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    final truncated = length > cap || text.length > maxReadChars;
    return {
      'path': _display(raw as String),
      'content': text.length > maxReadChars
          ? text.substring(0, maxReadChars)
          : text,
      'truncated': truncated,
    };
  }

  Future<Map<String, Object?>> _write(Object? rawPath, Object? content) async {
    final root = await _workspace();
    final path = await _resolve(root, rawPath, mustName: true);
    if (content is! String) {
      throw const PhoneApiException('badText', 'Il contenuto non è testo.');
    }
    if (content.length > maxWriteChars) {
      throw const PhoneApiException(
        'tooLarge',
        'Il file è troppo grande per il telefono.',
      );
    }
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.directory) {
      throw const PhoneApiException('notAFile', 'Questo è una cartella.');
    }
    final file = File(path);
    file.parent.createSync(recursive: true);
    final bytes = utf8.encode(content);
    file.writeAsBytesSync(bytes);
    return {'path': _display(rawPath as String), 'bytes': bytes.length};
  }

  String _display(String raw) => _segments(raw)!.join('/');

  /// I segmenti puliti di un percorso relativo, o null se non lo è.
  List<String>? _segments(Object? raw) {
    if (raw is! String) return null;
    if (raw.contains('\u0000') || raw.contains('\\') || raw.startsWith('/')) {
      return null;
    }
    final out = <String>[];
    for (final part in raw.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') return null;
      out.add(part);
    }
    return out;
  }

  /// Il percorso assoluto dentro [root], o `badPath`. Anche dopo i
  /// collegamenti simbolici deve restarci: si controlla il più vicino
  /// antenato che esiste.
  Future<String> _resolve(
    Directory root,
    Object? raw, {
    bool mustName = false,
  }) async {
    final parts = _segments(raw);
    if (parts == null || (mustName && parts.isEmpty)) {
      throw const PhoneApiException(
        'badPath',
        'Percorso non valido: dev\'essere relativo alla cartella dell\'app.',
      );
    }
    final rootReal = root.resolveSymbolicLinksSync();
    final candidate = [rootReal, ...parts].join(Platform.pathSeparator);
    var probe = candidate;
    while (FileSystemEntity.typeSync(probe, followLinks: false) ==
        FileSystemEntityType.notFound) {
      final cut = probe.lastIndexOf(Platform.pathSeparator);
      if (cut <= 0) break;
      probe = probe.substring(0, cut);
    }
    final real = FileSystemEntity.isLinkSync(probe)
        ? Link(probe).resolveSymbolicLinksSync()
        : Directory(probe).existsSync()
        ? Directory(probe).resolveSymbolicLinksSync()
        : File(probe).resolveSymbolicLinksSync();
    final inside =
        real == rootReal ||
        real.startsWith('$rootReal${Platform.pathSeparator}');
    if (!inside) {
      throw const PhoneApiException(
        'badPath',
        'Percorso fuori dalla cartella dell\'app.',
      );
    }
    return candidate;
  }
}
