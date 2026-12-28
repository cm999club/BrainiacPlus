import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../setup_files.dart';

/// «Annulla» for one install: whoever works listens, and stops.
class SetupCancel {
  final _asked = Completer<void>();

  bool get asked => _asked.isCompleted;
  Future<void> get whenAsked => _asked.future;

  void ask() {
    if (!_asked.isCompleted) _asked.complete();
  }

  void check() {
    if (asked) throw const SetupCancelled();
  }
}

/// The person pressed «Annulla»: an answer, not a failure.
class SetupCancelled implements Exception {
  const SetupCancelled();
}

/// Why an install stopped, in Italian, as the person reads it.
class SetupFailure implements Exception {
  const SetupFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Runs one program of an install, its output read as it comes: [onLine]
/// gets every line, those a progress bar rewrites with `\r` included.
typedef SetupProcessRunner =
    Future<({int exitCode, String tail})> Function(
      String executable,
      List<String> args, {
      String? stdin,
      Map<String, String>? environment,
      String? workingDirectory,
      void Function(String line)? onLine,
      SetupCancel? cancel,
      Duration? timeout,
    });

/// [SetupProcessRunner] on this machine: an argument list, never a shell.
Future<({int exitCode, String tail})> runSetupProcess(
  String executable,
  List<String> args, {
  String? stdin,
  Map<String, String>? environment,
  String? workingDirectory,
  void Function(String line)? onLine,
  SetupCancel? cancel,
  Duration? timeout,
}) async {
  cancel?.check();
  final process = await Process.start(
    executable,
    args,
    environment: environment,
    workingDirectory: workingDirectory,
  );
  unawaited(cancel?.whenAsked.then((_) => process.kill()));
  var expired = false;
  final timer = timeout == null
      ? null
      : Timer(timeout, () {
          expired = true;
          process.kill(ProcessSignal.sigkill);
        });
  final last = <String>[];
  Future<void> read(Stream<List<int>> stream) => stream
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .forEach((line) {
        final text = line.trimRight();
        if (text.trim().isEmpty) return;
        last.add(text);
        if (last.length > 12) last.removeAt(0);
        onLine?.call(text);
      });
  final reading = Future.wait([read(process.stdout), read(process.stderr)]);
  // A program that ends before reading its input closes the pipe: its exit
  // code tells why, not the broken pipe.
  unawaited(process.stdin.done.then((_) {}, onError: (_) {}));
  if (stdin != null) process.stdin.write(stdin);
  unawaited(process.stdin.close().then((_) {}, onError: (_) {}));
  final code = await process.exitCode;
  timer?.cancel();
  // A child left in the background may hold the pipes open.
  await reading.timeout(const Duration(seconds: 5), onTimeout: () => const []);
  cancel?.check();
  if (expired) {
    throw SetupFailure(
      'Non è finito entro ${timeout!.inMinutes} minuti: l\'ho fermato. '
      'Riprova.',
    );
  }
  return (exitCode: code, tail: last.join('\n'));
}

/// The last percentage in a line of progress («###   42.5%»), 0 to 1.
double? percentIn(String line) {
  final all = RegExp(r'(\d{1,3}(?:\.\d+)?)\s?%').allMatches(line);
  if (all.isEmpty) return null;
  final n = double.parse(all.last.group(1)!);
  return n > 100 ? null : n / 100;
}

/// Downloads one file into place: into `<path>.part` first, resumed from
/// where it stopped, renamed only when its SHA-256 is the expected one.
typedef SetupFetcher =
    Future<void> Function(
      SetupFile file,
      String path, {
      void Function(int done, int? total)? onProgress,
      SetupCancel? cancel,
    });

/// [SetupFetcher] over https.
Future<void> fetchSetupFile(
  SetupFile file,
  String path, {
  void Function(int done, int? total)? onProgress,
  SetupCancel? cancel,
}) async {
  final target = File(path);
  if (file.sha256 != null &&
      target.existsSync() &&
      await _sha256Of(target) == file.sha256) {
    return;
  }
  final part = File('$path.part');
  if (FileSystemEntity.isLinkSync(path) ||
      FileSystemEntity.isLinkSync(part.path)) {
    throw SetupFailure('$path è un link: non ci scrivo.');
  }
  await target.parent.create(recursive: true);
  // Without a fingerprint two halves could be of two different files.
  if (file.sha256 == null && part.existsSync()) part.deleteSync();
  var have = part.existsSync() ? part.lengthSync() : 0;
  if (file.bytes > 0 && have > file.bytes) {
    part.deleteSync();
    have = 0;
  }
  if (file.bytes == 0 || have < file.bytes) {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30)
      ..userAgent = 'BrainiacPlus';
    try {
      final request = await client.getUrl(Uri.parse(file.url));
      if (have > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      }
      final reply = await request.close();
      // Every hop stays on https: a redirect never drops to http.
      if (reply.redirects.any((r) => r.location.isScheme('http'))) {
        throw const SetupFailure('Il sito rimanda a un indirizzo non sicuro.');
      }
      final resumed = reply.statusCode == HttpStatus.partialContent;
      if (!resumed && reply.statusCode != HttpStatus.ok) {
        if (reply.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
          part.deleteSync();
        }
        throw SetupFailure(
          'Scaricamento non riuscito: ${Uri.parse(file.url).host} risponde '
          '${reply.statusCode}. Riprova.',
        );
      }
      if (!resumed) have = 0;
      final total = file.bytes > 0
          ? file.bytes
          : reply.contentLength > 0
          ? have + reply.contentLength
          : null;
      final sink = part.openWrite(
        mode: resumed ? FileMode.append : FileMode.write,
      );
      try {
        await for (final chunk in reply.timeout(const Duration(seconds: 60))) {
          cancel?.check();
          sink.add(chunk);
          have += chunk.length;
          onProgress?.call(have, total);
          // Waits for the disk now and then, or the memory fills up.
          if (have % (8 << 20) < chunk.length) await sink.flush();
        }
      } finally {
        await sink.close();
      }
    } on SocketException {
      throw SetupFailure(
        'Non raggiungo ${Uri.parse(file.url).host}: controlla Internet e '
        'riprova. Riparto da dove ero arrivato.',
      );
    } on HttpException {
      throw const SetupFailure(
        'La connessione si è interrotta: riprova, riparto da dove ero '
        'arrivato.',
      );
    } on TimeoutException {
      throw const SetupFailure(
        'La connessione si è fermata: riprova, riparto da dove ero arrivato.',
      );
    } finally {
      client.close(force: true);
    }
  }
  if (file.sha256 != null && await _sha256Of(part) != file.sha256) {
    part.deleteSync();
    throw SetupFailure(
      'Il file ricevuto da ${Uri.parse(file.url).host} non è quello atteso: '
      'l\'ho buttato e non ho installato niente.',
    );
  }
  await part.rename(path);
}

Future<String> _sha256Of(File f) async =>
    (await sha256.bind(f.openRead()).first).toString();
