import 'dart:io';

import '../../../core/gateway/gateway_token_file.dart';
import '../../../core/services/bookkeeping_io.dart';
import '../../../core/services/github/github_app_token.dart';
import '../../../core/git_hosts/io/git_host_store.dart';
import '../../../core/google/google_workspace.dart' show GoogleStore;
import '../../../core/echo/echo_store.dart' show EchoStore;
import '../../../core/instagram/instagram_store.dart' show InstagramStore;
import '../../../core/n8n/n8n_client.dart' show N8nStore;
import '../../../core/whatsapp/whatsapp_store.dart';
import '../mcp/mcp_oauth.dart' show McpOAuthStore;
import 'gateway_secret_scrubber.dart';

/// How the app's own code reads and writes the project files that end up in
/// a prompt (rules, description, memory, plan, skills) and the files it keeps
/// in `<project>/.brainiac/`.
///
/// A project is somebody else's folder: it may hold a link
/// `AGENTS.md -> ~/.brainiac/gateway/claude-code.token`. The agent's file
/// tools refuse such a path; these helpers hold the app's own loaders to the
/// same rule, so no token reaches a model (or an MCP client) through a file
/// the app reads on its own. Pure `dart:io`, no Flutter.

export '../../../core/services/bookkeeping_io.dart'
    show
        appHomeDir,
        isOffLimitsToReaders,
        ProjectFileWriteRefused,
        writeBookkeepingBytes,
        writeBookkeepingFile;

/// The values of the gateway tokens to hide under [home]: the bridge tokens
/// of the desktop and of Claude Code, and the BrainiacPlus GitHub App's user
/// token, the remote MCP logins and the keys of the services the app is
/// linked to. Short or unreadable ones are skipped.
List<String> gatewayKnownSecrets([String? home]) {
  final h = home ?? appHomeDir();
  if (h == null || h.isEmpty) return const [];
  final found = <String>[];
  for (final path in gatewayBridgeTokenPaths(h)) {
    final v = readGatewayTokenFile(path)?.trim();
    if (v != null && v.length >= 8) found.add(v);
  }
  final github = GithubAppTokenStore(h).read()?.token;
  if (github != null && github.length >= 8) found.add(github);
  // I token degli accessi ai server MCP remoti.
  found.addAll(McpOAuthStore(h).secrets());
  // Le chiavi dell'OpenWA personale (admin, lettura, invio).
  found.addAll(WhatsappStore(h).knownSecrets());
  // La chiave API di n8n.
  found.addAll(N8nStore(h).knownSecrets());
  // Il client OAuth e i token dell'account Google.
  found.addAll(GoogleStore(h).knownSecrets());
  // Le chiavi degli Echo collegati.
  found.addAll(EchoStore(h).knownSecrets());
  // I token di GitLab, Gitea e degli altri server Git.
  found.addAll(GitHostStore(h).secrets());
  // La chiave di Instagram.
  found.addAll(InstagramStore(h).knownSecrets());
  return found;
}

/// [text] with every gateway token hidden.
String scrubForModel(String text) =>
    scrubGatewaySecrets(text, known: gatewayKnownSecrets());

/// The text of the project file [path], or null when it is not there, cannot
/// be read, or lies (physically, after every link) inside `~/.brainiac`.
/// What is read goes through the token scrubber.
String? readProjectFileText(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    if (isOffLimitsToReaders(path)) return null;
    return scrubForModel(file.readAsStringSync());
  } catch (_) {
    return null;
  }
}
