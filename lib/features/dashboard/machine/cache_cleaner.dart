import 'dart:io';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Una cartella della cache, col suo peso in byte.
class CacheEntry {
  final String name;
  final String path;
  final int bytes;

  const CacheEntry({
    required this.name,
    required this.path,
    required this.bytes,
  });
}

/// L'esito di [CacheCleaner.clear]: fatto, con quanto spazio è tornato, o
/// rifiutato con il motivo.
class CacheClearResult {
  final bool ok;
  final int freedBytes;
  final String? error;

  const CacheClearResult.done(this.freedBytes) : ok = true, error = null;

  const CacheClearResult.refused(this.error) : ok = false, freedBytes = 0;
}

/// Dove i programmi della persona tengono la cache: su un Mac
/// `~/Library/Caches` (`~/.cache` lì è quasi vuota), altrove `~/.cache`.
String cacheFolderOf(HostOs os, {required String home}) =>
    os == HostOs.macos ? '$home/Library/Caches' : '$home/.cache';

/// Le cartelle della cache dell'utente ([cacheFolderOf]), per svuotarle
/// una alla volta.
///
/// Regole, tutte qui e tutte testate:
/// - si elencano solo le cartelle vere figlie della cache: un file no, un
///   symlink no (non lo si segue né lo si svuota);
/// - si cancella solo una figlia diretta della cache, mai la cache stessa,
///   mai un percorso con `..` o fuori da essa;
/// - la cancellazione passa da `dart:io`, senza shell: nessun nome di
///   cartella finisce in un comando.
class CacheCleaner {
  final Directory root;

  const CacheCleaner(this.root);

  /// La cache dell'utente che esegue l'app.
  factory CacheCleaner.home() => CacheCleaner(
    Directory(
      cacheFolderOf(
        hostOsFrom(Platform.operatingSystem),
        home: userHomeDir() ?? '',
      ),
    ),
  );

  /// Le cartelle figlie della cache, la più pesante per prima.
  Future<List<CacheEntry>> list({int limit = 12}) async {
    if (!await root.exists()) return const [];
    final found = <CacheEntry>[];
    await for (final entity in root.list(followLinks: false)) {
      // `list` dà Link per i symlink: `is Directory` li esclude.
      if (entity is! Directory) continue;
      found.add(
        CacheEntry(
          name: _nameOf(entity.path),
          path: entity.path,
          bytes: await _sizeOf(entity),
        ),
      );
    }
    found.sort((a, b) => b.bytes.compareTo(a.bytes));
    return found.length <= limit ? found : found.sublist(0, limit);
  }

  /// Cancella una cartella della cache. Rifiuta tutto ciò che non è una
  /// figlia diretta e vera della cache.
  Future<CacheClearResult> clear(CacheEntry entry) async {
    final path = entry.path;
    final rootPath = root.path;
    if (entry.name.isEmpty ||
        _hasDotSegments(path) ||
        _parentOf(path) != rootPath) {
      return const CacheClearResult.refused('Non è una cartella della cache.');
    }
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.directory) {
      return const CacheClearResult.refused(
        'Non è una cartella vera: un link o un file non si svuota da qui.',
      );
    }
    final dir = Directory(path);
    final freed = await _sizeOf(dir);
    try {
      await dir.delete(recursive: true);
    } on FileSystemException catch (e) {
      return CacheClearResult.refused(
        '${e.message} ${e.osError?.message ?? ''}'.trim(),
      );
    }
    return CacheClearResult.done(freed);
  }

  /// Somma i file sotto [dir] senza seguire i link. Un file illeggibile
  /// non ferma il conto: pesa zero.
  static Future<int> _sizeOf(Directory dir) async {
    var total = 0;
    try {
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {
            // Illeggibile: non pesa.
          }
        }
      }
    } catch (_) {
      // Cartella che sparisce o non si può leggere: quello che si è contato
      // resta.
    }
    return total;
  }

  static String _nameOf(String path) =>
      path.substring(path.lastIndexOf('/') + 1);

  static String _parentOf(String path) {
    final i = path.lastIndexOf('/');
    return i <= 0 ? '/' : path.substring(0, i);
  }

  static bool _hasDotSegments(String path) =>
      path.split('/').any((s) => s == '..' || s == '.');
}
