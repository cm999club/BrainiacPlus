import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'instagram_post.dart';

/// Why Instagram, or the way to it, said no. The words for the person belong
/// to whoever shows them.
enum InstagramProblem {
  /// No connection, or it dropped halfway.
  network,

  /// Meta no longer accepts the key: expired, or taken back.
  keyExpired,

  /// The key is good, but may not do this.
  notAllowed,

  /// The person's Meta app wants its secret with every call
  /// (`appsecret_proof`): a switch in its settings.
  needsSecret,
  tooManyCalls,

  /// The day's posts are used up.
  dailyLimit,

  /// The account is restricted, or the post looks like spam to Instagram.
  restricted,
  videoFormat,
  captionTooLong,
  tooManyMentions,
  coverTooLate,

  /// The prepared post is not ready yet: the same one is tried again.
  notReady,

  /// The prepared post is no longer there: it starts again from the file.
  expired,

  /// A fault on Meta's side.
  temporary,

  /// Instagram was still working on the video after ten minutes.
  tooSlow,

  /// The file is not the one the person said yes to.
  fileChanged,

  /// The file cannot be read.
  fileUnreadable,

  /// The request to publish went out and no answer came back, not even when
  /// asked again: whether it is public, only Instagram knows.
  unclear,

  /// Anything else: [InstagramException.detail] has Meta's words.
  other;

  /// Whether the same request may work in a while.
  bool get mayPass => switch (this) {
    network || temporary || notReady => true,
    _ => false,
  };
}

class InstagramException implements Exception {
  const InstagramException(
    this.problem, {
    this.detail = '',
    this.code,
    this.subcode,
  });

  final InstagramProblem problem;

  /// What Meta said, on one line and never with the key in it.
  final String detail;
  final int? code;
  final int? subcode;

  /// Whether Meta itself refused, so what was asked did not happen. After
  /// anything else (a lost line, a page in the place of the answer, a fault of
  /// theirs) it may have happened all the same.
  bool get refused =>
      problem == InstagramProblem.notReady || code != null && !problem.mayPass;

  @override
  String toString() => [
    'Instagram: ${problem.name}',
    if (code != null) '($code${subcode == null ? '' : '/$subcode'})',
    if (detail.isNotEmpty) detail,
  ].join(' ');
}

/// How many posts of the day are used, by Instagram's own count.
typedef InstagramQuota = ({int used, int total});

/// A prepared post waiting for its bytes: its number, and where they go.
typedef InstagramUpload = ({String id, Uri to});

/// Where a prepared post is.
enum InstagramContainerState { working, ready, published, expired, failed }

typedef InstagramContainer = ({
  InstagramContainerState state,

  /// How many bytes Instagram already has.
  int received,

  /// Why it [InstagramContainerState.failed].
  InstagramException? error,
});

/// Something published on a profile.
class InstagramMedia {
  const InstagramMedia({
    required this.id,
    this.kind = '',
    this.caption = '',
    this.link,
    this.at,
    this.likes,
    this.comments,
  });

  final String id;

  /// Instagram's word for it (`REELS`, `FEED`, `STORY`).
  final String kind;
  final String caption;
  final Uri? link;
  final DateTime? at;

  /// Null when the owner hides them.
  final int? likes;
  final int? comments;
}

/// The version of the Graph API these calls were written for.
const kInstagramGraphVersion = 'v27.0';

const _graph = 'graph.facebook.com';
const _upload = 'rupload.facebook.com';

/// The few calls the app makes to Meta, and nothing else. The key travels
/// only in a header, only to the two hosts above, and a redirect is never
/// followed.
class InstagramApi {
  InstagramApi({
    required String key,
    http.Client Function() open = http.Client.new,
    this.limit = const Duration(seconds: 45),
    this.stall = const Duration(minutes: 3),
  }) : _key = key,
       _open = open,
       _http = open();

  final String _key;
  final http.Client Function() _open;
  final http.Client _http;

  /// The longest wait for an answer.
  final Duration limit;

  /// The longest an upload may stay still. Long: on a slow line the system
  /// may still be sending megabytes it already took.
  final Duration stall;

  void close() => _http.close();

  /// The profiles this key reaches.
  Future<List<InstagramAccount>> accounts() async {
    final answer = await _get('me/assigned_instagram_accounts', {
      'fields': 'id,username',
      'limit': '100',
    });
    return [
      for (final one in _list(answer['data'])) ?InstagramAccount.fromJson(one),
    ];
  }

  /// It also says whether the key may publish on [account]: Meta answers only
  /// to one that may.
  Future<InstagramQuota> quota(InstagramAccount account) async {
    final answer = await _get('${account.id}/content_publishing_limit', {
      'fields': 'quota_usage,config',
    });
    return switch (_list(answer['data']).firstOrNull) {
      {
        'quota_usage': final num used,
        'config': {'quota_total': final num total},
      } =>
        (used: used.toInt(), total: total.toInt()),
      _ => throw const InstagramException(
        InstagramProblem.other,
        detail: 'content_publishing_limit',
      ),
    };
  }

  /// Prepares [post] on Instagram: nobody sees it, and it goes away by itself
  /// after a day.
  Future<InstagramUpload> prepare(InstagramPost post) async {
    final answer = await _post('${post.account.id}/media', post.toContainer());
    final id = _id(answer);
    final to = switch (answer['uri']) {
      final String uri => Uri.tryParse(uri),
      _ => Uri.https(_upload, '/ig-api-upload/$kInstagramGraphVersion/$id'),
    };
    // The key goes along with the bytes: nowhere else.
    if (to == null ||
        to.scheme != 'https' ||
        to.host != _upload ||
        to.port != 443 ||
        to.userInfo.isNotEmpty) {
      throw const InstagramException(
        InstagramProblem.other,
        detail: 'upload uri',
      );
    }
    return (id: id, to: to);
  }

  /// Sends [bytes], the video from [offset] to its [total] length. [stopped]
  /// cuts the connection.
  Future<void> send(
    InstagramUpload upload,
    Stream<List<int>> bytes, {
    required int offset,
    required int total,
    Future<void>? stopped,
  }) async {
    // A connection of its own: closing it is the only way to stop.
    final client = _open();
    final cut = Completer<http.StreamedResponse>();
    void giveUp(InstagramProblem problem) {
      if (!cut.isCompleted) cut.completeError(InstagramException(problem));
      client.close();
    }

    var still = Timer(stall, () => giveUp(InstagramProblem.network));
    unawaited(stopped?.then((_) => giveUp(InstagramProblem.network)));
    final request =
        _FileRequest(
            upload.to,
            bytes.map((chunk) {
              still.cancel();
              still = Timer(stall, () => giveUp(InstagramProblem.network));
              return chunk;
            }),
          )
          ..followRedirects = false
          ..contentLength = total - offset
          ..headers.addAll({
            'authorization': 'OAuth $_key',
            'user-agent': _agent,
            'content-type': 'application/octet-stream',
            'offset': '$offset',
            'file_size': '$total',
          });
    try {
      final answer = await _said(
        Future.any([client.send(request), cut.future]),
        // The stall above is what limits the sending.
        within: null,
      );
      if (answer['success'] != true) {
        throw InstagramException(
          InstagramProblem.other,
          detail: _words('${answer['message'] ?? ''}'),
        );
      }
    } finally {
      still.cancel();
      client.close();
    }
  }

  Future<InstagramContainer> container(String id) async {
    final answer = await _get(id, {
      'fields': 'id,status,status_code,video_status',
    });
    final state = switch (answer['status_code']) {
      'FINISHED' => InstagramContainerState.ready,
      'PUBLISHED' => InstagramContainerState.published,
      'EXPIRED' => InstagramContainerState.expired,
      'ERROR' => InstagramContainerState.failed,
      _ => InstagramContainerState.working,
    };
    return (
      state: state,
      received: switch (answer['video_status']) {
        {'uploading_phase': {'bytes_transferred': final num bytes}} =>
          bytes.toInt(),
        _ => 0,
      },
      error: state == InstagramContainerState.failed
          ? _whyFailed('${answer['status'] ?? ''}')
          : null,
    );
  }

  /// `status` of a failed container is a subcode, alone or inside a sentence.
  InstagramException _whyFailed(String status) {
    final subcode = int.tryParse(
      RegExp(r'\b22\d{5}\b').firstMatch(status)?.group(0) ?? '',
    );
    return InstagramException(
      _problemOf(null, subcode, status),
      detail: _words(status),
      subcode: subcode,
    );
  }

  /// Makes a prepared post visible to everyone. Null [issue] when nothing
  /// was lost on the way.
  Future<({String id, String? issue})> publish(
    InstagramAccount account,
    String container,
  ) async {
    final answer = await _post('${account.id}/media_publish', {
      'creation_id': container,
    });
    return (
      id: _id(answer),
      issue: switch (answer['config_issue']) {
        final String issue => issue,
        _ => null,
      },
    );
  }

  static const _mediaFields =
      'id,caption,media_type,media_product_type,permalink,timestamp,'
      'like_count,comments_count';

  Future<InstagramMedia> media(String id) async =>
      _media(await _get(id, {'fields': _mediaFields}));

  /// What came out last on [account], newest first. Stories are not in it.
  Future<List<InstagramMedia>> recent(
    InstagramAccount account, {
    int count = 10,
  }) async {
    final answer = await _get('${account.id}/media', {
      'fields': _mediaFields,
      'limit': '$count',
    });
    return [
      for (final one in _list(answer['data']))
        if (one case final Map<String, Object?> map) _media(map),
    ];
  }

  InstagramMedia _media(Map<String, Object?> json) => InstagramMedia(
    id: _id(json),
    kind: switch (json['media_product_type'] ?? json['media_type']) {
      final String kind => kind,
      _ => '',
    },
    caption: switch (json['caption']) {
      final String caption => caption,
      _ => '',
    },
    link: switch (json['permalink']) {
      final String link => instagramLink(link),
      _ => null,
    },
    at: switch (json['timestamp']) {
      final String at => DateTime.tryParse(at),
      _ => null,
    },
    likes: (json['like_count'] as num?)?.toInt(),
    comments: (json['comments_count'] as num?)?.toInt(),
  );

  String _id(Map<String, Object?> answer) => switch (answer['id']) {
    final String id when isInstagramId(id) => id,
    _ => throw const InstagramException(InstagramProblem.other, detail: 'id'),
  };

  List<Object?> _list(Object? json) => json is List<Object?> ? json : const [];

  Future<Map<String, Object?>> _get(String path, Map<String, String> query) =>
      _call(http.Request('GET', _url(path, query)));

  Future<Map<String, Object?>> _post(String path, Map<String, Object?> body) =>
      _call(
        http.Request('POST', _url(path))
          ..headers['content-type'] = 'application/json'
          ..body = jsonEncode(body),
      );

  Uri _url(String path, [Map<String, String>? query]) =>
      Uri.https(_graph, '/$kInstagramGraphVersion/$path', query);

  Future<Map<String, Object?>> _call(http.Request request) {
    request
      ..followRedirects = false
      ..headers['authorization'] = 'Bearer $_key'
      ..headers['user-agent'] = _agent;
    return _said(_http.send(request), within: limit);
  }

  /// Neutral: neither the person nor the machine.
  static const _agent = 'BrainiacPlus';

  /// The answer as a map, or the [InstagramException] it stands for.
  Future<Map<String, Object?>> _said(
    Future<http.StreamedResponse> sent, {
    required Duration? within,
  }) async {
    final int status;
    final String text;
    try {
      final answer = await (within == null ? sent : sent.timeout(within));
      status = answer.statusCode;
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in answer.stream.timeout(limit)) {
        bytes.add(chunk);
        if (bytes.length > _longestAnswer) {
          throw const InstagramException(InstagramProblem.other);
        }
      }
      text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
    } on InstagramException {
      rethrow;
    } on TimeoutException {
      throw const InstagramException(InstagramProblem.network);
    } on http.ClientException catch (e) {
      throw InstagramException(
        InstagramProblem.network,
        detail: _words(e.message),
      );
    } on IOException catch (e) {
      // A certificate refused, a proxy that says no.
      throw InstagramException(InstagramProblem.network, detail: _words('$e'));
    }
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      // A page instead of an answer: a proxy, or Meta out of order.
    }
    if (json is Map<String, Object?>) {
      final refusal = _refusalIn(json);
      if (refusal != null) throw refusal;
      if (status >= 200 && status < 300) return json;
    }
    throw InstagramException(switch (status) {
      401 => InstagramProblem.keyExpired,
      403 => InstagramProblem.notAllowed,
      429 => InstagramProblem.tooManyCalls,
      >= 500 => InstagramProblem.temporary,
      _ => InstagramProblem.other,
    }, detail: 'HTTP $status');
  }

  static const _longestAnswer = 1 << 20;

  InstagramException? _refusalIn(Map<String, Object?> json) {
    if (json['error'] case final Map<String, Object?> error) {
      final message = '${error['message'] ?? ''}';
      final forPeople = '${error['error_user_msg'] ?? ''}';
      final code = (error['code'] as num?)?.toInt();
      final subcode = (error['error_subcode'] as num?)?.toInt();
      return InstagramException(
        _problemOf(
          code,
          subcode,
          message,
          transient: error['is_transient'] == true,
        ),
        detail: _words(forPeople.isEmpty ? message : forPeople),
        code: code,
        subcode: subcode,
      );
    }
    // The upload host has its own way to say no.
    if (json['debug_info'] case final Map<String, Object?> info) {
      final message = '${info['message'] ?? ''}';
      return InstagramException(
        message.contains('unauthorized')
            ? InstagramProblem.notAllowed
            : _problemOf(
                null,
                null,
                message,
                transient: info['retriable'] == true,
              ),
        detail: _words(message),
      );
    }
    return null;
  }

  /// Meta's subcodes for publishing first, then the codes of the whole Graph
  /// API.
  static InstagramProblem _problemOf(
    int? code,
    int? subcode,
    String message, {
    bool transient = false,
  }) {
    if (message.contains('appsecret_proof')) {
      return InstagramProblem.needsSecret;
    }
    return switch (subcode) {
      2207026 => InstagramProblem.videoFormat,
      2207042 => InstagramProblem.dailyLimit,
      2207050 || 2207051 => InstagramProblem.restricted,
      2207057 => InstagramProblem.coverTooLate,
      2207010 => InstagramProblem.captionTooLong,
      2207040 => InstagramProblem.tooManyMentions,
      2207008 || 2207027 => InstagramProblem.notReady,
      2207006 || 2207020 => InstagramProblem.expired,
      2207001 || 2207003 || 2207032 || 2207053 => InstagramProblem.temporary,
      // «Does not exist, or cannot be loaded due to missing permissions».
      33 => InstagramProblem.notAllowed,
      _ => switch (code) {
        102 || 190 => InstagramProblem.keyExpired,
        10 => InstagramProblem.notAllowed,
        final int c when c >= 200 && c < 300 => InstagramProblem.notAllowed,
        4 || 17 || 32 || 613 || 80002 => InstagramProblem.tooManyCalls,
        -1 || 1 || 2 => InstagramProblem.temporary,
        _ when transient => InstagramProblem.temporary,
        _ => InstagramProblem.other,
      },
    };
  }

  /// [text] on one line, short, and without the key should Meta repeat it.
  String _words(String text) {
    final line = text
        .replaceAll(_key, '…')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return line.length <= 300 ? line : '${line.substring(0, 300)}…';
  }
}

/// The address of a post, only when it is really Instagram's: it becomes a
/// button that opens the browser.
Uri? instagramLink(String text) {
  final uri = Uri.tryParse(text);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return null;
  }
  return const {'www.instagram.com', 'instagram.com'}.contains(uri.host)
      ? uri
      : null;
}

/// A request whose body is read while it is sent: a video never stays whole
/// in memory.
class _FileRequest extends http.BaseRequest {
  _FileRequest(Uri url, this._bytes) : super('POST', url);

  final Stream<List<int>> _bytes;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_bytes);
  }
}
