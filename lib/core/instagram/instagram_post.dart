import 'dart:convert' show jsonEncode;

import 'video_facts.dart';

/// A profile the key reaches.
class InstagramAccount {
  const InstagramAccount({required this.id, required this.username});

  final String id;
  final String username;

  Map<String, Object?> toJson() => {'id': id, 'username': username};

  /// Only an id made of digits and a name made as Instagram's are: both end
  /// up in addresses.
  static InstagramAccount? fromJson(Object? json) => switch (json) {
    {'id': final String id, 'username': final String name}
        when isInstagramId(id) && isInstagramName(name) =>
      InstagramAccount(id: id, username: name),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is InstagramAccount && other.id == id && other.username == username;

  @override
  int get hashCode => Object.hash(id, username);
}

/// Whether [text] is a number of the Graph API (an account, a container, a
/// post).
bool isInstagramId(String text) => RegExp(r'^[0-9]{1,30}$').hasMatch(text);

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

/// Whether [text] can be a user name of Instagram, without the `@`.
bool isInstagramName(String text) =>
    RegExp(r'^[A-Za-z0-9._]{1,30}$').hasMatch(text);

/// What a video becomes, with Instagram's own limits (Meta's documentation,
/// read on 2026-12-28).
enum InstagramPostKind {
  reel(mediaType: 'REELS', longest: Duration(minutes: 15), heaviest: 300 << 20),
  story(
    mediaType: 'STORIES',
    longest: Duration(seconds: 60),
    heaviest: 100 << 20,
  );

  const InstagramPostKind({
    required this.mediaType,
    required this.longest,
    required this.heaviest,
  });

  /// The word the API wants.
  final String mediaType;
  final Duration longest;
  final int heaviest;
}

const kInstagramShortest = Duration(seconds: 3);
const kInstagramCaptionMax = 2200;
const kInstagramHashtagsMax = 30;
const kInstagramMentionsMax = 20;
const kInstagramCollaboratorsMax = 3;

/// Something about the video that Instagram does not want.
enum VideoIssueKind {
  /// Neither MP4 nor MOV.
  notVideo(stops: true),

  /// The file ends before its pictures do.
  incomplete(stops: true),

  /// Only sound.
  noPicture(stops: true),
  tooShort(stops: true),
  tooLong(stops: true),
  tooBig(stops: true),

  /// The file does not say how long it lasts.
  noLength(stops: false),
  codec(stops: false),
  audioCodec(stops: false),
  tooWide(stops: false),
  frameRate(stops: false),
  bitRate(stops: false),

  /// Not 9:16: it is shown cut, or with bands.
  shape(stops: false),

  /// The index comes after the pictures.
  indexLast(stops: false);

  const VideoIssueKind({required this.stops});

  /// Whether Instagram refuses it for sure: the app does not even try. The
  /// others are said, and the person decides.
  final bool stops;
}

/// The issue and the video's own value, ready to be shown (`92 s`, `VP9`).
typedef VideoIssue = ({VideoIssueKind kind, String value});

/// What is wrong with [video] as a [kind], what stops first.
List<VideoIssue> videoIssues(VideoFile video, InstagramPostKind kind) {
  final facts = video.facts;
  if (facts == null) return const [(kind: VideoIssueKind.notVideo, value: '')];
  if (!facts.complete) {
    return const [(kind: VideoIssueKind.incomplete, value: '')];
  }
  if (!facts.hasPicture) {
    return const [(kind: VideoIssueKind.noPicture, value: '')];
  }
  final length = facts.duration;
  final ratio = facts.height == 0 ? 0.0 : facts.width / facts.height;
  final megabits = video.bitRate / 1e6;
  final found = <VideoIssue>[
    if (length == Duration.zero)
      (kind: VideoIssueKind.noLength, value: '')
    // Rounded away from the limit: never «1:00, the maximum is 1:00».
    else if (length < kInstagramShortest)
      (kind: VideoIssueKind.tooShort, value: _wholeSeconds(length.inSeconds))
    else if (length > kind.longest + _tolerance)
      (
        kind: VideoIssueKind.tooLong,
        value: _wholeSeconds((length.inMilliseconds / 1000).ceil()),
      ),
    if (video.bytes > kind.heaviest)
      (kind: VideoIssueKind.tooBig, value: videoWeight(video.bytes)),
    if (!const {'H.264', 'HEVC'}.contains(facts.videoCodecName))
      (kind: VideoIssueKind.codec, value: facts.videoCodecName),
    if (facts.audioCodec != null && facts.audioCodecName != 'AAC')
      (kind: VideoIssueKind.audioCodec, value: facts.audioCodecName),
    if (facts.width > 1920)
      (kind: VideoIssueKind.tooWide, value: '${facts.width}'),
    // 23.976 is written as 23, and an average is never exact.
    if (facts.fps > 0 && (facts.fps < 22.9 || facts.fps > 60.5))
      (kind: VideoIssueKind.frameRate, value: facts.fps.toStringAsFixed(0)),
    if (megabits > 25)
      (kind: VideoIssueKind.bitRate, value: megabits.toStringAsFixed(0)),
    if (ratio > 0 && (ratio - 9 / 16).abs() > 0.02)
      (kind: VideoIssueKind.shape, value: '${facts.width}×${facts.height}'),
    if (!facts.indexFirst) (kind: VideoIssueKind.indexLast, value: ''),
  ];
  return [
    ...found.where((i) => i.kind.stops),
    ...found.where((i) => !i.kind.stops),
  ];
}

/// An export of «60 seconds» often lasts a frame more.
const _tolerance = Duration(milliseconds: 100);

/// `0:07`, `1:32`, `15:00`.
String videoLength(Duration d) =>
    _wholeSeconds((d.inMilliseconds / 1000).round());

String _wholeSeconds(int s) =>
    '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

/// `18 MB`, counted as the systems' file managers do; never `0 MB`.
String videoWeight(int bytes) => '${(bytes / 1e6).ceil()} MB';

/// Why a post cannot go out as it is, apart from its video.
enum PostIssue {
  captionTooLong,
  tooManyHashtags,
  tooManyMentions,
  tooManyCollaborators,
  badCollaborator,
  coverTooLate,
}

/// The exact content the person says yes to. Nothing in it changes between
/// that yes and Instagram.
class InstagramPost {
  /// A story has no caption, no collaborators and no cover: they are dropped
  /// here, so the card never shows what would not be sent.
  InstagramPost({
    required this.account,
    required this.kind,
    required this.video,
    String caption = '',
    List<String> collaborators = const [],
    this.madeWithAi = false,
    Duration cover = Duration.zero,
  }) : caption = kind == InstagramPostKind.story ? '' : caption.trim(),
       collaborators = kind == InstagramPostKind.story
           ? const []
           : List.unmodifiable(collaborators),
       cover = kind == InstagramPostKind.story ? Duration.zero : cover;

  final InstagramAccount account;
  final InstagramPostKind kind;
  final VideoFile video;
  final String caption;

  /// Names without the `@`. Each one gets an invitation to accept.
  final List<String> collaborators;

  /// Instagram's own «AI» label.
  final bool madeWithAi;

  /// The moment of the video shown as its cover.
  final Duration cover;

  List<VideoIssue> get videoIssuesFound => videoIssues(video, kind);

  List<PostIssue> get issues => [
    // By code points: an emoji is not two characters.
    if (caption.runes.length > kInstagramCaptionMax) PostIssue.captionTooLong,
    if (hashtagsIn(caption) > kInstagramHashtagsMax) PostIssue.tooManyHashtags,
    if (mentionsIn(caption) > kInstagramMentionsMax) PostIssue.tooManyMentions,
    if (collaborators.length > kInstagramCollaboratorsMax)
      PostIssue.tooManyCollaborators,
    if (!collaborators.every(isInstagramName)) PostIssue.badCollaborator,
    if (video.facts?.duration case final d?
        when d > Duration.zero && cover >= d)
      PostIssue.coverTooLate,
  ];

  bool get canGo =>
      issues.isEmpty && !videoIssuesFound.any((i) => i.kind.stops);

  /// Whether [other] would put the very same thing on the same profile.
  bool sameAs(InstagramPost other) =>
      account == other.account &&
      video.sha256 == other.video.sha256 &&
      jsonEncode(toContainer()) == jsonEncode(other.toContainer());

  /// The body that opens the upload session.
  Map<String, Object?> toContainer() => {
    'media_type': kind.mediaType,
    'upload_type': 'resumable',
    // On the profile and in the feed, not only among the reels. Meta does
    // not say what happens without it.
    if (kind == InstagramPostKind.reel) 'share_to_feed': true,
    if (caption.isNotEmpty) 'caption': caption,
    if (collaborators.isNotEmpty) 'collaborators': collaborators,
    if (cover > Duration.zero) 'thumb_offset': cover.inMilliseconds,
    if (madeWithAi) 'is_ai_generated': true,
  };
}

final _hashtag = RegExp(r'(?<![\p{L}\p{N}_&])#[\p{L}\p{N}_]+', unicode: true);
final _mention = RegExp(r'(?<![\p{L}\p{N}_.])@[A-Za-z0-9._]+', unicode: true);

int hashtagsIn(String caption) => _hashtag.allMatches(caption).length;
int mentionsIn(String caption) => _mention.allMatches(caption).length;

/// The names in what the person typed: with or without `@`, separated by
/// blanks or commas, each one once.
List<String> collaboratorsIn(String text) => {
  for (final part in text.split(RegExp(r'[\s,;]+')))
    if (part.replaceFirst('@', '') case final name when name.isNotEmpty)
      name.toLowerCase(),
}.toList();
