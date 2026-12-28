/// Le miniature della lista «App creative»: quale tipo di anteprima ha un
/// file, il comando di ffmpeg che estrae un fotogramma, e il fotogramma
/// stesso, messo in cache sotto `~/.cache/brainiac/craft_previews`.
///
/// Tutto qui è puro tranne [videoFrame] e [imagePreviewFits], che toccano il
/// disco e lanciano ffmpeg solo se serve. Niente di quello che fallisce arriva
/// all'interfaccia: un fotogramma che non c'è vuol dire «tavoletta colorata»,
/// non un errore.
library;

import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:crypto/crypto.dart' show sha1;
import 'package:path/path.dart' as p;
import 'package:brainiac_plus/core/platform/user_home.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_launch_path.dart'
    show resolveMcpLaunch;

/// Che anteprima dare a un file.
enum CraftPreviewKind { image, video, other }

/// Estensioni che `Image.file` legge da sé (minuscole, senza punto).
const Set<String> kPreviewImageExtensions = {
  'png',
  'jpg',
  'jpeg',
  'webp',
  'gif',
  'bmp',
};

/// Estensioni video da cui si prende un fotogramma con ffmpeg.
const Set<String> kPreviewVideoExtensions = {
  'mp4',
  'mov',
  'webm',
  'mkv',
  'avi',
  'm4v',
};

/// Quanto un fotogramma può metterci. Passato questo, niente miniatura.
const Duration kVideoFrameTimeout = Duration(seconds: 15);

/// Oltre questa dimensione un'immagine non si mostra in lista: resta la
/// tessera dell'app. Si misura con una stat, senza leggere il file.
const int kPreviewMaxImageBytes = 30 * 1024 * 1024;

/// Il lancio di un processo, come `Process.run`: iniettato nei test perché
/// nessun test dipenda da un ffmpeg installato sul computer.
typedef CraftRunProcess =
    Future<ProcessResult> Function(String executable, List<String> args);

/// Il tipo di anteprima di [path], dall'estensione (maiuscole indifferenti).
CraftPreviewKind previewKindFor(String path) {
  final ext = p.extension(path).toLowerCase();
  if (ext.length < 2) return CraftPreviewKind.other;
  final bare = ext.substring(1);
  if (kPreviewImageExtensions.contains(bare)) return CraftPreviewKind.image;
  if (kPreviewVideoExtensions.contains(bare)) return CraftPreviewKind.video;
  return CraftPreviewKind.other;
}

/// Se [path] è un'immagine da mostrare in lista: un file che c'è e che pesa
/// al più [kPreviewMaxImageBytes]. Una stat sola (FileStat), niente lettura.
bool imagePreviewFits(String path) {
  final stat = FileStat.statSync(path);
  return stat.type == FileSystemEntityType.file &&
      stat.size <= kPreviewMaxImageBytes;
}

/// Il momento e la larghezza di una miniatura, se nessuno chiede altro.
const Duration kFrameAt = Duration(seconds: 1);
const int kFrameWidth = 160;

/// Gli argomenti di ffmpeg per un solo fotogramma al momento [at], scalato a
/// [width] px di larghezza. Il comando è `ffmpeg <argomenti>`.
List<String> ffmpegFrameArgs(
  String src,
  String dest, {
  Duration at = kFrameAt,
  int width = kFrameWidth,
}) => [
  '-y',
  '-loglevel',
  'error',
  '-ss',
  at.inMilliseconds % 1000 == 0
      ? '${at.inSeconds}'
      : (at.inMilliseconds / 1000).toStringAsFixed(3),
  '-i',
  src,
  '-frames:v',
  '1',
  '-vf',
  'scale=$width:-2',
  dest,
];

/// Il percorso del fotogramma PNG di [src], dalla cache se c'è già, altrimenti
/// estratto con ffmpeg. Null quando ffmpeg manca, fallisce, non finisce in
/// [timeout] o il file non c'è.
///
/// La chiave della cache è il percorso più la data di modifica, e [at] e
/// [width] quando non sono quelli di una miniatura: un video cambiato ha un
/// fotogramma nuovo, quello vecchio resta finché il disco.
/// [cacheDir] di default è `~/.cache/brainiac/craft_previews`.
///
/// La cache ricorda due cose, entrambe con la stessa chiave:
/// - il fotogramma riuscito. ffmpeg scrive prima in `<chiave>.part.png` e il
///   file arriva a `<chiave>.png` solo con uscita 0 e un contenuto non vuoto:
///   un `.png` nella cache è quindi sempre un'estrazione completa.
/// - l'estrazione fallita (uscita diversa da 0, niente file, tempo scaduto):
///   un `<chiave>.failed` vuoto, così il pannello non rilancia ffmpeg a ogni
///   apertura. Cambiando il video la chiave cambia e si riprova.
///   Un ffmpeg mancante non si ricorda: installarlo deve bastare subito.
///
/// Richieste gemelle per lo stesso video fanno una sola estrazione: chi arriva
/// dopo, in coda, trova il fotogramma già scritto.
Future<String?> videoFrame(
  String src, {
  Duration at = kFrameAt,
  int width = kFrameWidth,
  CraftRunProcess? run,
  Directory? cacheDir,
  Duration timeout = kVideoFrameTimeout,
}) async {
  try {
    final cache = cacheDir ?? _defaultCacheDir();
    if (cache == null) return null;
    final stat = await File(src).stat();
    if (stat.type == FileSystemEntityType.notFound) return null;

    final other = at != kFrameAt || width != kFrameWidth;
    final key = sha1
        .convert(
          utf8.encode(
            '$src\n${stat.modified.millisecondsSinceEpoch}'
            '${other ? '\n${at.inMilliseconds}\n$width' : ''}',
          ),
        )
        .toString();
    final frame = File(p.join(cache.path, '$key.png'));
    final failed = File(p.join(cache.path, '$key.failed'));
    // Già detto dalla cache: niente coda e niente processo.
    final known = await _lookup(frame, failed);
    if (known == _Cached.frame) return frame.path;
    if (known == _Cached.failed) return null;

    final CraftRunProcess exec =
        run ??
        (String exe, List<String> args) => _runFfmpeg(exe, args, timeout);
    final result = await _oneAtATime(
      () => _extract(
        (dest) => ffmpegFrameArgs(src, dest, at: at, width: width),
        cache,
        key,
        frame,
        failed,
        exec,
        timeout,
      ),
    );
    return result;
  } on Object {
    // ffmpeg assente (ProcessException), timeout, disco che rifiuta: nessuna
    // miniatura, senza eccezioni verso l'interfaccia.
    return null;
  }
}

/// Che cosa dice la cache di un video.
enum _Cached { frame, failed, miss }

Future<_Cached> _lookup(File frame, File failed) async {
  if (await _isFilled(frame)) return _Cached.frame;
  if (await failed.exists()) return _Cached.failed;
  return _Cached.miss;
}

Future<bool> _isFilled(File file) async {
  if (!await file.exists()) return false;
  return await file.length() > 0;
}

/// L'estrazione vera, dentro la coda. Guarda di nuovo la cache prima di
/// partire: una richiesta gemella può averla riempita mentre questa aspettava
/// il turno. Il parziale va via in ogni esito, anche con un'eccezione.
Future<String?> _extract(
  List<String> Function(String dest) args,
  Directory cache,
  String key,
  File frame,
  File failed,
  CraftRunProcess exec,
  Duration timeout,
) async {
  final known = await _lookup(frame, failed);
  if (known == _Cached.frame) return frame.path;
  if (known == _Cached.failed) return null;

  await cache.create(recursive: true);
  final partial = File(p.join(cache.path, '$key.part.png'));
  try {
    final result = await exec('ffmpeg', args(partial.path)).timeout(timeout);
    if (result.exitCode == 0 && await _isFilled(partial)) {
      await partial.rename(frame.path);
      return frame.path;
    }
    await failed.create();
    return null;
  } on TimeoutException {
    await failed.create();
    return null;
  } finally {
    await _removeIfThere(partial);
  }
}

Future<void> _removeIfThere(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Già sparito, o un disco che rifiuta: niente da togliere.
  }
}

/// La coda delle estrazioni: una alla volta. Aprire il pannello con molti
/// video non fa partire tanti ffmpeg insieme; il timeout corre solo mentre
/// il proprio gira, non mentre aspetta il turno.
Future<void> _frameQueue = Future<void>.value();

Future<T> _oneAtATime<T>(Future<T> Function() task) {
  final ticket = _frameQueue.then((_) => task());
  // Un'estrazione fallita non ferma la coda.
  _frameQueue = ticket.then<void>((_) {}, onError: (_) {});
  return ticket;
}

/// Lancia ffmpeg e, allo scadere di [timeout], lo uccide: senza, un video
/// rotto lascerebbe un processo appeso a ogni apertura del pannello.
///
/// Il programma si cerca anche fuori dal PATH dell'app: un Mac che la apre
/// dal Finder non vede le cartelle di Homebrew.
Future<ProcessResult> _runFfmpeg(
  String executable,
  List<String> args,
  Duration timeout,
) async {
  final process = await Process.start(
    resolveMcpLaunch(executable).executable,
    args,
  );
  // Vanno svuotati, o ffmpeg si ferma con il pipe pieno.
  unawaited(process.stdout.drain<void>());
  unawaited(process.stderr.drain<void>());
  final code = await process.exitCode.timeout(
    timeout,
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return -1;
    },
  );
  return ProcessResult(process.pid, code, '', '');
}

Directory? _defaultCacheDir() {
  final home = userHomeDir();
  if (home == null || home.isEmpty) return null;
  return Directory(p.join(home, '.cache', 'brainiac', 'craft_previews'));
}
