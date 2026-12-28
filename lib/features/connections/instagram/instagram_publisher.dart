import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/instagram/instagram_api.dart';
import '../../../core/instagram/instagram_post.dart';
import '../../../core/instagram/instagram_publication.dart';
import '../../../core/instagram/instagram_store.dart';
import 'instagram_providers.dart';

/// What is on its way right now: a post for everyone, or a trial that nobody
/// will see.
enum InstagramLeaving { post, trial }

/// A post on its way out, as whoever shows it needs it: the page, the card
/// in the chat, the dialog that closes the app.
class InstagramJob {
  const InstagramJob({
    required this.post,
    this.trial = false,
    this.fromChat = false,
    this.stage = InstagramStage.checking,
    this.sent = 0,
    this.problem,
    this.result,
  });

  final InstagramPost post;

  /// Stops one step before anyone can see it.
  final bool trial;
  final bool fromChat;

  /// Where it is, or where it broke when there is a [problem].
  final InstagramStage stage;

  /// How much of the file has left, from 0 to 1.
  final double sent;
  final InstagramException? problem;

  /// What came out of it, once it is public.
  final InstagramPublished? result;

  /// On Instagram, seen by nobody, waiting for the person's last word.
  bool get waiting => trial && problem == null && stage == InstagramStage.ready;

  bool get running => problem == null && result == null && !waiting;

  /// For whoever says only this: it does not change at every percent.
  InstagramLeaving? get leaving => !running
      ? null
      : trial
      ? InstagramLeaving.trial
      : InstagramLeaving.post;

  InstagramJob _but({
    InstagramStage? stage,
    double sent = 0,
    InstagramException? problem,
    InstagramPublished? result,
  }) => InstagramJob(
    post: post,
    trial: trial,
    fromChat: fromChat,
    stage: stage ?? this.stage,
    sent: sent,
    problem: problem,
    result: result,
  );
}

/// The one door through which something becomes public: one post at a time,
/// for the page and for the chat. Whoever calls it has the person's yes for
/// that exact post.
class InstagramPublisher extends StateNotifier<InstagramJob?> {
  InstagramPublisher(this._ref) : super(null);

  final Ref _ref;

  /// The last one, kept until it is public or another takes its place: the
  /// same post again goes on from it, instead of making a second one.
  InstagramPublication? _last;
  String? _lastKey;

  InstagramStore get _store => _ref.read(instagramStoreProvider);

  bool get busy => state?.running ?? false;

  /// Takes [post] to Instagram and makes it public; a [trial] stops one step
  /// before. The answer is how it ended, and null when it was stopped.
  Future<InstagramJob?> go(
    InstagramPost post, {
    bool trial = false,
    bool fromChat = false,
  }) async {
    if (busy) throw StateError('one post at a time');
    state = InstagramJob(post: post, trial: trial, fromChat: fromChat);
    try {
      final key = _store.readKey();
      if (key == null) {
        throw const InstagramException(InstagramProblem.keyExpired);
      }
      final last = _last;
      final again =
          last != null &&
          last.isReady &&
          key == _lastKey &&
          last.post.sameAs(post);
      try {
        await _run(again ? last : _start(post, key), trial);
      } on InstagramException catch (e) {
        // What was left ready goes away after a day: from the file again.
        if (!again || e.problem != InstagramProblem.expired) rethrow;
        await _run(_start(post, key), trial);
      }
    } on InstagramStopped {
      _drop();
      state = null;
    } on InstagramException catch (e) {
      _fail(e);
    } on Object catch (e) {
      // Never a card that turns forever. The type alone: whatever it is, it
      // must not carry the key.
      _fail(
        InstagramException(InstagramProblem.other, detail: '${e.runtimeType}'),
      );
    }
    return state;
  }

  Future<void> _run(InstagramPublication run, bool trial) async {
    await run.prepare();
    if (trial) return _step(InstagramStage.ready, 1);
    final job = state!;
    final result = await run.publish();
    _drop();
    try {
      await _store.record(
        InstagramRecord(
          at: DateTime.now(),
          username: job.post.account.username,
          kind: job.post.kind,
          fileName: job.post.video.name,
          caption: job.post.caption,
          link: result.link,
          madeWithAi: job.post.madeWithAi,
          fromChat: job.fromChat,
          sha256: job.post.video.sha256,
        ),
      );
    } on FileSystemException {
      // It is public all the same: only the line in the log is missing.
    }
    if (!mounted) return;
    _ref.invalidate(instagramLogProvider);
    state = job._but(stage: InstagramStage.published, sent: 1, result: result);
    // The day's count has changed.
    unawaited(_ref.read(instagramLinkProvider.notifier).check());
  }

  InstagramPublication _start(InstagramPost post, String key) {
    _drop();
    _lastKey = key;
    return _last = InstagramPublication(
      api: _ref.read(instagramApiProvider)(key),
      post: post,
      onStep: _step,
      wait: _ref.read(instagramWaitProvider),
    );
  }

  void _step(InstagramStage stage, double sent) {
    final now = state;
    if (!mounted || now == null) return;
    // A step for every percent is enough to draw.
    if (stage == now.stage && sent < 1 && (sent - now.sent).abs() < 0.01) {
      return;
    }
    state = now._but(stage: stage, sent: sent);
  }

  void _fail(InstagramException why) {
    final now = state;
    if (!mounted || now == null) return;
    state = now._but(sent: now.sent, problem: why);
    if (const {
      InstagramProblem.keyExpired,
      InstagramProblem.needsSecret,
      InstagramProblem.notAllowed,
    }.contains(why.problem)) {
      _ref.read(instagramLinkProvider.notifier).refuse(why.problem);
    }
  }

  /// Stops it. False when it is too late: the request to publish is out.
  bool stop() => _last?.stop() ?? false;

  /// Takes away the card of something finished. What was left ready stays on
  /// Instagram, seen by nobody, and goes away by itself after a day.
  void dismiss() {
    if (!busy) state = null;
  }

  void _drop() {
    _last?.api.close();
    _last = null;
    _lastKey = null;
  }

  @override
  void dispose() {
    _last?.stop();
    _drop();
    super.dispose();
  }
}

final instagramPublisherProvider =
    StateNotifierProvider<InstagramPublisher, InstagramJob?>(
      InstagramPublisher.new,
    );

/// The pauses between one question to Instagram and the next. A seam for the
/// tests.
final instagramWaitProvider = Provider<Future<void> Function(Duration)>(
  (_) => Future<void>.delayed,
);
