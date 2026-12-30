/// The gateway's tokens never reach the AI agent (spec
/// 2026-11-22-go-gateway-design, «Sicurezza»). Pure Dart.
library;

/// What the model reads in place of a gateway token.
const gatewaySecretHidden = '[valore nascosto: token]';

final RegExp _clientToken = RegExp(r'bpgw_[A-Za-z0-9_-]{43}');

/// A GitHub token: user-to-server (`ghu_`, the BrainiacPlus app's), its
/// refresh token (`ghr_`), OAuth (`gho_`), personal (`ghp_`), and the
/// fine-grained personal one (`github_pat_`).
final RegExp _githubToken = RegExp(
  r'\b(?:gh[uorps]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{60,})',
);

/// A GitLab token: personal (`glpat-`), OAuth (`gloas-`), deploy, runner, CI
/// job, trigger, feed, mail, agent, workspace, SCIM, feature flags, HTTP
/// cloning, Jira (docs.gitlab.com/security/tokens, 2026-12-29). The newer ones
/// carry a part after a dot.
final RegExp _gitlabToken = RegExp(
  r'\bgl(?:pat|oas|dt|rtr?|cbt|ptt|ft|imt|'
  r'agent|wt|soat|ffct|hcat|jsrt)-'
  r'[A-Za-z0-9_-]{20,}(?:\.[A-Za-z0-9_-]+)*',
);

/// [text] without any gateway client token (`bpgw_` + 43 characters),
/// without any GitHub or GitLab token, and without any value of [known] (the
/// desktop bridge token, the Meta tokens, a Gitea's, which has no shape).
/// Empty known values are ignored: replacing "" would corrupt the text.
String scrubGatewaySecrets(String text, {Iterable<String> known = const []}) {
  var out = text
      .replaceAll(_clientToken, gatewaySecretHidden)
      .replaceAll(_githubToken, gatewaySecretHidden)
      .replaceAll(_gitlabToken, gatewaySecretHidden);
  for (final value in known) {
    if (value.isEmpty) continue;
    out = out.replaceAll(value, gatewaySecretHidden);
  }
  return out;
}
