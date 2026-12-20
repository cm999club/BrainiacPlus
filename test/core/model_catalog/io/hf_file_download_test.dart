import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_catalog/io/hf_file_download.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _rev = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

/// The ten bytes every fake file holds.
final _content = utf8.encode('0123456789');

const _headers = {'User-Agent': 'BrainiacPlus', 'Accept-Encoding': 'identity'};

ModelFile _file({
  String folder = 'vae',
  String path = 'flux2-vae.safetensors',
  List<int>? content,
}) {
  final bytes = content ?? _content;
  return ModelFile(
    folder: folder,
    path: path,
    repo: 'Comfy-Org/Flux-2-Klein-4B',
    revision: _rev,
    repoPath: 'split_files/$folder/$path',
    bytes: bytes.length,
    sha256: sha256.convert(bytes).toString(),
  );
}

/// Hugging Face, scripted: the n-th request gets the n-th answer, and every
/// request is kept.
class _Hub {
  _Hub(this.answers);

  final List<HfResponse Function(HfRequest request)> answers;
  final requests = <HfRequest>[];

  Future<HfResponse> open(HfRequest request) async {
    requests.add(request);
    if (requests.length > answers.length) {
      throw StateError('unexpected request to ${request.url.host}');
    }
    return answers[requests.length - 1](request);
  }
}

HfResponse _redirect(String to, {int status = 302}) =>
    HfResponse(status: status, location: Uri.parse(to));

HfResponse _ok(List<int> bytes, {int? contentLength, bool length = true}) =>
    HfResponse(
      status: 200,
      contentLength: contentLength ?? (length ? bytes.length : null),
      body: Stream.value(bytes),
    );

HfResponse _partial(List<int> bytes, String range) => HfResponse(
  status: 206,
  contentRange: range,
  contentLength: bytes.length,
  body: Stream.value(bytes),
);

void main() {
  late Directory tmp;
  late String home;
  late String root;
  late String parts;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('hf_dl_');
    home = p.dirname(tmp.path);
    root = p.join(tmp.path, 'comfyui');
    // The app's own folder: ComfyUI's container never reaches it.
    parts = p.join(tmp.path, 'brainiac', 'downloads');
    Directory(root).createSync();
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  HfFileDownloader downloader(_Hub hub) => HfFileDownloader(
    open: hub.open,
    idle: const Duration(milliseconds: 200),
    home: home,
    partsDir: parts,
  );

  String dest([String folder = 'vae', String path = 'flux2-vae.safetensors']) =>
      p.join(root, folder, path);

  /// Where [file] waits while it downloads: named by its SHA-256.
  String part([ModelFile? file]) =>
      p.join(parts, '${(file ?? _file()).sha256}.part');

  /// A `.part` left by an earlier try, holding [bytes].
  void leftPart(List<int> bytes) {
    Directory(parts).createSync(recursive: true);
    File(part()).writeAsBytesSync(bytes);
  }

  Future<HfDownloadFailure> failureOf(Future<Object?> fetch) async {
    try {
      await fetch;
    } on HfDownloadFailure catch (e) {
      return e;
    }
    fail('the fetch did not fail');
  }

  group('redirects', () {
    test('a redirect to a foreign host is refused', () async {
      final hub = _Hub([(_) => _redirect('https://evil.example/x')]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.refusedRedirect);
      expect(
        e.message,
        'Il server ha rimandato fuori da Hugging Face: scaricamento rifiutato',
      );
      expect(hub.requests, hasLength(1));
      expect(File(dest()).existsSync(), isFalse);
      expect(File(part()).existsSync(), isFalse);
    });

    test('a redirect to http is refused', () async {
      final hub = _Hub([(_) => _redirect('http://cdn-lfs.hf.co/x')]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.insecureRedirect);
      expect(
        e.message,
        'Il server ha rimandato a un indirizzo non HTTPS: scaricamento '
        'rifiutato',
      );
    });

    test('a redirect to another port or with userinfo is refused', () async {
      final port = _Hub([(_) => _redirect('https://cdn-lfs.hf.co:8443/x')]);
      final e1 = await failureOf(downloader(port).fetch(_file(), root: root));
      expect(e1.kind, HfFailureKind.insecureRedirect);

      final user = _Hub([(_) => _redirect('https://me@cdn-lfs.hf.co/x')]);
      final e2 = await failureOf(downloader(user).fetch(_file(), root: root));
      expect(e2.kind, HfFailureKind.refusedRedirect);
      expect(user.requests, hasLength(1));
    });

    test('the CDN passes', () async {
      final hub = _Hub([
        (_) => _redirect('https://cas-bridge.xethub.hf.co/x?sig=secret'),
        (_) => _ok(_content),
      ]);
      final result = await downloader(hub).fetch(_file(), root: root);
      expect(result, HfFetchResult.downloaded);
      expect(File(dest()).readAsBytesSync(), _content);
      expect(File(part()).existsSync(), isFalse);
      expect(hub.requests.first.url, _file().url);
      expect(hub.requests.last.url.host, 'cas-bridge.xethub.hf.co');
      expect(hub.requests.first.headers, _headers);
      expect(hub.requests.last.headers, _headers);
    });

    test('a relative redirect stays on huggingface.co', () async {
      final hub = _Hub([
        (_) => _redirect('/api/resolve-cache/models/x', status: 307),
        (_) => _ok(_content),
      ]);
      await downloader(hub).fetch(_file(), root: root);
      expect(hub.requests.last.url.host, 'huggingface.co');
      expect(hub.requests.last.url.path, '/api/resolve-cache/models/x');
    });

    test('a redirect to cdn-lfs.huggingface.co is refused', () async {
      final hub = _Hub([
        (_) => _redirect('https://cdn-lfs.huggingface.co/x', status: 301),
      ]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.refusedRedirect);
    });

    test('six redirects are too many, five are not', () async {
      final six = _Hub([
        for (var i = 0; i < 6; i++)
          (_) => _redirect('https://cdn-lfs.hf.co/hop$i'),
      ]);
      final e = await failureOf(downloader(six).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.tooManyRedirects);
      expect(e.message, 'Troppi rimandi (più di 5): scaricamento rifiutato');

      final five = _Hub([
        for (var i = 0; i < 5; i++)
          (_) => _redirect('https://cdn-lfs.hf.co/hop$i'),
        (_) => _ok(_content),
      ]);
      expect(
        await downloader(five).fetch(_file(), root: root),
        HfFetchResult.downloaded,
      );
    });

    test('messages name the host, never the signed address', () async {
      final hub = _Hub([
        (_) => _redirect('https://cas-bridge.xethub.hf.co/x?X-Amz-Signature=s'),
        (_) => throw const SocketException('down'),
      ]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.network);
      expect(e.message, 'cas-bridge.xethub.hf.co non raggiungibile');
      expect(e.message, isNot(contains('Signature')));
    });
  });

  group('the bytes', () {
    test('a hash mismatch deletes the file', () async {
      final hub = _Hub([(_) => _ok(utf8.encode('9876543210'))]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.hashMismatch);
      expect(
        e.message,
        "Il file non corrisponde (SHA-256 diverso): l'ho cancellato.",
      );
      expect(e.resumable, isFalse);
      expect(File(dest()).existsSync(), isFalse);
      expect(File(part()).existsSync(), isFalse);
    });

    test('Range resumes from the .part', () async {
      leftPart(_content.sublist(0, 4));
      final hub = _Hub([(_) => _partial(_content.sublist(4), 'bytes 4-9/10')]);
      final progress = <int>[];
      final result = await downloader(
        hub,
      ).fetch(_file(), root: root, onProgress: (done, _) => progress.add(done));
      expect(result, HfFetchResult.downloaded);
      expect(
        sha256.convert(File(dest()).readAsBytesSync()).toString(),
        sha256.convert(_content).toString(),
      );
      expect(hub.requests.single.rangeStart, 4);
      expect(hub.requests.single.headers, {
        'User-Agent': 'BrainiacPlus',
        'Accept-Encoding': 'identity',
        'Range': 'bytes=4-',
      });
      expect(progress.last, 10);
      expect(File(part()).existsSync(), isFalse);
    });

    test('Range travels with every redirect', () async {
      leftPart(_content.sublist(0, 4));
      final hub = _Hub([
        (_) => _redirect('https://cdn-lfs-us-1.hf.co/x'),
        (_) => _partial(_content.sublist(4), 'bytes 4-9/10'),
      ]);
      await downloader(hub).fetch(_file(), root: root);
      for (final r in hub.requests) {
        expect(r.headers['Range'], 'bytes=4-');
        expect(r.rangeStart, 4);
      }
      expect(File(dest()).readAsBytesSync(), _content);
    });

    test('a server that ignores Range restarts cleanly', () async {
      leftPart(utf8.encode('zzzz'));
      final hub = _Hub([(_) => _ok(_content)]);
      final result = await downloader(hub).fetch(_file(), root: root);
      expect(result, HfFetchResult.downloaded);
      expect(File(dest()).readAsBytesSync(), _content);
    });

    test('a 206 at the wrong offset starts over', () async {
      leftPart(_content.sublist(0, 4));
      final hub = _Hub([(_) => _partial(_content.sublist(2), 'bytes 2-9/10')]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.wrongRange);
      expect(
        e.message,
        'Hugging Face ha mandato un pezzo sbagliato: si riparte da capo',
      );
      expect(File(part()).existsSync(), isFalse);
      expect(File(dest()).existsSync(), isFalse);
    });

    test("a size that is not the catalog's fails before writing", () async {
      final hub = _Hub([(_) => _ok(_content, contentLength: 11)]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.oversize);
      expect(
        e.message,
        'Il file su Hugging Face non è quello atteso (11 byte invece di 10)',
      );
      expect(File(part()).existsSync(), isFalse);
      expect(File(dest()).existsSync(), isFalse);
    });

    test('a 206 whose total is not the catalog size fails too', () async {
      leftPart(_content.sublist(0, 4));
      final hub = _Hub([(_) => _partial(_content.sublist(4), 'bytes 4-9/12')]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.oversize);
      expect(
        e.message,
        'Il file su Hugging Face non è quello atteso (12 byte invece di 10)',
      );
      expect(File(part()).existsSync(), isFalse);
    });

    test('a server that sends too much is cut', () async {
      final hub = _Hub([
        (_) => _ok(utf8.encode('0123456789ab'), length: false),
      ]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.oversize);
      expect(e.message, "Il file è più grande del previsto: l'ho cancellato.");
      expect(File(part()).existsSync(), isFalse);
      expect(File(dest()).existsSync(), isFalse);
    });

    test('a whole .part answered with 416 is verified, not fetched', () async {
      leftPart(_content);
      final hub = _Hub([(_) => HfResponse(status: 416)]);
      final result = await downloader(hub).fetch(_file(), root: root);
      expect(result, HfFetchResult.downloaded);
      expect(hub.requests.single.headers['Range'], 'bytes=10-');
      expect(File(dest()).readAsBytesSync(), _content);
    });

    test(
      'a whole .part answered with 416 counts as done before its check',
      () async {
        leftPart(_content);
        final progress = <int>[];
        await downloader(_Hub([(_) => HfResponse(status: 416)])).fetch(
          _file(),
          root: root,
          onProgress: (done, _) => progress.add(done),
        );
        expect(progress, [10]);
      },
    );

    test('a .part longer than the file is thrown away first', () async {
      leftPart(utf8.encode('0123456789abc'));
      final hub = _Hub([(_) => _ok(_content)]);
      await downloader(hub).fetch(_file(), root: root);
      expect(hub.requests.single.rangeStart, isNull);
      expect(hub.requests.single.headers, _headers);
      expect(File(dest()).readAsBytesSync(), _content);
    });

    test('another answer is an http failure that can resume', () async {
      final hub = _Hub([(_) => HfResponse(status: 503)]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.http);
      expect(e.message, 'Hugging Face ha risposto 503');
      expect(e.resumable, isTrue);
    });
  });

  group('the destination', () {
    test('path traversal is refused before any request', () async {
      final hub = _Hub([]);
      final e = await failureOf(
        downloader(
          hub,
        ).fetch(_file(path: '../../.ssh/x.safetensors'), root: root),
      );
      expect(e.kind, HfFailureKind.unsafePath);
      expect(hub.requests, isEmpty);
      expect(
        HfFileDownloader.unsafeDestination(
          root,
          _file(path: '../../.ssh/x.safetensors'),
          home: home,
        ),
        isNotNull,
      );
    });

    // Review files-nul-name: dart:io cuts a path at a NUL, so the extension
    // checked would not be the one written.
    test('a control character in a name or a folder is refused before any '
        'request', () async {
      for (final file in [
        _file(path: 'sd15_fast.ckpt\u0000.safetensors'),
        _file(path: 'line\nbreak.safetensors'),
        _file(path: 'sub\u0001/x.safetensors'),
        _file(path: 'del\u007f.safetensors'),
      ]) {
        expect(
          HfFileDownloader.unsafeDestination(root, file, home: home),
          'Il nome del file ha un carattere di controllo: non lo scarico',
          reason: file.path.codeUnits.toString(),
        );
        final hub = _Hub([]);
        final e = await failureOf(downloader(hub).fetch(file, root: root));
        expect(e.kind, HfFailureKind.unsafePath);
        expect(hub.requests, isEmpty);
      }
    });

    test('the wider folders: models yes, code and whole repos no', () {
      for (final folder in ['upscale_models', 'controlnet']) {
        expect(
          HfFileDownloader.unsafeDestination(
            root,
            _file(folder: folder, path: 'x.safetensors'),
            home: home,
          ),
          isNull,
          reason: folder,
        );
      }
      for (final folder in [
        'custom_nodes',
        'configs',
        'diffusers',
        'huggingface',
      ]) {
        expect(
          HfFileDownloader.unsafeDestination(
            root,
            _file(folder: folder, path: 'x.safetensors'),
            home: home,
          ),
          isNotNull,
          reason: folder,
        );
      }
    });

    test('a symlink on the way is refused', () async {
      final elsewhere = Directory(p.join(tmp.path, 'elsewhere'))..createSync();

      // A folder of the root that is a link.
      Link(p.join(root, 'text_encoders')).createSync(elsewhere.path);
      final hub = _Hub([]);
      final e1 = await failureOf(
        downloader(hub).fetch(
          _file(folder: 'text_encoders', path: 'x.safetensors'),
          root: root,
        ),
      );
      expect(e1.kind, HfFailureKind.unsafePath);

      // The destination itself.
      Directory(p.join(root, 'vae')).createSync();
      Link(dest()).createSync(p.join(elsewhere.path, 'target'));
      final e2 = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e2.kind, HfFailureKind.unsafePath);

      // A link between home and the root.
      final real = Directory(p.join(tmp.path, 'real', 'comfyui'))
        ..createSync(recursive: true);
      Link(p.join(tmp.path, 'linked')).createSync(p.dirname(real.path));
      final linkedRoot = p.join(tmp.path, 'linked', 'comfyui');
      final e3 = await failureOf(
        downloader(hub).fetch(_file(), root: linkedRoot),
      );
      expect(e3.kind, HfFailureKind.unsafePath);
      expect(hub.requests, isEmpty);
      expect(Directory(p.join(real.path, 'vae')).existsSync(), isFalse);
    });

    test('a .part that is a link is refused', () async {
      Directory(parts).createSync(recursive: true);
      Link(part()).createSync(p.join(tmp.path, 'somewhere'));
      final hub = _Hub([]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.unsafePath);
      expect(hub.requests, isEmpty);
    });

    test('a downloads folder that is a link is refused', () async {
      final elsewhere = Directory(p.join(tmp.path, 'elsewhere'))..createSync();
      Directory(p.dirname(parts)).createSync(recursive: true);
      Link(parts).createSync(elsewhere.path);
      final hub = _Hub([]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.unsafePath);
      expect(hub.requests, isEmpty);
      expect(elsewhere.listSync(), isEmpty);
    });

    test(
      "nothing waits in the models folder: the .part is in the app's",
      () async {
        final body = StreamController<List<int>>();
        final hub = _Hub([
          (_) => HfResponse(status: 200, contentLength: 10, body: body.stream),
        ]);
        body.add(_content.sublist(0, 3));
        await failureOf(downloader(hub).fetch(_file(), root: root));
        expect(File(part()).lengthSync(), 3);
        expect(File('${dest()}.part').existsSync(), isFalse);
        expect(Directory(p.join(root, 'vae')).listSync(), isEmpty);
        await body.close();
      },
    );

    test('a missing root is refused, never created', () async {
      final missing = p.join(tmp.path, 'nothing', 'comfyui');
      final hub = _Hub([]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: missing));
      expect(e.kind, HfFailureKind.unsafePath);
      expect(e.message, 'Manca la cartella dei modelli di ComfyUI: $missing');
      expect(Directory(missing).existsSync(), isFalse);
      expect(hub.requests, isEmpty);
    });

    test('only .safetensors and .gguf', () async {
      final hub = _Hub([]);
      final e = await failureOf(
        downloader(hub).fetch(_file(path: 'model.ckpt'), root: root),
      );
      expect(e.kind, HfFailureKind.unsafePath);
      expect(hub.requests, isEmpty);
    });

    test('only the folders ComfyUI reads models from', () async {
      final hub = _Hub([]);
      final e = await failureOf(
        downloader(hub).fetch(_file(folder: 'custom_nodes'), root: root),
      );
      expect(e.kind, HfFailureKind.unsafePath);
      expect(hub.requests, isEmpty);
    });

    test('a same-named file with another hash is never overwritten', () async {
      Directory(p.join(root, 'vae')).createSync();
      final mine = utf8.encode('mine-not-yours');
      File(dest()).writeAsBytesSync(mine);
      final hub = _Hub([(_) => _ok(_content)]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.conflict);
      expect(e.message, 'Esiste già un flux2-vae.safetensors diverso');
      expect(File(dest()).readAsBytesSync(), mine);
      expect(hub.requests, isEmpty);
    });

    test('the same file already there needs no network', () async {
      Directory(p.join(root, 'vae')).createSync();
      File(dest()).writeAsBytesSync(_content);
      final hub = _Hub([]);
      final result = await downloader(hub).fetch(_file(), root: root);
      expect(result, HfFetchResult.alreadyThere);
      expect(hub.requests, isEmpty);
    });

    test('a file already in place counts as done before its check', () async {
      Directory(p.join(root, 'vae')).createSync();
      File(dest()).writeAsBytesSync(_content);
      final progress = <int>[];
      await downloader(
        _Hub([]),
      ).fetch(_file(), root: root, onProgress: (done, _) => progress.add(done));
      // Its hash can take a minute for 11 GB: the bar is not left at 0 %.
      expect(progress, [10]);
    });

    test('a file already in place drops a .part left for it', () async {
      Directory(p.join(root, 'vae')).createSync();
      File(dest()).writeAsBytesSync(_content);
      leftPart(_content.sublist(0, 4));
      final result = await downloader(_Hub([])).fetch(_file(), root: root);
      expect(result, HfFetchResult.alreadyThere);
      expect(File(part()).existsSync(), isFalse);
    });

    test('the same file put in place meanwhile: the .part goes, nothing '
        'is replaced', () async {
      final hub = _Hub([
        (_) {
          File(dest()).writeAsBytesSync(_content);
          return _ok(_content);
        },
      ]);
      final result = await downloader(hub).fetch(_file(), root: root);
      expect(result, HfFetchResult.alreadyThere);
      expect(File(part()).existsSync(), isFalse);
      expect(File(dest()).readAsBytesSync(), _content);
    });

    test(
      'another file put there meanwhile: the verified .part waits',
      () async {
        final mine = utf8.encode('mine-not-yours');
        final hub = _Hub([
          (_) {
            File(dest()).writeAsBytesSync(mine);
            return _ok(_content);
          },
        ]);
        final e = await failureOf(downloader(hub).fetch(_file(), root: root));
        expect(e.kind, HfFailureKind.conflict);
        expect(File(dest()).readAsBytesSync(), mine);
        // Whole and verified: once the other file moves, a new try only
        // renames it.
        expect(File(part()).readAsBytesSync(), _content);
      },
    );

    test('deletePart removes a .part, and a link only as a link', () {
      leftPart(_content.sublist(0, 4));
      final d = downloader(_Hub([]));
      d.deletePart(_file());
      expect(File(part()).existsSync(), isFalse);

      final other = File(p.join(tmp.path, 'other'))..writeAsStringSync('keep');
      Link(part()).createSync(other.path);
      d.deletePart(_file());
      expect(
        FileSystemEntity.typeSync(part(), followLinks: false),
        FileSystemEntityType.notFound,
      );
      expect(other.readAsStringSync(), 'keep');
    });

    test('missing folders under the root are made', () async {
      final hub = _Hub([(_) => _ok(_content)]);
      await downloader(hub).fetch(
        _file(folder: 'checkpoints', path: 'sd15/model.safetensors'),
        root: root,
      );
      expect(
        File(
          p.join(root, 'checkpoints', 'sd15', 'model.safetensors'),
        ).existsSync(),
        isTrue,
      );
    });
  });

  group('what is left to fetch', () {
    test('the bytes in the .part are not fetched again', () {
      final d = downloader(_Hub([]));
      expect(d.partialBytes(_file()), 0);
      expect(d.bytesToFetch(_file(), root: root), 10);
      leftPart(_content.sublist(0, 4));
      expect(d.partialBytes(_file()), 4);
      expect(d.bytesToFetch(_file(), root: root), 6);
    });

    test('a .part longer than its file counts for nothing', () {
      leftPart(utf8.encode('0123456789abc'));
      final d = downloader(_Hub([]));
      expect(d.partialBytes(_file()), 0);
      expect(d.bytesToFetch(_file(), root: root), 10);
    });

    test('a .part that is a link counts for nothing', () {
      Directory(parts).createSync(recursive: true);
      final other = File(p.join(tmp.path, 'other'))..writeAsBytesSync([1, 2]);
      Link(part()).createSync(other.path);
      expect(downloader(_Hub([])).partialBytes(_file()), 0);
    });

    test('a file already in place needs nothing', () {
      Directory(p.join(root, 'vae')).createSync();
      File(dest()).writeAsBytesSync(_content);
      leftPart(_content.sublist(0, 4));
      expect(downloader(_Hub([])).bytesToFetch(_file(), root: root), 0);
    });
  });

  group('links planted while the request is out', () {
    // ComfyUI's container mounts the models folder and runs code as the
    // same user: between the checks and the writing it can put a link
    // anywhere in that folder.
    late File victim;

    setUp(() {
      victim = File(p.join(tmp.path, 'victim_outside_models.txt'))
        ..writeAsStringSync('USER DATA THAT MUST SURVIVE');
    });

    test('a link where the old .part went gets no byte', () async {
      final hub = _Hub([
        (_) {
          Link('${dest()}.part').createSync(victim.path);
          return _ok(_content);
        },
      ]);
      final result = await downloader(hub).fetch(_file(), root: root);
      expect(result, HfFetchResult.downloaded);
      expect(victim.readAsStringSync(), 'USER DATA THAT MUST SURVIVE');
      expect(
        FileSystemEntity.typeSync(dest(), followLinks: false),
        FileSystemEntityType.file,
      );
      expect(File(dest()).readAsBytesSync(), _content);
    });

    test('a link put as the destination is never written through', () async {
      final hub = _Hub([
        (_) {
          Link(dest()).createSync(victim.path);
          return _ok(_content);
        },
      ]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.conflict);
      expect(victim.readAsStringSync(), 'USER DATA THAT MUST SURVIVE');
      expect(
        FileSystemEntity.typeSync(dest(), followLinks: false),
        FileSystemEntityType.link,
      );
    });

    test('a folder swapped for a link before the move is refused', () async {
      final elsewhere = Directory(p.join(tmp.path, 'elsewhere'))..createSync();
      final hub = _Hub([
        (_) {
          final vae = Directory(p.join(root, 'vae'));
          vae.deleteSync(recursive: true);
          Link(vae.path).createSync(elsewhere.path);
          return _ok(_content);
        },
      ]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.unsafePath);
      expect(elsewhere.listSync(), isEmpty);
    });

    test('even a .part swapped for a link is never opened', () async {
      final hub = _Hub([
        (_) {
          Directory(parts).createSync(recursive: true);
          Link(part()).createSync(victim.path);
          return _ok(_content);
        },
      ]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.unsafePath);
      expect(victim.readAsStringSync(), 'USER DATA THAT MUST SURVIVE');
    });
  });

  group('stopping', () {
    test('cancel keeps the .part for Riprova', () async {
      final body = StreamController<List<int>>();
      final hub = _Hub([
        (_) => HfResponse(status: 200, contentLength: 10, body: body.stream),
      ]);
      final cancel = HfCancel();
      final arrived = Completer<void>();
      final fetch = downloader(hub).fetch(
        _file(),
        root: root,
        cancel: cancel,
        onProgress: (done, _) {
          if (done >= 3 && !arrived.isCompleted) arrived.complete();
        },
      );
      body.add(_content.sublist(0, 3));
      await arrived.future;
      cancel.cancel();
      final e = await failureOf(fetch);
      expect(e.kind, HfFailureKind.cancelled);
      expect(e.resumable, isTrue);
      expect(cancel.cancelled, isTrue);
      expect(File(part()).lengthSync(), 3);
      expect(File(dest()).existsSync(), isFalse);
      await body.close();
    });

    test('a cancel before the start asks nothing', () async {
      final hub = _Hub([]);
      final cancel = HfCancel()..cancel();
      final e = await failureOf(
        downloader(hub).fetch(_file(), root: root, cancel: cancel),
      );
      expect(e.kind, HfFailureKind.cancelled);
      expect(hub.requests, isEmpty);
    });

    test('a silent server fails and keeps the .part', () async {
      final body = StreamController<List<int>>();
      final hub = _Hub([
        (_) => HfResponse(status: 200, contentLength: 10, body: body.stream),
      ]);
      body.add(_content.sublist(0, 3));
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.network);
      expect(e.message, 'huggingface.co non manda più dati');
      expect(e.resumable, isTrue);
      expect(File(part()).lengthSync(), 3);
      await body.close();
    });

    test('an unreachable host is a network failure that can resume', () async {
      final hub = _Hub([(_) => throw const SocketException('no route')]);
      final e = await failureOf(downloader(hub).fetch(_file(), root: root));
      expect(e.kind, HfFailureKind.network);
      expect(e.message, 'huggingface.co non raggiungibile');
      expect(e.resumable, isTrue);
    });
  });
}
