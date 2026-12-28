import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/instagram/instagram_api.dart';
import '../../../core/instagram/instagram_post.dart';
import '../../../core/instagram/instagram_store.dart';
import '../../../core/instagram/video_facts.dart';
import '../../../core/services/bookkeeping_io.dart' show appHomeDir;
import '../../ai_assistant/mcp/mcp_launch_path.dart' show findMcpCommand;
import '../../craft_apps/craft_previews.dart' show videoFrame;

/// The home whose `~/.brainiac/social` the page reads. A seam for the tests.
final instagramHomeProvider = Provider<String>((_) => appHomeDir() ?? '');

final instagramStoreProvider = Provider<InstagramStore>(
  (ref) => InstagramStore(ref.watch(instagramHomeProvider)),
);

/// How the app talks to Meta with a key. A seam for the tests.
final instagramApiProvider = Provider<InstagramApi Function(String key)>(
  (_) =>
      (key) => InstagramApi(key: key),
);

/// The profiles the app publishes on, and what Instagram said last of them.
class InstagramLink {
  const InstagramLink({
    this.accounts = const [],
    this.quotas = const {},
    this.refused = const {},
    this.problem,
    this.checkedAt,
    this.busy = false,
  });

  /// From the app's own file, so a page opens without asking Meta.
  final List<InstagramAccount> accounts;

  /// The day's posts of each profile, by its id.
  final Map<String, InstagramQuota> quotas;

  /// The ids of the profiles where this key may not publish.
  final Set<String> refused;

  /// Why nothing works: the key, or the line.
  final InstagramProblem? problem;

  /// Null when Instagram never answered.
  final DateTime? checkedAt;
  final bool busy;

  bool get connected => accounts.isNotEmpty;

  /// The key itself has to be made again.
  bool get keyIsOver => problem == InstagramProblem.keyExpired;

  /// Something only the person can put right.
  bool get needsAttention =>
      refused.isNotEmpty ||
      keyIsOver ||
      problem == InstagramProblem.needsSecret ||
      problem == InstagramProblem.notAllowed;

  InstagramLink _but({InstagramProblem? problem, bool busy = false}) =>
      InstagramLink(
        accounts: accounts,
        quotas: quotas,
        refused: refused,
        problem: problem,
        checkedAt: checkedAt,
        busy: busy,
      );
}

/// Connects the profiles and asks Meta about them: when the page opens, at
/// most every [freshFor], and when the person asks. Who only shows the state
/// (the menu beside the page) never goes to the network.
class InstagramLinkNotifier extends StateNotifier<InstagramLink> {
  InstagramLinkNotifier(this._store, this._open)
    : super(
        InstagramLink(
          accounts: _store.readKey() == null ? const [] : _store.accounts(),
        ),
      );

  final InstagramStore _store;
  final InstagramApi Function(String key) _open;

  static const freshFor = Duration(minutes: 10);

  /// Raised when the key changes: an answer about the old one is dropped.
  int _round = 0;

  /// Asks Meta whose [key] is, and keeps it if it may publish somewhere. An
  /// empty answer: the key is good but reaches no profile, and is not kept.
  /// Throws an [InstagramException].
  Future<List<InstagramAccount>> connect(String key) async {
    final found = await _ask(key);
    if (found.accounts.isEmpty) return const [];
    if (found.quotas.isEmpty) {
      throw const InstagramException(InstagramProblem.notAllowed);
    }
    _round++;
    await _store.connect(key, found.accounts);
    if (mounted) state = found;
    return found.accounts;
  }

  void disconnect() {
    _round++;
    _store.disconnect();
    state = const InstagramLink();
  }

  /// Whether the key still works, how the profiles are called now and how
  /// many posts are left today.
  Future<void> check({bool force = true}) async {
    final key = _store.readKey();
    if (key == null || state.busy) return;
    final last = state.checkedAt;
    if (!force &&
        last != null &&
        DateTime.now().difference(last).abs() < freshFor) {
      return;
    }
    final round = _round;
    state = state._but(problem: state.problem, busy: true);
    InstagramLink next;
    try {
      next = await _ask(key);
      if (next.accounts.isEmpty) {
        next = state._but(problem: InstagramProblem.notAllowed);
      } else if (round == _round &&
          !listEquals(next.accounts, state.accounts)) {
        await _store.connect(key, next.accounts);
      }
    } on InstagramException catch (e) {
      next = state._but(problem: e.problem);
    } on FileSystemException {
      next = state._but(problem: state.problem);
    }
    if (mounted && round == _round) state = next;
  }

  /// A publication found that the key does not work any more.
  void refuse(InstagramProblem problem) => state = state._but(problem: problem);

  Future<InstagramLink> _ask(String key) async {
    final api = _open(key);
    try {
      final accounts = await api.accounts();
      final quotas = <String, InstagramQuota>{};
      final refused = <String>{};
      for (final account in accounts) {
        try {
          quotas[account.id] = await api.quota(account);
        } on InstagramException catch (e) {
          if (e.problem != InstagramProblem.notAllowed) rethrow;
          refused.add(account.id);
        }
      }
      return InstagramLink(
        accounts: accounts,
        quotas: quotas,
        refused: refused,
        checkedAt: DateTime.now(),
      );
    } finally {
      api.close();
    }
  }
}

final instagramLinkProvider =
    StateNotifierProvider<InstagramLinkNotifier, InstagramLink>(
      (ref) => InstagramLinkNotifier(
        ref.watch(instagramStoreProvider),
        ref.watch(instagramApiProvider),
      ),
    );

/// What went out from the app, newest first. Read again when something does.
final instagramLogProvider = Provider<List<InstagramRecord>>(
  (ref) => ref.watch(instagramStoreProvider).log(),
);

/// The post the person is putting together. It outlives the page: going to
/// look at something else does not lose it.
class InstagramDraft {
  const InstagramDraft({
    this.account,
    this.kind = InstagramPostKind.reel,
    this.video,
    this.reading,
    this.unreadable,
    this.caption = '',
    this.collaborators = '',
    this.madeWithAi = false,
    this.cover = Duration.zero,
  });

  final InstagramAccount? account;
  final InstagramPostKind kind;
  final VideoFile? video;

  /// The path of the file being read.
  final String? reading;

  /// The path of a file that could not be read.
  final String? unreadable;
  final String caption;

  /// As they were typed.
  final String collaborators;
  final bool madeWithAi;
  final Duration cover;

  /// Where it goes: the chosen profile while it is there, or the first.
  InstagramAccount? accountIn(List<InstagramAccount> all) =>
      all.where((a) => a.id == account?.id).firstOrNull ?? all.firstOrNull;

  /// The exact post, once there is a video and a profile.
  InstagramPost? on(List<InstagramAccount> all) =>
      switch ((video, accountIn(all))) {
        (final video?, final account?) => InstagramPost(
          account: account,
          kind: kind,
          video: video,
          caption: caption,
          collaborators: collaboratorsIn(collaborators),
          madeWithAi: madeWithAi,
          cover: cover,
        ),
        _ => null,
      };

  InstagramDraft but({
    InstagramAccount? account,
    InstagramPostKind? kind,
    String? caption,
    String? collaborators,
    bool? madeWithAi,
    Duration? cover,
  }) => InstagramDraft(
    account: account ?? this.account,
    kind: kind ?? this.kind,
    video: video,
    reading: reading,
    unreadable: unreadable,
    caption: caption ?? this.caption,
    collaborators: collaborators ?? this.collaborators,
    madeWithAi: madeWithAi ?? this.madeWithAi,
    cover: cover ?? this.cover,
  );

  /// The same post with another file: its cover starts over.
  InstagramDraft _file({
    VideoFile? video,
    String? reading,
    String? unreadable,
  }) => InstagramDraft(
    account: account,
    kind: kind,
    video: video,
    reading: reading,
    unreadable: unreadable,
    caption: caption,
    collaborators: collaborators,
    madeWithAi: madeWithAi,
  );
}

class InstagramDraftNotifier extends StateNotifier<InstagramDraft> {
  InstagramDraftNotifier(this._read, super.first);

  final Future<VideoFile> Function(String path) _read;

  /// Raised at every choice: only the last file chosen counts.
  int _round = 0;

  void edit(InstagramDraft Function(InstagramDraft now) change) =>
      state = change(state);

  /// Reads the file: its facts and its fingerprint.
  Future<void> choose(String path) async {
    final round = ++_round;
    state = state._file(reading: path);
    VideoFile? video;
    try {
      video = await _read(path);
    } on FileSystemException {
      // Said on the page, by its name.
    }
    if (!mounted || round != _round) return;
    state = state._file(video: video, unreadable: video == null ? path : null);
  }

  /// After a post is out: the profile and the «AI» label stay, they are the
  /// person's habits.
  void startOver() {
    _round++;
    state = InstagramDraft(
      account: state.account,
      madeWithAi: state.madeWithAi,
    );
  }
}

final instagramDraftProvider =
    StateNotifierProvider<InstagramDraftNotifier, InstagramDraft>((ref) {
      final last = ref.read(instagramLogProvider).firstOrNull;
      return InstagramDraftNotifier(
        ref.watch(instagramVideoReaderProvider),
        InstagramDraft(
          account: ref
              .read(instagramLinkProvider)
              .accounts
              .where((a) => a.username == last?.username)
              .firstOrNull,
          madeWithAi: last?.madeWithAi ?? false,
        ),
      );
    });

/// Reads a video from the disk. A seam for the tests.
final instagramVideoReaderProvider =
    Provider<Future<VideoFile> Function(String path)>((_) => readVideoFile);

/// The system's «open a file» for a video: the path, or null when the person
/// closes it. A seam for the tests.
final instagramPickVideoProvider =
    Provider<Future<String?> Function(String title)>(
      (_) => (title) async {
        final result = await FilePicker.platform.pickFiles(
          dialogTitle: title,
          type: FileType.custom,
          allowedExtensions: const ['mp4', 'mov', 'm4v'],
          withData: false,
        );
        return result?.files.singleOrNull?.path;
      },
    );

/// A moment of a video.
typedef InstagramMoment = ({String path, Duration at});

/// A still of the video for the preview: the path of a picture, or null when
/// there is no ffmpeg or it cannot make one.
final instagramFrameProvider = FutureProvider.autoDispose
    .family<String?, InstagramMoment>(
      (_, moment) => videoFrame(moment.path, at: moment.at, width: 540),
    );

/// Whether `ffmpeg`, which makes the stills, is on this computer.
final instagramFfmpegReadyProvider = Provider.autoDispose<bool>(
  (_) => findMcpCommand('ffmpeg'),
);
