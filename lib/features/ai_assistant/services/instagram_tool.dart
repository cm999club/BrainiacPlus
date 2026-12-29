import 'dart:convert';

import '../../../core/instagram/instagram_post.dart';
import '../../../core/instagram/instagram_store.dart';
import '../models/agent_tool_call.dart';
import 'cancellation_signal.dart';

/// Asks the person, on a card that shows the video and everything written
/// with it, whether exactly [post] may become public. True only on their
/// click. [before] is the last time the same video went out on that profile.
typedef ConfirmInstagramPost =
    Future<bool> Function(InstagramPost post, {InstagramRecord? before});

/// What the chat agent's `instagram` tool reaches (spec
/// 2026-12-28-instagram-publishing-design). Only the chat of the PC builds
/// one, and only with a profile connected: never the background queue,
/// threads, automations or the gateway's MCP.
///
/// - `accounts`, `recent`, `check`: reading.
/// - `publish`: the person asked for it; it goes out only after their click
///   on the card ([ConfirmInstagramPost]), and never twice by itself.
abstract interface class InstagramToolHost {
  /// [video] is where the file is on this computer, for the actions that need
  /// one. [stop] is the run's: until the last step it stops a post on its way
  /// out too.
  Future<({bool ok, String text})> run(
    InstagramAsk ask, {
    String? video,
    CancellationSignal? stop,
  });
}

/// What the model asks of the `instagram` tool, understood.
class InstagramAsk {
  const InstagramAsk._({
    required this.action,
    required this.account,
    this.path = '',
    this.kind = InstagramPostKind.reel,
    this.caption = '',
    this.collaborators = const [],
    this.cover = Duration.zero,
    this.madeWithAi = false,
  });

  static const actions = {...readActions, 'publish'};

  /// The actions that change nothing.
  static const readActions = {'accounts', 'recent', 'check'};

  /// The actions about one video of this computer.
  static const _onVideo = {'check', 'publish'};

  final String action;

  /// Without the `@`; empty when the model named none.
  final String account;

  /// The video as the model wrote it. Empty for the actions that need none:
  /// everything from here on is about it.
  final String path;
  final InstagramPostKind kind;
  final String caption;
  final List<String> collaborators;
  final Duration cover;
  final bool madeWithAi;

  bool get publishes => action == 'publish';

  static const _kinds = {
    '': InstagramPostKind.reel,
    'reel': InstagramPostKind.reel,
    'reels': InstagramPostKind.reel,
    'story': InstagramPostKind.story,
    'stories': InstagramPostKind.story,
    'storia': InstagramPostKind.story,
  };

  /// [call] understood, or what is wrong with it. Nothing the model wrote is
  /// dropped in silence: a label or a text that would not go out is said
  /// before the person is asked.
  static ({InstagramAsk? ask, String? error}) parse(AgentToolCall call) {
    ({InstagramAsk? ask, String? error}) no(String why) =>
        (ask: null, error: why);
    final own = switch (call.postJson) {
      final json? => jsonDecode(json) as Map,
      null => const <String, Object?>{},
    };
    String word(String key) => '${own[key] ?? ''}'.trim();

    final action = call.action?.trim().toLowerCase() ?? '';
    if (!actions.contains(action)) {
      return no(
        'Unknown instagram action «$action». Use one of: '
        '${actions.join(', ')}. If you did name one, the JSON of the call is '
        'broken: inside "content" write quotes as \\" and newlines as \\n.',
      );
    }
    final account = word('account').replaceFirst('@', '');
    if (!_onVideo.contains(action)) {
      return (
        ask: InstagramAsk._(action: action, account: account),
        error: null,
      );
    }
    final path = call.path?.trim() ?? '';
    if (path.isEmpty) {
      return no('Missing "path": the MP4 or MOV file of the video.');
    }
    final kind = _kinds[word('kind').toLowerCase()];
    if (kind == null) {
      return no(
        'Unknown kind «${word('kind')}»: BrainiacPlus publishes videos, as a '
        '"reel" or as a "story". Photos and carousels not yet: the user '
        'posts them from Instagram.',
      );
    }
    final caption = call.content?.trim() ?? '';
    final collaborators = collaboratorsIn(switch (own['collaborators']) {
      final List<Object?> names => names.join(' '),
      final names => '${names ?? ''}',
    });
    if (kind == InstagramPostKind.story &&
        (caption.isNotEmpty || collaborators.isNotEmpty)) {
      return no(
        'A story has no text and no collaborators on Instagram. Tell the '
        'user; if it is fine, call again without "content" and '
        '"collaborators".',
      );
    }
    final cover = word('cover_seconds').isEmpty
        ? 0
        : num.tryParse(word('cover_seconds')) ?? -1;
    if (cover < 0) {
      return no(
        '"cover_seconds" is a moment of the video in seconds, like 3 or 2.5.',
      );
    }
    final madeWithAi = const {
      '': false,
      'false': false,
      'true': true,
    }[word('made_with_ai').toLowerCase()];
    if (madeWithAi == null) return no('"made_with_ai" is true or false.');
    return (
      ask: InstagramAsk._(
        action: action,
        account: account,
        path: path,
        kind: kind,
        caption: caption,
        collaborators: collaborators,
        cover: Duration(milliseconds: (cover * 1000).round()),
        madeWithAi: madeWithAi,
      ),
      error: null,
    );
  }
}
