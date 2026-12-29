import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'instagram_api.dart';
import 'instagram_post.dart';
import 'video_facts.dart';

/// Where a post is on its way out. Until [publishing] nobody can see it, and
/// it can still be stopped.
enum InstagramStage {
  /// The day's limit, the key and the file.
  checking,
  sending,

  /// Instagram is working on the video.
  processing,

  /// On Instagram, waiting for the last word.
  ready,
  publishing,
  published,
}

/// The person stopped it before anyone could see it.
class InstagramStopped implements Exception {
  const InstagramStopped();

  @override
  String toString() => 'Instagram: stopped';
}

/// What came out of a publication.
class InstagramPublished {
  const InstagramPublished({this.id, this.link, this.captionLost = false});

  /// Null when the post is public but the answer with its number was lost.
  final String? id;
  final Uri? link;

  /// Instagram published the video and dropped its text.
  final bool captionLost;
}

/// One post on its way out. [prepare] takes the file to Instagram, where
/// nobody sees it; [publish] makes that same one public. Two equal posts are
/// worse than an error, so whenever an answer is lost it looks before asking
/// again, and never starts over by itself.
class InstagramPublication {
  InstagramPublication({
    required this.api,
    required this.post,
    this.onStep,
    Future<void> Function(Duration) wait = Future<void>.delayed,
  }) : _wait = wait;

  final InstagramApi api;
  final InstagramPost post;

  /// Called at every step; `sent` goes from 0 to 1 while the file travels.
  final void Function(InstagramStage stage, double sent)? onStep;
  final Future<void> Function(Duration) _wait;

  InstagramStage _stage = InstagramStage.checking;
  String? _container;

  /// Whether a request to publish has ever gone out.
  bool _asked = false;
  final _stop = Completer<void>();

  /// Whether [publish] can be called.
  bool get isReady => _container != null;

  /// Stops it. False when it is too late: the request to publish is out.
  bool stop() {
    if (_stage.index >= InstagramStage.publishing.index) return false;
    if (!_stop.isCompleted) _stop.complete();
    return true;
  }

  void _step(InstagramStage stage, [double sent = 0]) {
    _stage = stage;
    onStep?.call(stage, sent);
  }

  Future<T> _unlessStopped<T>(Future<T> work) => Future.any([
    work,
    _stop.future.then((_) => throw const InstagramStopped()),
  ]);

  Future<void> _pause(int seconds) =>
      _unlessStopped(_wait(Duration(seconds: seconds)));

  /// Tries again what does no harm when it is done twice.
  Future<T> _patiently<T>(Future<T> Function() ask) async {
    for (final pause in const [2, 10]) {
      try {
        return await _unlessStopped(ask());
      } on InstagramException catch (e) {
        if (!e.problem.mayPass) rethrow;
      }
      await _pause(pause);
    }
    return _unlessStopped(ask());
  }

  /// Checks, sends the file and waits until Instagram is done with it.
  /// Throws an [InstagramException], or [InstagramStopped].
  Future<void> prepare() async {
    if (isReady) return;
    _step(InstagramStage.checking);
    final quota = await _patiently(() => api.quota(post.account));
    if (quota.used >= quota.total) {
      throw const InstagramException(InstagramProblem.dailyLimit);
    }
    final file = await File(post.video.path).stat();
    if (file.type != FileSystemEntityType.file) {
      throw const InstagramException(InstagramProblem.fileUnreadable);
    }
    if (file.size != post.video.bytes) {
      throw const InstagramException(InstagramProblem.fileChanged);
    }
    final upload = await _patiently(() => api.prepare(post));
    await _sendAll(upload);
    await _untilReady(upload.id);
    _container = upload.id;
    _step(InstagramStage.ready);
  }

  /// Sends the file, going on from where Instagram got to when the line
  /// drops.
  Future<void> _sendAll(InstagramUpload upload) async {
    var from = 0;
    for (final pause in const [3, 10, 30, 60, 0]) {
      try {
        return await _send(upload, from);
      } on InstagramException catch (e) {
        if (!e.problem.mayPass || pause == 0) rethrow;
      }
      await _pause(pause);
      final there = (await _patiently(() => api.container(upload.id))).received;
      from = there.clamp(0, post.video.bytes);
    }
  }

  /// Sends the file from byte [from] on. The bytes are the ones the person
  /// said yes to, or it throws and they are never published.
  Future<void> _send(InstagramUpload upload, int from) async {
    final total = post.video.bytes;
    final fingerprint = Fingerprint();
    var at = 0;
    _step(InstagramStage.sending, from / total);

    // The whole file is read every time: what Instagram already has counts
    // for the fingerprint, and is not sent again.
    Stream<List<int>> bytes() async* {
      try {
        await for (final piece in File(post.video.path).openRead(0, total)) {
          fingerprint.add(piece);
          final left = at + piece.length - from;
          at += piece.length;
          if (left <= 0) continue;
          yield left >= piece.length
              ? piece
              : piece.sublist(piece.length - left);
          _step(InstagramStage.sending, at / total);
        }
      } on FileSystemException {
        throw const InstagramException(InstagramProblem.fileUnreadable);
      }
      if (at < total) {
        throw const InstagramException(InstagramProblem.fileChanged);
      }
    }

    if (from == total) {
      await _unlessStopped(bytes().drain<void>());
    } else {
      await _unlessStopped(
        api.send(
          upload,
          bytes(),
          offset: from,
          total: total,
          stopped: _stop.future,
        ),
      );
    }
    if (fingerprint.close() != post.video.sha256) {
      throw const InstagramException(InstagramProblem.fileChanged);
    }
  }

  static const _longestWork = Duration(minutes: 10);

  Future<void> _untilReady(String container) async {
    _step(InstagramStage.processing, 1);
    const pauses = [5, 10, 15, 30, 60];
    var waited = 0;
    for (var i = 0; waited < _longestWork.inSeconds; i++) {
      final pause = pauses[min(i, pauses.length - 1)];
      await _pause(pause);
      waited += pause;
      final now = await _patiently(() => api.container(container));
      switch (now.state) {
        case InstagramContainerState.ready:
          return;
        case InstagramContainerState.failed:
          throw now.error ?? const InstagramException(InstagramProblem.other);
        case InstagramContainerState.expired:
        case InstagramContainerState.published:
          throw const InstagramException(InstagramProblem.expired);
        case InstagramContainerState.working:
      }
    }
    throw const InstagramException(InstagramProblem.tooSlow);
  }

  /// Makes public what [prepare] left ready. After an error it can be called
  /// again: it is always the same post, and it looks first whether it is
  /// already out.
  Future<InstagramPublished> publish() async {
    final container = _container;
    if (container == null) throw StateError('prepare() first');
    if (_stop.isCompleted) throw const InstagramStopped();
    _step(InstagramStage.publishing);
    for (final pause in const [30, 60, 0]) {
      if (_asked && await _isOut(container)) return await _published(null);
      _asked = true;
      try {
        final answer = await api.publish(post.account, container);
        return await _published(answer.id, answer.issue);
      } on InstagramException catch (e) {
        // Instagram itself said «not now»: the same one, a little later.
        final later =
            e.problem.mayPass &&
            e.problem != InstagramProblem.network &&
            pause > 0;
        if (!later) {
          if (!e.refused && await _isOut(container)) {
            return await _published(null);
          }
          rethrow;
        }
      }
      await _wait(Duration(seconds: pause));
    }
    throw StateError('unreachable');
  }

  /// Whether the post is public. It asks for about a minute, because
  /// Instagram may still be at it, and throws [InstagramProblem.unclear] when
  /// it cannot tell.
  Future<bool> _isOut(String container) async {
    var readable = false;
    for (final pause in const [2, 5, 10, 20, 30]) {
      await _wait(Duration(seconds: pause));
      try {
        final state = (await api.container(container)).state;
        if (state == InstagramContainerState.published) return true;
        readable = state != InstagramContainerState.working;
      } on InstagramException {
        readable = false;
      }
    }
    if (readable) return false;
    throw const InstagramException(InstagramProblem.unclear);
  }

  Future<InstagramPublished> _published(String? id, [String? issue]) async {
    _step(InstagramStage.published, 1);
    Uri? link;
    try {
      if (id != null) {
        link = (await api.media(id)).link;
      } else if (post.kind == InstagramPostKind.reel) {
        final mine = (await api.recent(post.account, count: 5)).where(_isMine);
        (id, link) = (mine.firstOrNull?.id, mine.firstOrNull?.link);
      }
    } on Object {
      // Only a courtesy: the post is out whatever happens here, and it is
      // found on the profile.
    }
    return InstagramPublished(
      id: id,
      link: link,
      captionLost: issue == 'CAPTION_NOT_ATTACHED',
    );
  }

  /// Whether [media] can be this post: a reel of the last hour with the same
  /// text.
  bool _isMine(InstagramMedia media) {
    final at = media.at;
    return at != null &&
        DateTime.now().difference(at).inMinutes.abs() < 60 &&
        media.kind == 'REELS' &&
        media.caption.trim() == post.caption;
  }
}
