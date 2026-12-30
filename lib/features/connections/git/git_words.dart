import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/git_host_api.dart';
import '../../../core/git_hosts/io/ssh_folder.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/services/service_logo.dart';
import 'git_providers.dart';

/// What a server's software is called.
String gitKindName(AppLocalizations t, GitHostKind kind) => switch (kind) {
  GitHostKind.gitlab => ServiceLogo.gitlab.label,
  GitHostKind.gitea => 'Gitea',
  GitHostKind.other => ServiceLogo.git.label,
};

/// The logo of a server: GitLab's own, Git's for the ones the app has no
/// official logo of.
ServiceLogo gitKindLogo(GitHostKind kind) =>
    kind == GitHostKind.gitlab ? ServiceLogo.gitlab : ServiceLogo.git;

/// Why something with [server] did not go, in words for the person.
String gitProblemWords(AppLocalizations t, Object error, String server) =>
    switch (error) {
      GitHostNotSaved() => t.gitcNotSaved,
      GitHostException(:final problem, :final detail) => switch (problem) {
        GitHostProblem.network => t.gitcErrNetwork(server),
        GitHostProblem.certificate => t.gitcErrCertificate(server),
        GitHostProblem.unauthorized => t.gitcErrToken,
        GitHostProblem.scope => t.gitcErrScope,
        GitHostProblem.forbidden => t.gitcErrForbidden(server),
        GitHostProblem.notFound => t.gitcErrNotFound(server),
        GitHostProblem.taken => t.gitcErrTaken,
        GitHostProblem.tooManyCalls => t.gitcErrTooMany(server),
        GitHostProblem.notTheApi => t.gitcErrNotTheApi(server),
        GitHostProblem.temporary => t.gitcErrTemporary(server),
        GitHostProblem.other => t.gitcErrOther(
          server,
          detail.isEmpty ? '?' : detail,
        ),
      },
      _ => t.gitcErrOther(server, '$error'),
    };

String gitAddressWords(AppLocalizations t, GitAddressProblem problem) =>
    switch (problem) {
      GitAddressProblem.empty => t.gitcAddressEmpty,
      GitAddressProblem.notEncrypted => t.gitcAddressPlain,
      GitAddressProblem.invalid => t.gitcAddressBad,
    };

String gitVisibilityWord(AppLocalizations t, RepoVisibility v) => switch (v) {
  RepoVisibility.private => t.gitcPrivate,
  RepoVisibility.internal => t.gitcInternal,
  RepoVisibility.public => t.gitcPublic,
};

/// How a try at entering a server over ssh went; the second is whether it
/// went well.
(String, bool) sshTryWords(AppLocalizations t, SshTry said) =>
    switch (said.outcome) {
      SshTryOutcome.welcome => (
        said.name == null ? t.gitcTryIn : t.gitcTryInAs(said.name!),
        true,
      ),
      SshTryOutcome.unknownServer => (t.gitcTryUnknown, false),
      SshTryOutcome.changedServer => (t.gitcTryChanged, false),
      SshTryOutcome.refused => (t.gitcTryRefused, false),
      SshTryOutcome.unreachable => (t.gitcTrySilent, false),
      SshTryOutcome.noSsh => (t.gitcNoSsh, false),
      SshTryOutcome.other => (
        t.gitcErrOther('ssh', said.detail.isEmpty ? '?' : said.detail),
        false,
      ),
    };

String sshFolderWords(AppLocalizations t, SshFolderException e) =>
    switch (e.problem) {
      SshFolderProblem.alreadyThere => t.gitcKeyThere,
      SshFolderProblem.noTool => t.gitcNoSsh,
      SshFolderProblem.notWritten => t.gitcSshNotWritten(
        e.detail.isEmpty ? '?' : e.detail,
      ),
    };
