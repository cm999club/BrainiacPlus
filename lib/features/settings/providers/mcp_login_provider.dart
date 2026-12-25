import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/google/google_remote_mcp.dart';
import '../../../core/google/google_workspace.dart' show GoogleStore;
import '../../../core/services/bookkeeping_io.dart' show appHomeDir;
import '../../ai_assistant/mcp/mcp_oauth.dart';

/// The logins of remote MCP servers, for the page: whether one is logged
/// in, log in (the browser opens on the server's page), log out. A provider
/// so the tests replace it: no browser, no network.
class McpLogins {
  McpLogins({
    McpOAuthStore? store,
    McpOAuth? oauth,
    Future<bool> Function(Uri)? openBrowser,
  }) : _store = store ?? _defaultStore(),
       _oauth = oauth ?? McpOAuth(http: IoOAuthHttp()),
       _openBrowser =
           openBrowser ??
           ((u) => launchUrl(u, mode: LaunchMode.externalApplication));

  final McpOAuthStore? _store;
  final McpOAuth _oauth;
  final Future<bool> Function(Uri) _openBrowser;

  static McpOAuthStore? _defaultStore() {
    final home = appHomeDir();
    return home == null || home.isEmpty ? null : McpOAuthStore(home);
  }

  bool isLoggedIn(String url) => _store?.read(url) != null;

  /// Logs in to [url]; throws [McpOAuthFailure] with the reason. One of
  /// Google's servers ([GoogleRemoteService]) registers no app: it takes the
  /// OAuth client the person saved in the «Google» card.
  Future<void> login(String url) async {
    final store = _store;
    if (store == null) {
      throw const McpOAuthFailure('Cartella home non trovata.');
    }
    final google = GoogleRemoteService.at(url);
    final McpOAuthGrant grant;
    if (google != null && google.needsLogin) {
      final files = GoogleStore(store.home);
      final client = files.readClient();
      if (client == null) {
        throw const McpOAuthFailure(
          'Prima salva il tuo client OAuth in Connessioni → Google.',
        );
      }
      grant = await _oauth.login(
        Uri.parse(url),
        openBrowser: _openBrowser,
        plan: googleRemotePlan(google),
        client: (id: client.clientId, secret: client.clientSecret),
        extra: googleRemoteLoginExtras(files.readAccount()),
      );
    } else {
      grant = await _oauth.login(Uri.parse(url), openBrowser: _openBrowser);
    }
    if (!store.put(url, grant)) {
      throw const McpOAuthFailure('Non riesco a salvare l\'accesso.');
    }
  }

  void logout(String url) => _store?.remove(url);
}

final mcpLoginsProvider = Provider<McpLogins>((ref) => McpLogins());
