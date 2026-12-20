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
