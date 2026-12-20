import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../model_catalog_entry.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

// One file of a ComfyUI recipe, fetched from Hugging Face (spec
// 2026-11-20-images-settings, «Scaricamenti»): pinned to a revision,
// checked by size and SHA-256, resumed with Range, renamed into place only
// when whole. Redirects are followed by hand: https on port 443, to
// huggingface.co or a name under .hf.co, at most five. No token, no
// cookie, nothing about the machine; a signed CDN address never reaches a
// message (they name hosts only).
//
// The bytes never go into the models folder while they arrive: ComfyUI's
// container mounts it and runs code (custom nodes) as the same user, so
// between a check and a write it could put a link there, and an open would
// write through it into any file of the user. The `.part` waits in the
// app's own folder, which the container does not mount; the models folder
// gets the file only by a rename, which replaces a name and never writes
// through a link.

/// One request of a fetch, as the transport sends it.
class HfRequest {
  const HfRequest({required this.url, this.rangeStart, required this.headers});

  final Uri url;

  /// Where a resumed download starts again; null for the whole file.
  final int? rangeStart;

  /// Exactly what goes on the wire: `User-Agent`, `Accept-Encoding` and,
  /// when resuming, `Range`.
  final Map<String, String> headers;
}

/// One answer, with its body not read yet.
class HfResponse {
  HfResponse({
    required this.status,
    this.location,
    this.contentRange,
    this.contentLength,
    Stream<List<int>>? body,
    Future<void> Function()? onClose,
  }) : body = body ?? const Stream<List<int>>.empty(),
       _onClose = onClose;

  final int status;

  /// The `Location` header, as sent (it may be relative).
  final Uri? location;

  /// The `Content-Range` header of a 206.
  final String? contentRange;

  /// Null when the server does not say.
  final int? contentLength;
  final Stream<List<int>> body;
  Future<void> Function()? _onClose;

  /// Lets the connection go, whether the body was read or not. Once.
  Future<void> close() async {
    final close = _onClose;
    _onClose = null;
    if (close == null) return;
    try {
      await close();
    } catch (_) {
      // Already closed, or never opened: nothing to let go.
    }
  }
}

/// The transport: opens [HfRequest.url] without following redirects. The
/// default speaks `dart:io`; the tests script Hugging Face with a fake.
typedef HfOpen = Future<HfResponse> Function(HfRequest request);

/// Why a fetch stopped.
enum HfFailureKind {
  refusedRedirect,
  insecureRedirect,
  tooManyRedirects,
  http,
  network,
  hashMismatch,
  oversize,
  wrongRange,
  conflict,
  unsafePath,
  cancelled,

  /// The finished file could not be renamed into the models folder (a
  /// models folder on another disk than the app's downloads folder).
  notMoved,
}

/// A fetch that did not end with the file in place; [message] is Italian
/// and names hosts, never an address.
class HfDownloadFailure implements Exception {
  const HfDownloadFailure(this.kind, this.message);

  final HfFailureKind kind;
  final String message;

  /// The `.part` stays and «Riprova» starts again from where it stopped.
  bool get resumable =>
      kind == HfFailureKind.network ||
      kind == HfFailureKind.http ||
      kind == HfFailureKind.cancelled;

  @override
  String toString() => message;
}

/// How a fetch that worked ended.
enum HfFetchResult { downloaded, alreadyThere }

/// «Annulla» for a fetch under way: the connection closes at once and the
/// `.part` stays.
class HfCancel {
  bool _cancelled = false;
  final _listeners = <void Function()>[];

  bool get cancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in List.of(_listeners)) {
      listener();
    }
  }

  void _listen(void Function() listener) => _listeners.add(listener);

  void _forget(void Function() listener) => _listeners.remove(listener);
}

/// Receives the one digest a chunked SHA-256 produces.
class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// The body carried more than the catalog's size.
class _TooBig implements Exception {
  const _TooBig();
}

/// Fetches recipe files from Hugging Face into ComfyUI's models folder.
class HfFileDownloader {
  HfFileDownloader({
    HfOpen? open,
    this.idle = const Duration(seconds: 60),
    String? home,
    String? partsDir,
  }) : _open = open,
       home = home ?? userHomeDir() ?? '/',
       partsDir = partsDir ?? defaultPartsDir(home);

  final HfOpen? _open;

  /// How long the server may send nothing before the fetch counts as
  /// interrupted.
  final Duration idle;

  /// Links are looked for from here down: every component strictly below
  /// it (below `/` when the root lies outside it).
  final String home;

  /// Where a file waits while it downloads ([partOf]): the app's own
  /// folder, out of reach of ComfyUI's container.
  final String partsDir;

  /// `~/.brainiac/downloads`. It must sit on the disk of the models
  /// folder: the finished file reaches it by a rename.
  static String defaultPartsDir([String? home]) =>
      p.join(home ?? userHomeDir() ?? '/', '.brainiac', 'downloads');

  /// The `.part` of [file], named by its SHA-256: a file two recipes share
  /// has one.
  String partOf(ModelFile file) => p.join(partsDir, '${file.sha256}.part');

  static const userAgent = 'BrainiacPlus';
  static const maxRedirects = 5;
  static const _redirects = {301, 302, 303, 307, 308};

  static final _hex40 = RegExp(r'^[0-9a-f]{40}$');
  static final _hex64 = RegExp(r'^[0-9a-f]{64}$');

  static const _cancelled = HfDownloadFailure(
    HfFailureKind.cancelled,
    'Scaricamento annullato',
  );

  /// Why [file] may not be written under [root], or null when it may: its
  /// destination must stay inside [root] (no absolute part, no `..`), in a
  /// models folder, with a `.safetensors` or `.gguf` name and no control
  /// character in its name or folder ([hasControlCharacter]); [root] must
  /// be a real folder that exists (the app never creates it); and no
  /// component from below [home] down to the file may be a link.
  static String? unsafeDestination(
    String root,
    ModelFile file, {
    String? home,
  }) {
    if (hasControlCharacter(file.folder) || hasControlCharacter(file.path)) {
      return controlCharacterRefusal;
    }
    final name = file.fileName;
    final escapes =
        "Il percorso di $name esce dalla cartella dei modelli: non lo scarico";
    for (final part in [file.folder, file.path]) {
      if (part.isEmpty ||
          part.contains('\\') ||
          p.posix.isAbsolute(part) ||
          part.split('/').any((s) => s.isEmpty || s == '.' || s == '..')) {
        return escapes;
      }
    }
    if (!allowedModelFolders.contains(file.folder)) {
      return 'La cartella ${file.folder} non è una cartella di modelli: non '
          'lo scarico';
    }
    if (!allowedModelExtensions.contains(p.extension(file.path))) {
      return 'Scarico solo file .safetensors o .gguf, non $name';
    }
    if (!p.isAbsolute(root)) {
      return "La cartella dei modelli dev'essere un percorso assoluto: $root";
    }
    final base = p.normalize(root);
    final dest = p.normalize(p.join(base, file.folder, file.path));
    if (!p.isWithin(base, dest)) return escapes;

    final from = p.normalize(home ?? userHomeDir() ?? '/');
    final top = p.isWithin(from, base) ? from : p.rootPrefix(base);
    var at = top;
    for (final segment in p.split(p.relative(dest, from: top))) {
      at = p.join(at, segment);
      final type = FileSystemEntity.typeSync(at, followLinks: false);
      if (type == FileSystemEntityType.link) {
        return "C'è un link simbolico sulla strada ($at): la app non lo segue";
      }
      if (type == FileSystemEntityType.notFound) {
        // Nothing below a missing folder exists; the root must, though.
        if (at == base || p.isWithin(at, base)) {
          return 'Manca la cartella dei modelli di ComfyUI: $base';
        }
        break;
      }
      if (at == base && type != FileSystemEntityType.directory) {
        return 'La cartella dei modelli di ComfyUI non è una cartella: $base';
      }
    }
    return null;
  }

  /// Why [file]'s `.part` may not be written in [partsDir], or null when
  /// it may: no component from below [home] down to the `.part` may be a
  /// link, the folders on the way must be folders, and the `.part` a plain
  /// file when it is there.
  static String? unsafePart(String partsDir, ModelFile file, {String? home}) {
    final base = p.normalize(partsDir);
    if (!p.isAbsolute(base)) {
      return "La cartella degli scaricamenti dev'essere un percorso assoluto: "
          '$base';
    }
    final part = p.join(base, '${file.sha256}.part');
    final from = p.normalize(home ?? userHomeDir() ?? '/');
    final top = p.isWithin(from, base) ? from : p.rootPrefix(base);
    var at = top;
    for (final segment in p.split(p.relative(part, from: top))) {
      at = p.join(at, segment);
      final type = FileSystemEntity.typeSync(at, followLinks: false);
      if (type == FileSystemEntityType.link) {
        return "C'è un link simbolico sulla strada ($at): la app non lo segue";
      }
      if (type == FileSystemEntityType.notFound) break;
      final wanted = at == part
          ? FileSystemEntityType.file
          : FileSystemEntityType.directory;
      if (type != wanted) return 'Non è quello che dovrebbe essere: $at';
    }
    return null;
  }

  /// The bytes of [file] already in its `.part`, waiting for «Riprova»; 0
  /// when there is none, when it is not a plain file, or when it is longer
  /// than the file (the next try throws it away).
  int partialBytes(ModelFile file) {
    final part = partOf(file);
    try {
      if (FileSystemEntity.typeSync(part, followLinks: false) !=
          FileSystemEntityType.file) {
        return 0;
      }
      final length = File(part).lengthSync();
      return length <= file.bytes ? length : 0;
    } on FileSystemException {
      return 0;
    }
  }

  /// What [file] still needs from the network: nothing when its
  /// destination under [root] already has its size, else its size less
  /// what waits in its `.part`. The disk check counts this, not the whole
  /// file: the bytes of a `.part` already take room on the disk.
  int bytesToFetch(ModelFile file, {required String root}) {
    final dest = p.normalize(p.join(p.normalize(root), file.folder, file.path));
    try {
      if (FileSystemEntity.typeSync(dest, followLinks: false) ==
              FileSystemEntityType.file &&
          File(dest).lengthSync() == file.bytes) {
        return 0;
      }
    } on FileSystemException {
      // Unreadable: counted as missing.
    }
    return file.bytes - partialBytes(file);
  }

  /// Removes [file]'s `.part`, if any: a link there goes as a link, its
  /// target untouched. Never throws.
  void deletePart(ModelFile file) => _deletePart(partOf(file));

  /// Whether [path] is [file] itself: a plain file (never read through a
  /// link) with its size and its SHA-256.
  static Future<bool> _isTheFile(
    String path,
    ModelFile file,
    HfCancel? cancel,
  ) async =>
      FileSystemEntity.typeSync(path, followLinks: false) ==
          FileSystemEntityType.file &&
      File(path).lengthSync() == file.bytes &&
      await _sha256Of(path, file.bytes, cancel) == file.sha256;

  /// [unsafePart] as a failure.
  void _checkPart(ModelFile file) {
    final unsafe = unsafePart(partsDir, file, home: home);
    if (unsafe != null) {
      throw HfDownloadFailure(HfFailureKind.unsafePath, unsafe);
    }
  }

  /// Fetches [file] into `root/folder/path`.
  ///
  /// Nothing is asked before every check of [unsafeDestination] and
  /// [unsafePart] passes. A file already there with the same size and
  /// SHA-256 needs no network; a different one is never overwritten. The
  /// bytes go to the `.part` in [partsDir] ([partOf]); one left by an
  /// earlier try resumes with Range. Once whole and verified, the
  /// destination is checked again and the `.part` renamed into it.
  /// [onProgress] hears the bytes on disk out of the catalog's. Throws
  /// [HfDownloadFailure].
  Future<HfFetchResult> fetch(
    ModelFile file, {
    required String root,
    void Function(int done, int total)? onProgress,
    HfCancel? cancel,
  }) async {
    if (cancel?.cancelled ?? false) throw _cancelled;
    if (!_hex40.hasMatch(file.revision) ||
        !_hex64.hasMatch(file.sha256) ||
        file.bytes <= 0) {
      throw HfDownloadFailure(
        HfFailureKind.unsafePath,
        '${file.fileName} non è fissato a una revisione e a uno SHA-256: '
        'non lo scarico',
      );
    }
    final unsafe = unsafeDestination(root, file, home: home);
    if (unsafe != null) {
      throw HfDownloadFailure(HfFailureKind.unsafePath, unsafe);
    }
    final dest = p.normalize(p.join(p.normalize(root), file.folder, file.path));
    final part = partOf(file);

    final there = FileSystemEntity.typeSync(dest, followLinks: false);
    if (there != FileSystemEntityType.notFound) {
      if (there == FileSystemEntityType.file &&
          File(dest).lengthSync() == file.bytes) {
        // On the disk at its size: done, while its hash is checked (a
        // minute for 11 GB), rather than a bar left at 0 %.
        onProgress?.call(file.bytes, file.bytes);
      }
      if (await _isTheFile(dest, file, cancel)) {
        // It came some other way: a .part left for it is of no use.
        deletePart(file);
        return HfFetchResult.alreadyThere;
      }
      throw _conflict(file);
    }

    // The folders under the root are made only now, and looked at again.
    Directory(p.dirname(dest)).createSync(recursive: true);
    final unsafeNow = unsafeDestination(root, file, home: home);
    if (unsafeNow != null) {
      throw HfDownloadFailure(HfFailureKind.unsafePath, unsafeNow);
    }
    // The app's downloads folder too: looked at before it is made, and
    // after.
    _checkPart(file);
    Directory(partsDir).createSync(recursive: true);
    _checkPart(file);

    final partFile = File(part);
    var have = partFile.existsSync() ? partFile.lengthSync() : 0;
    if (have > file.bytes) {
      partFile.deleteSync();
      have = 0;
    }

    final open = _open;
    HttpClient? client;
    void closeClient() => client?.close(force: true);
    if (open == null) {
      client = HttpClient()
        ..autoUncompress = false
        ..userAgent = userAgent
        ..connectionTimeout = idle;
      cancel?._listen(closeClient);
    }
    try {
      return await _fetchFrom(
        open ?? _ioOpen(client!),
        file,
        root: root,
        dest: dest,
        part: part,
        have: have,
        onProgress: onProgress,
        cancel: cancel,
      );
    } finally {
      cancel?._forget(closeClient);
      closeClient();
    }
  }

  Future<HfFetchResult> _fetchFrom(
    HfOpen open,
    ModelFile file, {
    required String root,
    required String dest,
    required String part,
    required int have,
    required void Function(int done, int total)? onProgress,
    required HfCancel? cancel,
  }) async {
    final headers = {
      'User-Agent': userAgent,
      'Accept-Encoding': 'identity',
      if (have > 0) 'Range': 'bytes=$have-',
    };
    var url = file.url;
    var hops = 0;
    HfResponse response;
    while (true) {
      if (cancel?.cancelled ?? false) throw _cancelled;
      final request = HfRequest(
        url: url,
        rangeStart: have > 0 ? have : null,
        headers: headers,
      );
      try {
        response = await _orCancel(open(request).timeout(idle), cancel);
      } on HfDownloadFailure {
        rethrow;
      } catch (_) {
        if (cancel?.cancelled ?? false) throw _cancelled;
        throw HfDownloadFailure(
          HfFailureKind.network,
          '${url.host} non raggiungibile',
        );
      }
      if (!_redirects.contains(response.status)) break;

      final location = response.location;
      await response.close();
      if (location == null) {
        throw HfDownloadFailure(
          HfFailureKind.http,
          'Hugging Face ha risposto ${response.status}',
        );
      }
      if (hops == maxRedirects) {
        throw const HfDownloadFailure(
          HfFailureKind.tooManyRedirects,
          'Troppi rimandi (più di 5): scaricamento rifiutato',
        );
      }
      final next = url.resolveUri(location);
      if (next.scheme != 'https' || next.port != 443) {
        throw const HfDownloadFailure(
          HfFailureKind.insecureRedirect,
          'Il server ha rimandato a un indirizzo non HTTPS: scaricamento '
          'rifiutato',
        );
      }
      if (next.userInfo.isNotEmpty || !allowedDownloadHost(next.host)) {
        throw const HfDownloadFailure(
          HfFailureKind.refusedRedirect,
          'Il server ha rimandato fuori da Hugging Face: scaricamento '
          'rifiutato',
        );
      }
      hops++;
      url = next;
    }

    final host = url.host;
    try {
      return await _receive(
        response,
        file,
        host: host,
        root: root,
        dest: dest,
        part: part,
        have: have,
        onProgress: onProgress,
        cancel: cancel,
      );
    } finally {
      await response.close();
    }
  }

  /// Reads the final answer into the `.part`, then verifies and renames.
  Future<HfFetchResult> _receive(
    HfResponse response,
    ModelFile file, {
    required String host,
    required String root,
    required String dest,
    required String part,
    required int have,
    required void Function(int done, int total)? onProgress,
    required HfCancel? cancel,
  }) async {
    // Whatever happened while the request was out, the `.part` is opened
    // only as a plain file of the app's folder.
    _checkPart(file);
    final status = response.status;
    if (status == 416 && have == file.bytes) {
      // The whole file was already in the `.part`: only its check is left.
      onProgress?.call(have, file.bytes);
      final digest = await _sha256Of(part, file.bytes, cancel);
      return _settle(digest, file, root: root, dest: dest, part: part);
    }
    if (status == 416) _deletePart(part);
    if (status != 200 && status != 206) {
      throw HfDownloadFailure(
        HfFailureKind.http,
        'Hugging Face ha risposto $status',
      );
    }

    final int start;
    if (status == 206) {
      final range = _parseContentRange(response.contentRange);
      final total = range?.total;
      if (total != null && total != file.bytes) {
        _deletePart(part);
        throw _notExpected(total, file);
      }
      if (range == null || range.start != have) {
        _deletePart(part);
        throw const HfDownloadFailure(
          HfFailureKind.wrongRange,
          'Hugging Face ha mandato un pezzo sbagliato: si riparte da capo',
        );
      }
      start = have;
    } else {
      final length = response.contentLength;
      if (length != null && length != file.bytes) {
        _deletePart(part);
        throw _notExpected(length, file);
      }
      // A 200 to a Range: the server sends the whole file again.
      start = 0;
    }

    final digestSink = _DigestSink();
    final hash = sha256.startChunkedConversion(digestSink);
    if (start > 0) {
      // The hash covers the whole file: the prefix on disk first, counted
      // as there while it is read.
      onProgress?.call(start, file.bytes);
      await for (final chunk in File(part).openRead(0, start)) {
        if (cancel?.cancelled ?? false) throw _cancelled;
        hash.add(chunk);
      }
    }
    final out = await File(
      part,
    ).open(mode: start > 0 ? FileMode.append : FileMode.write);
    int done;
    try {
      done = await _pump(
        response.body,
        out,
        hash,
        start: start,
        file: file,
        host: host,
        onProgress: onProgress,
        cancel: cancel,
      );
    } on _TooBig {
      await out.close();
      _deletePart(part);
      throw const HfDownloadFailure(
        HfFailureKind.oversize,
        "Il file è più grande del previsto: l'ho cancellato.",
      );
    } catch (_) {
      await out.close();
      rethrow;
    }
    await out.close();
    if (done < file.bytes) {
      throw HfDownloadFailure(
        HfFailureKind.network,
        '$host ha chiuso lo scaricamento a metà',
      );
    }
    if (cancel?.cancelled ?? false) throw _cancelled;
    hash.close();
    return _settle(
      digestSink.value.toString(),
      file,
      root: root,
      dest: dest,
      part: part,
    );
  }

  /// Copies [body] into [out] and [hash] until it ends, the catalog's size
  /// is passed, the server goes quiet for [idle] or «Annulla»; the bytes in
  /// the `.part` at the end.
  Future<int> _pump(
    Stream<List<int>> body,
    RandomAccessFile out,
    ByteConversionSink hash, {
    required int start,
    required ModelFile file,
    required String host,
    required void Function(int done, int total)? onProgress,
    required HfCancel? cancel,
  }) async {
    final finished = Completer<int>();
    var done = start;
    Timer? quiet;
    void end([Object? error]) {
      if (finished.isCompleted) return;
      quiet?.cancel();
      if (error == null) {
        finished.complete(done);
      } else {
        finished.completeError(error);
      }
    }

    void listenAgain() {
      quiet?.cancel();
      quiet = Timer(
        idle,
        () => end(
          HfDownloadFailure(HfFailureKind.network, '$host non manda più dati'),
        ),
      );
    }

    void onCancel() => end(_cancelled);
    cancel?._listen(onCancel);
    onProgress?.call(done, file.bytes);
    final subscription = body.listen(
      (chunk) {
        if (finished.isCompleted) return;
        // Not one byte past the catalog's size reaches the disk.
        if (done + chunk.length > file.bytes) {
          end(const _TooBig());
          return;
        }
        try {
          out.writeFromSync(chunk);
        } on FileSystemException {
          end(
            const HfDownloadFailure(
              HfFailureKind.network,
              'Non riesco a scrivere il file sul disco',
            ),
          );
          return;
        }
        hash.add(chunk);
        done += chunk.length;
        onProgress?.call(done, file.bytes);
        listenAgain();
      },
      onError: (Object _) => end(
        HfDownloadFailure(HfFailureKind.network, '$host non manda più dati'),
      ),
      onDone: end,
      cancelOnError: true,
    );
    if (cancel?.cancelled ?? false) onCancel();
    listenAgain();
    try {
      return await finished.future;
    } finally {
      quiet?.cancel();
      cancel?._forget(onCancel);
      await subscription.cancel();
    }
  }

  /// The `.part` checked by [digest]: renamed into place, or deleted.
  ///
  /// The way to the destination is looked at again first: the models
  /// folder may have changed while the bytes came. A rename replaces a
  /// name, so even a link that appears after this look is replaced, never
  /// written through.
  Future<HfFetchResult> _settle(
    String digest,
    ModelFile file, {
    required String root,
    required String dest,
    required String part,
  }) async {
    if (digest != file.sha256) {
      _deletePart(part);
      throw const HfDownloadFailure(
        HfFailureKind.hashMismatch,
        "Il file non corrisponde (SHA-256 diverso): l'ho cancellato.",
      );
    }
    // Someone may have put a file there meanwhile: it is never replaced.
    // The same file makes the .part useless; another keeps it, whole and
    // verified, for when that file moves.
    if (FileSystemEntity.typeSync(dest, followLinks: false) !=
        FileSystemEntityType.notFound) {
      if (await _isTheFile(dest, file, null)) {
        deletePart(file);
        return HfFetchResult.alreadyThere;
      }
      throw _conflict(file);
    }
    final unsafe = unsafeDestination(root, file, home: home);
    if (unsafe != null) {
      throw HfDownloadFailure(HfFailureKind.unsafePath, unsafe);
    }
    _checkPart(file);
    try {
      await File(part).rename(dest);
    } on FileSystemException catch (e) {
      // Another disk: a rename cannot cross it, and a copy would open the
      // destination by its path. The verified `.part` stays.
      throw HfDownloadFailure(
        HfFailureKind.notMoved,
        'Non riesco a spostare ${file.fileName} da $partsDir alla cartella '
        'dei modelli (${e.osError?.message ?? e.message}): devono stare '
        'sullo stesso disco.',
      );
    }
    return HfFetchResult.downloaded;
  }

  static HfDownloadFailure _conflict(ModelFile file) => HfDownloadFailure(
    HfFailureKind.conflict,
    'Esiste già un ${file.fileName} diverso',
  );

  static HfDownloadFailure _notExpected(int bytes, ModelFile file) =>
      HfDownloadFailure(
        HfFailureKind.oversize,
        'Il file su Hugging Face non è quello atteso ($bytes byte invece di '
        '${file.bytes})',
      );

  static void _deletePart(String part) {
    try {
      // lstat: a link is removed as a link (unlink never follows it).
      final type = FileSystemEntity.typeSync(part, followLinks: false);
      if (type == FileSystemEntityType.file) {
        File(part).deleteSync();
      } else if (type == FileSystemEntityType.link) {
        Link(part).deleteSync();
      }
    } on FileSystemException {
      // Gone already.
    }
  }

  /// `bytes <start>-<end>/<total>`; total null when the server says `*`.
  static ({int start, int? total})? _parseContentRange(String? header) {
    if (header == null) return null;
    final m = RegExp(
      r'^\s*bytes\s+(\d+)-(\d+)/(\d+|\*)\s*$',
    ).firstMatch(header);
    if (m == null) return null;
    final start = int.tryParse(m.group(1)!);
    if (start == null) return null;
    return (start: start, total: int.tryParse(m.group(3)!));
  }

  /// The SHA-256 of the first [bytes] of [path], read in chunks; «Annulla»
  /// stops it between two.
  static Future<String> _sha256Of(
    String path,
    int bytes,
    HfCancel? cancel,
  ) async {
    final sink = _DigestSink();
    final hash = sha256.startChunkedConversion(sink);
    await for (final chunk in File(path).openRead(0, bytes)) {
      if (cancel?.cancelled ?? false) throw _cancelled;
      hash.add(chunk);
    }
    hash.close();
    return sink.value.toString();
  }

  /// [future], or the cancelled failure as soon as «Annulla» comes first.
  static Future<T> _orCancel<T>(Future<T> future, HfCancel? cancel) {
    if (cancel == null) return future;
    final result = Completer<T>();
    void onCancel() {
      if (!result.isCompleted) result.completeError(_cancelled);
    }

    cancel._listen(onCancel);
    future.then(
      (value) {
        if (!result.isCompleted) {
          result.complete(value);
        } else if (value is HfResponse) {
          unawaited(value.close());
        }
      },
      onError: (Object e, StackTrace s) {
        if (!result.isCompleted) result.completeError(e, s);
      },
    );
    return result.future.whenComplete(() => cancel._forget(onCancel));
  }

  /// The real transport: one request on [client], redirects not followed,
  /// the headers exactly as given (no cookie, no Authorization).
  static HfOpen _ioOpen(HttpClient client) => (request) async {
    final r = await client.getUrl(request.url);
    r.followRedirects = false;
    r.persistentConnection = false;
    request.headers.forEach(r.headers.set);
    final response = await r.close();
    final location = response.headers.value(HttpHeaders.locationHeader);
    return HfResponse(
      status: response.statusCode,
      location: location == null ? null : Uri.tryParse(location),
      contentRange: response.headers.value(HttpHeaders.contentRangeHeader),
      contentLength: response.contentLength < 0 ? null : response.contentLength,
      body: response,
      // A body nobody read is dropped with its connection.
      onClose: () async => response.listen(null).cancel(),
    );
  };
}
