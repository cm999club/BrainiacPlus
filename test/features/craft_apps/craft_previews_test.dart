import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/craft_previews.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('previewKindFor', () {
    test('le immagini che Image.file legge da sé', () {
      for (final name in [
        'foto.png',
        'a.jpg',
        'a.jpeg',
        'a.webp',
        'a.gif',
        'a.bmp',
      ]) {
        expect(previewKindFor(name), CraftPreviewKind.image, reason: name);
      }
    });

    test('i video da cui si prende un fotogramma', () {
      for (final name in [
        'clip.mp4',
        'clip.mov',
        'clip.webm',
        'clip.mkv',
        'clip.avi',
        'clip.m4v',
      ]) {
        expect(previewKindFor(name), CraftPreviewKind.video, reason: name);
      }
    });

    test('l\'estensione non conta le maiuscole', () {
      expect(previewKindFor('/p/FOTO.PNG'), CraftPreviewKind.image);
      expect(previewKindFor('/p/Clip.MP4'), CraftPreviewKind.video);
    });

    test('il resto, senza estensione o con una non di anteprima, è other', () {
      expect(previewKindFor('/p/doc.pdf'), CraftPreviewKind.other);
      expect(previewKindFor('/p/progetto.psd'), CraftPreviewKind.other);
      expect(previewKindFor('/p/LEGGIMI'), CraftPreviewKind.other);
      expect(previewKindFor('/p/.png'), CraftPreviewKind.other);
      expect(previewKindFor('/p/foto.vacanze/LEGGIMI'), CraftPreviewKind.other);
    });
  });

  group('ffmpegFrameArgs', () {
    test('un fotogramma a un secondo, scalato a 160 px di larghezza', () {
      expect(ffmpegFrameArgs('/v/a.mp4', '/c/x.png'), [
        '-y',
        '-loglevel',
        'error',
        '-ss',
        '1',
        '-i',
        '/v/a.mp4',
        '-frames:v',
        '1',
        '-vf',
        'scale=160:-2',
        '/c/x.png',
      ]);
    });

    test('il momento e la larghezza che si chiedono', () {
      final args = ffmpegFrameArgs(
        '/v/a.mp4',
        '/c/x.png',
        at: const Duration(milliseconds: 2050),
        width: 540,
      );
      expect(args[args.indexOf('-ss') + 1], '2.050');
      expect(args[args.indexOf('-vf') + 1], 'scale=540:-2');
    });
  });

  group('videoFrame', () {
    late Directory dir;
    late File video;
    late Directory cache;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('craft_prev_');
      video = File('${dir.path}/clip.mp4')..writeAsBytesSync([1, 2, 3]);
      cache = Directory('${dir.path}/cache');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    /// Un ffmpeg finto: scrive il fotogramma dove gli chiedono e risponde
    /// [exitCode]. Conta le chiamate.
    _FakeRun fakeRun({int exitCode = 0, bool writeFrame = true}) =>
        _FakeRun((exe, args) async {
          if (writeFrame) File(args.last).writeAsBytesSync([9, 9]);
          return ProcessResult(1, exitCode, '', '');
        });

    test('ffmpeg mancante: nessuna miniatura, nessuna eccezione', () async {
      final run = _FakeRun((exe, args) async {
        throw const ProcessException('ffmpeg', [], 'not found');
      });
      final frame = await videoFrame(
        video.path,
        run: run.call,
        cacheDir: cache,
      );
      expect(frame, isNull);
      expect(run.calls, 1, reason: 'ci ha provato, e ha avuto un no');
    });

    test(
      'ffmpeg estrae il fotogramma nella cache con la chiave giusta',
      () async {
        final run = fakeRun();
        final frame = await videoFrame(
          video.path,
          run: run.call,
          cacheDir: cache,
        );
        expect(frame, isNotNull);
        expect(frame, startsWith(cache.path));
        expect(frame, endsWith('.png'));
        expect(File(frame!).existsSync(), isTrue);
        expect(run.exe, 'ffmpeg');
        // ffmpeg scrive nel parziale; il nome finale arriva con l'uscita pulita.
        expect(run.args!.last, endsWith('.part.png'));
        expect(run.args, ffmpegFrameArgs(video.path, run.args!.last));
      },
    );

    test('un altro momento dello stesso video è un altro fotogramma', () async {
      final run = fakeRun();
      Future<String?> at(int seconds) => videoFrame(
        video.path,
        at: Duration(seconds: seconds),
        width: 540,
        run: run.call,
        cacheDir: cache,
      );
      final small = await videoFrame(
        video.path,
        run: run.call,
        cacheDir: cache,
      );
      // Anche al secondo della miniatura, ma più largo.
      final frames = {small, await at(1), await at(2)};
      expect(frames, hasLength(3));
      expect(frames, contains(await at(2)));
      expect(run.calls, 3);
    });

    test('cache hit: la seconda volta ffmpeg non parte', () async {
      final run = fakeRun();
      final first = await videoFrame(
        video.path,
        run: run.call,
        cacheDir: cache,
      );
      final second = await videoFrame(
        video.path,
        run: run.call,
        cacheDir: cache,
      );
      expect(second, first);
      expect(run.calls, 1, reason: 'il fotogramma c\'era già');
    });

    test(
      'un video cambiato (data di modifica nuova) ha un fotogramma nuovo',
      () async {
        final run = fakeRun();
        final first = await videoFrame(
          video.path,
          run: run.call,
          cacheDir: cache,
        );
        video.setLastModifiedSync(DateTime(2001));
        final second = await videoFrame(
          video.path,
          run: run.call,
          cacheDir: cache,
        );
        expect(second, isNot(first));
        expect(run.calls, 2);
      },
    );

    test(
      'ffmpeg esce con errore: niente fotogramma, niente file a metà',
      () async {
        final run = fakeRun(exitCode: 1, writeFrame: true);
        final frame = await videoFrame(
          video.path,
          run: run.call,
          cacheDir: cache,
        );
        expect(frame, isNull);
        // Niente fotogramma e niente parziale: resta solo il ricordo del
        // fallimento, il `.failed`.
        final names = _names(cache);
        expect(names.where((n) => n.endsWith('.png')), isEmpty);
        expect(names.single, endsWith('.failed'));
      },
    );

    test('exit 0 senza fotogramma scritto: niente miniatura', () async {
      final run = fakeRun(writeFrame: false);
      final frame = await videoFrame(
        video.path,
        run: run.call,
        cacheDir: cache,
      );
      expect(frame, isNull);
    });

    test('un file che non c\'è: null, senza lanciare ffmpeg', () async {
      final run = fakeRun();
      final frame = await videoFrame(
        '${dir.path}/manca.mp4',
        run: run.call,
        cacheDir: cache,
      );
      expect(frame, isNull);
      expect(run.calls, 0);
    });

    test('una estrazione alla volta: due video insieme non fanno partire due '
        'ffmpeg', () async {
      var running = 0;
      var peak = 0;
      final run = _FakeRun((exe, args) async {
        running++;
        if (running > peak) peak = running;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        File(args.last).writeAsBytesSync([1]);
        running--;
        return ProcessResult(1, 0, '', '');
      });
      final a = File('${dir.path}/a.mp4')..writeAsBytesSync([1]);
      final b = File('${dir.path}/b.mp4')..writeAsBytesSync([2]);

      final frames = await Future.wait([
        videoFrame(a.path, run: run.call, cacheDir: cache),
        videoFrame(b.path, run: run.call, cacheDir: cache),
      ]);

      expect(peak, 1);
      expect(frames, everyElement(isNotNull));
      expect(run.calls, 2);
    });

    test('un video che fallisce lascia un .failed vuoto: la seconda volta '
        'ffmpeg non parte', () async {
      final run = fakeRun(exitCode: 1);
      final first = await videoFrame(
        video.path,
        run: run.call,
        cacheDir: cache,
      );
      expect(first, isNull);
      expect(run.calls, 1);
      final names = _names(cache);
      expect(names, hasLength(1));
      expect(names.single, endsWith('.failed'));
      expect(File('${cache.path}/${names.single}').lengthSync(), 0);

      final second = await videoFrame(
        video.path,
        run: run.call,
        cacheDir: cache,
      );
      expect(second, isNull);
      expect(run.calls, 1, reason: 'il .failed c\'è già: nessun ffmpeg');
    });

    test(
      'un video fallito che cambia (data di modifica nuova) riprova',
      () async {
        final run = fakeRun(exitCode: 1);
        await videoFrame(video.path, run: run.call, cacheDir: cache);
        video.setLastModifiedSync(DateTime(2001));
        await videoFrame(video.path, run: run.call, cacheDir: cache);
        expect(run.calls, 2, reason: 'la chiave è nuova, il .failed no');
      },
    );

    test(
      'richieste gemelle per lo stesso video: una sola estrazione',
      () async {
        final run = _FakeRun((exe, args) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          File(args.last).writeAsBytesSync([7]);
          return ProcessResult(1, 0, '', '');
        });
        final frames = await Future.wait([
          videoFrame(video.path, run: run.call, cacheDir: cache),
          videoFrame(video.path, run: run.call, cacheDir: cache),
        ]);
        expect(run.calls, 1, reason: 'la seconda trova il fotogramma in cache');
        expect(frames[0], isNotNull);
        expect(frames[1], frames[0]);
      },
    );

    test(
      'il processo lancia un errore: il parziale va via, niente cache',
      () async {
        final run = _FakeRun((exe, args) async {
          File(args.last).writeAsBytesSync([1, 2]);
          throw StateError('ffmpeg è crollato');
        });
        final frame = await videoFrame(
          video.path,
          run: run.call,
          cacheDir: cache,
        );
        expect(frame, isNull);
        expect(_names(cache), isEmpty);
      },
    );

    test(
      'scade il tempo: il parziale va via e il video finisce tra i falliti',
      () async {
        final never = Completer<ProcessResult>();
        final run = _FakeRun((exe, args) {
          File(args.last).writeAsBytesSync([1, 2]);
          return never.future;
        });
        final frame = await videoFrame(
          video.path,
          run: run.call,
          cacheDir: cache,
          timeout: const Duration(milliseconds: 50),
        );
        expect(frame, isNull);
        final names = _names(cache);
        expect(names.where((n) => n.endsWith('.part.png')), isEmpty);
        expect(names.single, endsWith('.failed'));
      },
    );
  });

  group('imagePreviewFits', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('craft_img_'));
    tearDown(() => dir.deleteSync(recursive: true));

    /// Un file di [bytes] byte, senza scriverli: un file sparso.
    File sized(String name, int bytes) {
      final file = File(p.join(dir.path, name));
      final raf = file.openSync(mode: FileMode.write);
      raf.truncateSync(bytes);
      raf.closeSync();
      return file;
    }

    test('un\'immagine piccola si mostra; un file oltre il limite no; uno che '
        'non c\'è no', () {
      final small = File(p.join(dir.path, 'a.png'))..writeAsBytesSync([0]);
      expect(imagePreviewFits(small.path), isTrue);
      expect(
        imagePreviewFits(sized('b.png', kPreviewMaxImageBytes + 1).path),
        isFalse,
      );
      expect(imagePreviewFits(p.join(dir.path, 'manca.png')), isFalse);
    });

    test('il limite è 30 MB esatti: fino a lì si mostra', () {
      expect(kPreviewMaxImageBytes, 30 * 1024 * 1024);
      expect(
        imagePreviewFits(sized('c.png', kPreviewMaxImageBytes).path),
        isTrue,
      );
    });
  });
}

/// I nomi dei file in [dir] (vuoto se la cartella non c'è).
List<String> _names(Directory dir) => dir.existsSync()
    ? [for (final e in dir.listSync()) p.basename(e.path)]
    : <String>[];

/// Un lancio finto: registra l'ultima chiamata e le conta.
class _FakeRun {
  _FakeRun(this._body);

  final Future<ProcessResult> Function(String exe, List<String> args) _body;
  int calls = 0;
  String? exe;
  List<String>? args;

  Future<ProcessResult> call(String executable, List<String> arguments) {
    calls++;
    exe = executable;
    args = arguments;
    return _body(executable, arguments);
  }
}
