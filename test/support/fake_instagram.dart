import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/video_facts.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_publisher.dart';
import 'package:http/http.dart' as http;

/// A key with the shape of a real one, made up.
final kFakeInstagramKey = 'EAA${'k1Z9' * 40}';

/// A post that can go out, with no file behind it.
final kFakeInstagramPost = InstagramPost(
  account: const InstagramAccount(
    id: '17841400000000001',
    username: 'casa.di.prova',
  ),
  kind: InstagramPostKind.reel,
  video: const VideoFile(
    path: '/video/reel.mp4',
    bytes: 18 << 20,
    sha256: 'ab',
    facts: VideoFacts(
      quickTime: false,
      duration: Duration(seconds: 32),
      width: 1080,
      height: 1920,
      fps: 30,
      videoCodec: 'avc1',
      audioCodec: 'mp4a',
    ),
  ),
  caption: 'Tre idee per domani.',
  collaborators: const ['bottega_di_prova'],
  madeWithAi: true,
);

/// A door for publishing that stands still at one moment of a post.
class HeldInstagramPublisher extends InstagramPublisher {
  HeldInstagramPublisher(super.ref, InstagramJob job) {
    state = job;
  }
}

const _mine = {'id': '17841400000000001', 'username': 'casa.di.prova'};
const _other = {'id': '17841400000000002', 'username': 'bottega_di_prova'};

/// Meta as the app sees it, in memory: the profiles, the day's count, the
/// prepared posts with the bytes that got there, and what is public. The
/// tests make it drop the line or say no.
class FakeInstagram {
  FakeInstagram({this.key, this.used = 2, this.total = 50, this.rounds = 1});

  /// The key it accepts; any one when null.
  final String? key;
  int used;
  int total;

  /// How many times a prepared post is still being worked on.
  int rounds;
  List<Map<String, String>> accounts = [_mine, _other];

  /// Every request, in order: `GET me/assigned_instagram_accounts`.
  final calls = <String>[];

  /// The body of every prepared post.
  final prepared = <Map<String, Object?>>[];
  final posts = <String, FakePost>{};

  /// The posts everyone can see, in order.
  List<FakePost> get public => [..._public];
  final _public = <FakePost>[];

  /// The next answers, instead of the real ones, to calls that start with a
  /// text: `sayNo['POST'] = [...]`. A null lets that call through.
  final instead = <String, List<FakeAnswer?>>{};

  /// How many bytes each upload lets through before the line drops.
  final dropAfter = <int>[];

  /// The part of the file after which an upload stands still for good.
  double? holdAt;

  final _uploads = <Future<void>>[];

  /// When every upload has come to its end, whichever it was.
  Future<void> get quiet => Future.wait([..._uploads]);

  http.Client open() => _FakeClient(this);

  void refuse(
    String call, {
    required int code,
    int? subcode,
    String message = 'no',
    String? forPeople,
    int status = 400,
    int times = 1,
  }) => instead.putIfAbsent(call, () => []).addAll([
    for (var i = 0; i < times; i++)
      FakeAnswer(status, {
        'error': {
          'message': message,
          'type': 'OAuthException',
          'code': code,
          'error_subcode': ?subcode,
          'is_transient': false,
          'error_user_msg': ?forPeople,
          'fbtrace_id': 'A6LJylpZRKw2xKLFsAP-cJh',
        },
      }),
  ]);

  /// The line drops before the answer; with [after] Meta did it anyway.
  void drop(String call, {bool after = false, int times = 1}) => instead
      .putIfAbsent(call, () => [])
      .addAll([for (var i = 0; i < times; i++) FakeAnswer.lost(after: after)]);

  /// Meta does it, and what comes back does not say so: a fault of its own, or
  /// somebody else's page on the way.
  void garble(String call, int status, Object body) => instead
      .putIfAbsent(call, () => [])
      .add(FakeAnswer(status, body, after: true));

  /// [closed] is when the app lets go of the connection.
  Future<http.StreamedResponse> _answer(
    http.BaseRequest request, [
    Completer<void>? closed,
  ]) async {
    final url = request.url;
    if (url.scheme != 'https' || request.followRedirects) {
      throw StateError('not a safe request: $url');
    }
    final toUpload = url.host == 'rupload.facebook.com';
    if (!toUpload && url.host != 'graph.facebook.com') {
      throw StateError('another host: $url');
    }
    final said = request.headers['authorization'];
    if (url.toString().contains('EAA')) throw StateError('key in the address');
    if (key != null && said != '${toUpload ? 'OAuth' : 'Bearer'} $key') {
      return _json(400, {
        'error': {
          'message': 'Invalid OAuth access token.',
          'type': 'OAuthException',
          'code': 190,
        },
      });
    }
    final path = url.path.replaceFirst('/v27.0/', '');
    final call = toUpload
        ? 'SEND ${url.pathSegments.last}'
        : '${request.method} $path';
    calls.add(call);
    final body = request.method == 'GET' || toUpload
        ? ''
        : await request.finalize().bytesToString();
    for (final MapEntry(key: start, value: answers) in instead.entries) {
      if (!call.startsWith(start) || answers.isEmpty) continue;
      final answer = answers.removeAt(0);
      if (answer == null) break;
      if (answer.after) _do(request, path, body);
      if (answer.isLost) throw http.ClientException('Connection closed', url);
      return _json(answer.status, answer.body);
    }
    if (!toUpload) return _do(request, path, body);
    final upload = _receive(
      request,
      url.pathSegments.last,
      closed ?? Completer(),
    );
    _uploads.add(upload.then((_) {}, onError: (_) {}));
    return upload;
  }

  http.StreamedResponse _do(http.BaseRequest request, String path, String b) {
    final json = b.isEmpty ? const {} : jsonDecode(b) as Map<String, Object?>;
    if (path == 'me/assigned_instagram_accounts') {
      return _json(200, {'data': accounts, 'paging': <String, Object?>{}});
    }
    if (path.endsWith('/content_publishing_limit')) {
      return _json(200, {
        'data': [
          {
            'quota_usage': used,
            'config': {'quota_total': total, 'quota_duration': 86400},
          },
        ],
      });
    }
    final owner = path.split('/').first;
    if (path.endsWith('/media') && request.method == 'POST') {
      prepared.add(json.cast());
      final id = '1788${posts.length.toString().padLeft(8, '0')}';
      posts[id] = FakePost(id, owner, json.cast(), rounds);
      return _json(200, {
        'id': id,
        'uri': 'https://rupload.facebook.com/ig-api-upload/v27.0/$id',
      });
    }
    if (path.endsWith('/media_publish')) {
      final post = posts[json['creation_id']];
      if (post == null || post.isPublic || post.isExpired) {
        return _json(400, _gone);
      }
      post.isPublic = true;
      _public.add(post);
      used++;
      return _json(200, {'id': post.mediaId, 'config_issue': ?post.issue});
    }
    if (path.endsWith('/media')) {
      return _json(200, {
        'data': [
          for (final p in _public.reversed)
            if (p.owner == owner && p.body['media_type'] == 'REELS') p.media,
        ],
      });
    }
    final post = posts[path];
    if (post != null) return _json(200, post.status());
    for (final p in _public) {
      if (p.mediaId == path) return _json(200, p.media);
    }
    return _json(400, {
      'error': {
        'message': 'Unsupported get request.',
        'type': 'GraphMethodException',
        'code': 100,
        'error_subcode': 33,
      },
    });
  }

  static const _gone = {
    'error': {
      'message': 'Fatal',
      'type': 'OAuthException',
      'code': 24,
      'error_subcode': 2207006,
      'error_user_msg': 'The media cannot be found',
    },
  };

  Future<http.StreamedResponse> _receive(
    http.BaseRequest request,
    String id,
    Completer<void> closed,
  ) async {
    final post = posts[id]!;
    final offset = int.parse(request.headers['offset']!);
    post.size = int.parse(request.headers['file_size']!);
    if (offset != post.bytes.length) {
      throw StateError('offset $offset, but ${post.bytes.length} are here');
    }
    if (request.contentLength != post.size - offset) {
      throw StateError('content-length ${request.contentLength}');
    }
    final room = dropAfter.isEmpty ? null : dropAfter.removeAt(0);
    var got = 0;
    await for (final piece in request.finalize()) {
      if (closed.isCompleted) {
        throw http.ClientException('Connection closed', request.url);
      }
      if (room != null && got + piece.length > room) {
        post.bytes.add(piece.sublist(0, room - got));
        throw http.ClientException('Connection reset by peer', request.url);
      }
      got += piece.length;
      post.bytes.add(piece);
      if (holdAt case final part? when post.bytes.length >= part * post.size) {
        await closed.future;
        throw http.ClientException('Connection closed', request.url);
      }
    }
    return _json(200, {'success': true, 'message': 'Upload successful.'});
  }
}

class FakeAnswer {
  FakeAnswer(this.status, this.body, {this.after = false}) : isLost = false;
  FakeAnswer.lost({required this.after}) : isLost = true, status = 0, body = '';

  final int status;

  /// A map, sent as JSON, or a text sent as it is.
  final Object body;
  final bool isLost;

  /// Whether Meta did what was asked all the same.
  final bool after;
}

class FakePost {
  FakePost(this.id, this.owner, this.body, this._rounds);

  final String id;
  final String owner;
  final Map<String, Object?> body;
  int _rounds;
  final bytes = BytesBuilder();
  int size = -1;
  bool isPublic = false;

  /// A day has passed since it was prepared.
  bool isExpired = false;

  /// What Instagram drops while publishing (`CAPTION_NOT_ATTACHED`).
  String? issue;

  /// The subcode it fails with once the file is there.
  int? failsWith;

  String get mediaId => '1799${id.substring(4)}';

  Map<String, Object?> get media => {
    'id': mediaId,
    'caption': ?body['caption'],
    'media_type': 'VIDEO',
    'media_product_type': body['media_type'] == 'REELS' ? 'REELS' : 'STORY',
    'permalink': 'https://www.instagram.com/reel/$id/',
    'timestamp': DateTime.now().toUtc().toIso8601String(),
    'like_count': 3,
    'comments_count': 1,
  };

  Map<String, Object?> status() {
    final whole = bytes.length == size;
    final code = isPublic
        ? 'PUBLISHED'
        : isExpired
        ? 'EXPIRED'
        : !whole || _rounds-- > 0
        ? 'IN_PROGRESS'
        : failsWith != null
        ? 'ERROR'
        : 'FINISHED';
    return {
      'id': id,
      'status_code': code,
      'status': code == 'ERROR'
          ? 'Error: Media upload has failed with error code $failsWith'
          : code,
      'video_status': {
        'uploading_phase': {
          'status': whole ? 'complete' : 'in_progress',
          'bytes_transferred': bytes.length,
        },
        'processing_phase': {'status': 'not_started'},
      },
    };
  }
}

http.StreamedResponse _json(int status, Object body) => http.StreamedResponse(
  Stream.value(utf8.encode(body is String ? body : jsonEncode(body))),
  status,
);

class _FakeClient extends http.BaseClient {
  _FakeClient(this._meta);
  final FakeInstagram _meta;
  final _closed = Completer<void>();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (_closed.isCompleted) {
      throw http.ClientException('Client is already closed.');
    }
    return _meta._answer(request, _closed);
  }

  /// As a real one does, it also cuts what is still travelling.
  @override
  void close() {
    if (!_closed.isCompleted) _closed.complete();
  }
}

/// The fake behind a real connection: a server on this computer, and clients
/// that go there instead of Meta's two hosts.
class FakeInstagramServer {
  FakeInstagramServer._(this._server, this._meta) {
    _server.listen(_serve);
  }

  static Future<FakeInstagramServer> start(FakeInstagram meta) async =>
      FakeInstagramServer._(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        meta,
      );

  final HttpServer _server;
  final FakeInstagram _meta;

  /// How many of the next uploads are taken and never read.
  int asleep = 0;

  /// Uploads cut by the other side.
  int cut = 0;

  http.Client open() => _ToServer(_server.port);
  Future<void> close() => _server.close(force: true);

  Future<void> _serve(HttpRequest request) async {
    final host = request.headers.value(_ToServer.wasFor)!;
    if (host.startsWith('rupload') && asleep > 0) {
      asleep--;
      return;
    }
    final asked = _Relayed(
      request.method,
      request.uri.replace(scheme: 'https', host: host),
      request.handleError((Object e) {
        cut++;
        throw e;
      }),
    )..contentLength = request.contentLength < 0 ? null : request.contentLength;
    request.headers.forEach((name, all) => asked.headers[name] = all.first);
    try {
      final answer = await _meta._answer(asked..followRedirects = false);
      request.response.statusCode = answer.statusCode;
      await request.response.addStream(answer.stream);
      await request.response.close();
    } on http.ClientException {
      // Letting go of a body halfway drops the line.
    } on HttpException {
      // The app closed the connection.
    }
  }
}

class _ToServer extends http.BaseClient {
  _ToServer(this._port);
  static const wasFor = 'x-was-for';
  final int _port;
  final _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _inner.send(
    _Relayed(
        request.method,
        request.url.replace(scheme: 'http', host: '127.0.0.1', port: _port),
        request.finalize(),
      )
      ..headers.addAll({...request.headers, wasFor: request.url.host})
      ..followRedirects = request.followRedirects
      ..contentLength = request.contentLength,
  );

  @override
  void close() => _inner.close();
}

class _Relayed extends http.BaseRequest {
  _Relayed(super.method, super.url, this._body);
  final Stream<List<int>> _body;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_body);
  }
}

/// A video made by hand: the pieces the app reads in an MP4 or a MOV, then
/// [weight] bytes that change with [seed].
Uint8List fakeVideo({
  String brand = 'isom',
  double seconds = 12,
  int width = 1080,
  int height = 1920,
  double fps = 30,
  String? video = 'avc1',
  String? audio = 'mp4a',
  bool indexFirst = true,
  bool turned = false,
  bool long = false,
  int weight = 4000,
  int seed = 1,
}) {
  const scale = 1000;
  final units = (seconds * scale).round();
  List<int> times(int before) => [
    ..._u32(long ? 1 << 24 : 0),
    ...List.filled(long ? 16 : 8, 0),
    ..._u32(scale),
    ...long ? _u64(units) : _u32(units),
    ...List.filled(before, 0),
  ];
  List<int> track(String kind, String codec, List<int> size, int frames) {
    final turn = turned && kind == 'vide';
    return _box('trak', [
      ..._box('tkhd', [
        ..._u32(long ? 1 << 24 : 0),
        ...List.filled(long ? 48 : 36, 0),
        ..._u32(turn ? 0 : 0x10000),
        ..._u32(turn ? 0x10000 : 0),
        ..._u32(0),
        ..._u32(turn ? 0xFFFF0000 : 0),
        ..._u32(turn ? 0 : 0x10000),
        ...List.filled(12, 0),
        ..._u32(0x40000000),
        ...size,
      ]),
      ..._box('mdia', [
        ..._box('mdhd', times(4)),
        ..._box('hdlr', [
          ...List.filled(8, 0),
          ...kind.codeUnits,
          ...List.filled(13, 0),
        ]),
        ..._box(
          'minf',
          _box('stbl', [
            ..._box('stsd', [
              ..._u32(0),
              ..._u32(1),
              ..._box(codec, List.filled(78, 0)),
            ]),
            ..._box('stts', [
              ..._u32(0),
              ..._u32(1),
              ..._u32(frames),
              ..._u32(1),
            ]),
          ]),
        ),
      ]),
    ]);
  }

  final index = _box('moov', [
    ..._box('mvhd', times(80)),
    if (video != null)
      ...track('vide', video, [
        ..._u32((turned ? height : width) << 16),
        ..._u32((turned ? width : height) << 16),
      ], (seconds * fps).round()),
    if (audio != null) ...track('soun', audio, List.filled(8, 0), 1),
  ]);
  final pictures = _box('mdat', [
    for (var i = 0; i < weight; i++) (i * 31 + seed * 7 + i ~/ 251) & 0xFF,
  ]);
  return Uint8List.fromList([
    ..._box('ftyp', [...brand.codeUnits, ..._u32(512), ...brand.codeUnits]),
    if (indexFirst) ...index,
    ...pictures,
    if (!indexFirst) ...index,
  ]);
}

/// [fakeVideo] written in [folder], with [megabytes] of nothing after it.
File writeFakeVideo(
  Directory folder,
  String name, {
  Uint8List? bytes,
  int megabytes = 0,
}) {
  final file = File('${folder.path}/$name')
    ..writeAsBytesSync(bytes ?? fakeVideo());
  if (megabytes > 0) {
    file
      ..writeAsBytesSync([
        ..._u32((megabytes << 20) + 8),
        ...'free'.codeUnits,
      ], mode: FileMode.append)
      ..writeAsBytesSync(Uint8List(megabytes << 20), mode: FileMode.append);
  }
  return file;
}

/// Deletes [folder] as soon as nobody has a file of it open. Windows refuses
/// until then. Linux does not mind, so there it is checked: otherwise a video
/// the app never lets go of would come out only on a Windows machine.
Future<void> deleteWhenFree(Directory folder) async {
  bool isHeld() =>
      Platform.isLinux &&
      Directory('/proc/self/fd').listSync(followLinks: false).any((one) {
        try {
          return (one as Link).targetSync().startsWith('${folder.path}/');
        } on FileSystemException {
          return false; // Closed in the meantime.
        }
      });
  for (var i = 0; ; i++) {
    try {
      if (isHeld()) throw FileSystemException('Still open', folder.path);
      return folder.deleteSync(recursive: true);
    } on FileSystemException {
      if (i == 100) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}

List<int> _box(String type, List<int> body) => [
  ..._u32(body.length + 8),
  ...type.codeUnits,
  ...body,
];
List<int> _u32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];
List<int> _u64(int v) => [..._u32(v >> 32), ..._u32(v & 0xFFFFFFFF)];
