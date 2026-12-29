import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/publish_destination.dart';

/// What is about to leave the computer and for where, read before anyone is
/// asked: what the card of a publish shows, piece by piece, instead of a
/// line of shell.
class PublishAsk {
  const PublishAsk({
    required this.place,
    required this.repo,
    required this.branch,
    required this.commits,
    required this.first,
    required this.command,
    required this.reason,
    this.login,
    this.visibility,
    this.notes = const [],
  });

  final PublishPlace place;

  /// The account it goes with; null over ssh, where the key decides.
  final String? login;

  /// `group/name`, or the bare name of a new one in the person's own space.
  final String repo;
  final String branch;
  final int commits;

  /// Whether the repository is made now.
  final bool first;

  /// Who will read it; null when the service has not said.
  final RepoVisibility? visibility;

  /// What the person should know besides: old authors, unexpected ones,
  /// pictures still to authorise.
  final List<String> notes;

  /// What runs, and the whole of it in words: what the phone, the transcript
  /// and the plain dialog show.
  final String command;
  final String reason;

  /// A new repository anybody can read: what cannot be taken back.
  bool get opensToAll => first && visibility == RepoVisibility.public;
}

/// Asks the person; true only for a yes.
typedef ConfirmPublish = Future<bool> Function(PublishAsk ask);

/// A place as the person and the model read it: its name, with the service
/// when the name is only an address.
String placeLabel(PublishPlace place) =>
    place.kind == GitHostKind.gitlab && place.server != GitServer.gitlabCom
    ? '${place.name} (GitLab)'
    : place.name;
