/// The GitHub App «BrainiacPlus» (spec 2026-11-24-github-app-design).
///
/// The person registered it on their own account; the app logs in with
/// the device flow, which needs only the Client ID. The Client ID is
/// public (GitHub shows it on the app's page and in every login URL): no
/// client secret and no private key live in the app or in the repository.
library;

/// The Client ID of the GitHub App, registered on 2026-11-29 on the
/// cm999club account (App ID 5977018). An empty value hides the
/// «Accedi con BrainiacPlus» button.
const String kGithubAppClientId = 'Iv23liPbminkUnLHRq43';

/// Where the person revokes the app's access (the app cannot: revoking a
/// user token needs the client secret).
const String kGithubAppAuthorizationsUrl =
    'https://github.com/settings/apps/authorizations';

/// Where the person installs the app and picks the repositories it works on.
const String kGithubAppInstallUrl =
    'https://github.com/apps/brainiacplus/installations/new';

/// Where the person adds a repository to an app that is installed already.
String githubInstallationUrl(int id) =>
    'https://github.com/settings/installations/$id';

/// GitHub's «new repository» page, filled in: the person looks, and creates
/// it there (documented: «Creating a repository from a URL query»).
Uri newRepositoryUrl(String name, {required bool private}) => Uri.https(
  'github.com',
  '/new',
  {'name': name, 'visibility': private ? 'private' : 'public', 'owner': '@me'},
);
