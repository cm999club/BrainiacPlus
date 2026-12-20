import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/services/bookkeeping_io.dart' show appHomeDir;
import '../../ai_assistant/mcp/mcp_oauth.dart';

/// The logins of remote MCP servers, for the page: whether one is logged
/// in, log in (the browser opens on the server's page), log out. A provider
/// so the tests replace it: no browser, no network.
class McpLogins {
  McpLogins({McpOAuthStore? store, McpOAuth? oauth})
    : _store = store ?? _defaultStore(),
      _oauth = oauth ?? McpOAuth(http: IoOAuthHttp());

  final McpOAuthStore? _store;
  final McpOAuth _oauth;

  static McpOAuthStore? _defaultStore() {
    final home = appHomeDir();
    return home == null || home.isEmpty ? null : McpOAuthStore(home);
  }

  bool isLoggedIn(String url) => _store?.read(url) != null;

  /// Logs in to [url]; throws [McpOAuthFailure] with the reason.
  Future<void> login(String url) async {
    final store = _store;
    if (store == null) {
      throw const McpOAuthFailure('Cartella home non trovata.');
    }
    final grant = await _oauth.login(
      Uri.parse(url),
      openBrowser: (u) => launchUrl(u, mode: LaunchMode.externalApplication),
    );
    if (!store.put(url, grant)) {
      throw const McpOAuthFailure('Non riesco a salvare l\'accesso.');
    }
  }

  void logout(String url) => _store?.remove(url);
}

final mcpLoginsProvider = Provider<McpLogins>((ref) => McpLogins());
