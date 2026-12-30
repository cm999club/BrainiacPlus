import 'package:material_ui/material_ui.dart';

import '../../core/git_hosts/git_host.dart';
import '../../core/git_hosts/gitlab_api.dart';
import '../../core/l10n/l10n.dart';
import '../../core/services/github/github_app.dart';
import '../../core/services/service_logo.dart';
import '../../core/theme/app_icons.dart';
import '../../core/widgets/info_button.dart';

/// The «(i)» buttons of the places that use git and GitHub (the user's
/// request of 2026-12-06): one text per place, so the card in
/// «Connessioni», the onboarding, the project's history, the .env on
/// GitHub and the threads say the same things in the same words.
///
/// The texts state what the code does (spec 2026-11-05-github-link,
/// 2026-11-24-github-app, 2026-11-23-env-github, 2026-11-10-project-history,
/// 2026-12-02-project-threads); a change there changes them here.
enum GitInfoTopic { github, gitlab, git, envOnGithub, threads }

class GitInfoButton extends StatelessWidget {
  const GitInfoButton(this.topic, {super.key, this.size = 16, this.openUrl});

  final GitInfoTopic topic;
  final double size;

  /// Opens a link; the browser when null. A seam for tests.
  final Future<bool> Function(Uri)? openUrl;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final (
      String title,
      List<ServiceLogo> logos,
      List<InfoSection> sections,
      List<InfoLink> links,
    ) = switch (topic) {
      GitInfoTopic.github => (
        t.giGithubTitle,
        const [ServiceLogo.github],
        [
          InfoSection(
            icon: AppIcons.plug,
            heading: t.giGithubWhatH,
            body: t.giGithubWhat,
          ),
          InfoSection(
            icon: AppIcons.key,
            heading: t.giGithubLoginH,
            body: t.giGithubLogin,
          ),
          InfoSection(
            icon: AppIcons.shieldCheck,
            heading: t.giGithubNeverH,
            body: t.giGithubNever,
          ),
          InfoSection(
            icon: AppIcons.close,
            heading: t.giGithubRevokeH,
            body: t.giGithubRevoke,
          ),
        ],
        [
          InfoLink(
            label: t.giLinkAuthorizations,
            url: Uri.parse(kGithubAppAuthorizationsUrl),
          ),
          InfoLink(
            label: t.giLinkGhManual,
            url: Uri.parse('https://cli.github.com/manual/'),
          ),
        ],
      ),
      GitInfoTopic.gitlab => (
        t.giGitlabTitle,
        const [ServiceLogo.gitlab],
        [
          InfoSection(
            icon: AppIcons.plug,
            heading: t.giGitlabWhatH,
            body: t.giGitlabWhat,
          ),
          InfoSection(
            icon: AppIcons.key,
            heading: t.giGitlabTokenH,
            body: t.giGitlabToken,
          ),
          InfoSection(
            icon: AppIcons.shieldCheck,
            heading: t.giGitlabNeverH,
            body: t.giGitlabNever,
          ),
          InfoSection(
            icon: AppIcons.close,
            heading: t.giGitlabRevokeH,
            body: t.giGitlabRevoke,
          ),
        ],
        [
          InfoLink(
            label: t.giLinkGitlabTokens,
            url: GitlabApi.tokensPage(GitServer.gitlabCom),
          ),
          InfoLink(
            label: t.giLinkGitlabDocs,
            url: Uri.parse(
              'https://docs.gitlab.com/user/profile/personal_access_tokens/',
            ),
          ),
        ],
      ),
      GitInfoTopic.git => (
        t.giGitTitle,
        const [ServiceLogo.git],
        [
          InfoSection(
            icon: AppIcons.gitBranch,
            heading: t.giGitHistoryH,
            body: t.giGitHistory,
          ),
          InfoSection(
            icon: AppIcons.shieldCheck,
            heading: t.giGitSafeH,
            body: t.giGitSafe,
          ),
          InfoSection(
            icon: AppIcons.history,
            heading: t.giGitTryH,
            body: t.giGitTry,
          ),
          InfoSection(
            icon: AppIcons.ai,
            heading: t.giGitAgentH,
            body: t.giGitAgent,
          ),
        ],
        [
          InfoLink(
            label: t.giLinkGitDocs,
            url: Uri.parse('https://git-scm.com/doc'),
          ),
        ],
      ),
      GitInfoTopic.envOnGithub => (
        t.giSecretsTitle,
        const [ServiceLogo.github],
        [
          InfoSection(
            icon: AppIcons.key,
            heading: t.giSecretsWhatH,
            body: t.giSecretsWhat,
          ),
          InfoSection(
            icon: AppIcons.shieldCheck,
            heading: t.giSecretsHowH,
            body: t.giSecretsHow,
          ),
          InfoSection(
            icon: AppIcons.key,
            heading: t.giSecretsVaultH,
            body: t.giSecretsVault,
          ),
        ],
        [
          InfoLink(
            label: t.giLinkSecretsDocs,
            url: Uri.parse(
              'https://docs.github.com/en/actions/security-for-github-actions/security-guides/using-secrets-in-github-actions',
            ),
          ),
        ],
      ),
      GitInfoTopic.threads => (
        t.giThreadsTitle,
        const [ServiceLogo.git],
        [
          InfoSection(
            icon: AppIcons.gitBranch,
            heading: t.giThreadsBranchH,
            body: t.giThreadsBranch,
          ),
          InfoSection(
            icon: AppIcons.check,
            heading: t.giThreadsMergeH,
            body: t.giThreadsMerge,
          ),
        ],
        const <InfoLink>[],
      ),
    };
    return InfoButton(
      key: ValueKey('info.${topic.name}'),
      title: title,
      logos: logos,
      sections: sections,
      links: links,
      size: size,
      openUrl: openUrl,
    );
  }
}
