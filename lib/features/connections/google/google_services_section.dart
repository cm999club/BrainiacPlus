import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/google/google_product.dart';
import '../../../core/google/google_remote_mcp.dart';
import '../../../core/theme/app_icons.dart';
import '../../ai_assistant/mcp/mcp_providers.dart' show mcpConnectionProvider;
import '../../ai_assistant/mcp/mcp_server_config.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/mcp_login_provider.dart';
import '../../settings/providers/mcp_servers_controller.dart';
import '../github_app_login.dart' show githubOpenUrlProvider;
import 'google_parts.dart';
import 'google_setup.dart' show googleQuietButton;

/// «Cloud e sviluppo» at the bottom of the Google card: one row per
/// server Google hosts ([GoogleRemoteService]), each connected on its own.
/// A server answers its tool list without a login, so the row looks at the
/// saved login, not at the connection, before it says «collegato».
class GoogleServicesSection extends ConsumerStatefulWidget {
  const GoogleServicesSection({required this.hasClient, super.key});

  /// Whether the person saved their OAuth client (step 1 of the card).
  final bool hasClient;

  @override
  ConsumerState<GoogleServicesSection> createState() =>
      _GoogleServicesSectionState();
}

class _GoogleServicesSectionState extends ConsumerState<GoogleServicesSection> {
  final _busy = <GoogleRemoteService>{};
  final _errors = <GoogleRemoteService, String>{};

  McpServerConfig? _serverOf(GoogleRemoteService s) => ref
      .read(extendedSettingsProvider)
      .mcpServers
      .where((m) => m.url == s.url)
      .firstOrNull;

  /// The login first, then the server: a login left halfway adds nothing.
  Future<void> _connect(GoogleRemoteService s) async {
    // A login made elsewhere (the project's sources) is good here too; an
    // «Accedi di nuovo» asks for a new one.
    final reuse =
        _serverOf(s) == null && ref.read(mcpLoginsProvider).isLoggedIn(s.url);
    if (s.needsLogin && !reuse) {
      setState(() {
        _busy.add(s);
        _errors.remove(s);
      });
      String? error;
      try {
        await ref.read(mcpLoginsProvider).login(s.url);
      } catch (e) {
        error = '$e';
      }
      if (!mounted) return;
      setState(() {
        _busy.remove(s);
        if (error != null) _errors[s] = error;
      });
      if (error != null) return;
    }
    if (_serverOf(s) == null) {
      McpServersEditor(ref.read).add([googleRemoteServer(s)]);
    } else {
      ref.invalidate(mcpConnectionProvider);
    }
    setState(() {});
  }

  void _disconnect(GoogleRemoteService s) {
    final server = _serverOf(s);
    if (server != null) {
      // Non `remove`: quello lascia un «Annulla» in sospeso nella pagina MCP.
      final editor = McpServersEditor(ref.read);
      editor.save([
        for (final m in editor.servers)
          if (m.url != s.url) m,
      ]);
    }
    ref.read(mcpLoginsProvider).logout(s.url);
    setState(() => _errors.remove(s));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    return Column(
      key: const ValueKey('google.services'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.hasClient)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(t.gglMoreNeedClient, style: googleMuted()),
          ),
        for (final s in GoogleRemoteService.values)
          _row(s, servers.where((m) => m.url == s.url).firstOrNull),
      ],
    );
  }

  Widget _row(GoogleRemoteService s, McpServerConfig? server) {
    final t = context.l10n;
    final about = switch (s) {
      GoogleRemoteService.notebook => t.gglSvcNotebook,
      GoogleRemoteService.colab => t.gglSvcColab,
      GoogleRemoteService.maps => t.gglSvcMaps,
      GoogleRemoteService.analytics => t.gglSvcAnalytics,
      GoogleRemoteService.bigquery => t.gglSvcBigquery,
      GoogleRemoteService.cloudRun => t.gglSvcCloudRun,
      GoogleRemoteService.cloudStorage => t.gglSvcCloudStorage,
      GoogleRemoteService.developerDocs => t.gglSvcDevDocs,
    };
    final id = 'google.svc.${s.name}';
    final loggedIn =
        !s.needsLogin || ref.read(mcpLoginsProvider).isLoggedIn(s.url);
    final on = server != null && loggedIn;
    final busy = _busy.contains(s);
    final canLogin = !busy && (widget.hasClient || !s.needsLogin);
    final api = googleEnableRemoteApiUrl(s);
    final quiet = TextButton.styleFrom(foregroundColor: Colors.white);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              s.label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (on)
              Text(
                server.enabled ? t.gglSvcOn : t.gglSvcOff,
                key: ValueKey('$id.on'),
                style: TextStyle(
                  color: server.enabled ? HudTheme.ok : HudTheme.amber,
                  fontSize: 12,
                ),
              ),
          ],
        ),
        const SizedBox(height: 1),
        Text(about, style: googleMuted(12)),
        if (busy) Text(t.gglSignInSent, style: googleMuted(12)),
      ],
    );
    final actions = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!on && api != null)
          TextButton.icon(
            key: ValueKey('$id.api'),
            style: quiet,
            onPressed: () => unawaited(ref.read(githubOpenUrlProvider)(api)),
            icon: const Icon(AppIcons.externalLink, size: 14),
            label: Text(t.gglSvcEnableApi),
          ),
        if (!on)
          OutlinedButton(
            key: ValueKey('$id.connect'),
            style: googleQuietButton,
            onPressed: canLogin ? () => _connect(s) : null,
            child: Text(server == null ? t.gglSvcConnect : t.gglSvcSignIn),
          ),
        if (on && s.needsLogin)
          TextButton(
            key: ValueKey('$id.again'),
            style: quiet,
            onPressed: canLogin ? () => _connect(s) : null,
            child: Text(t.gglSvcSignInAgain),
          ),
        if (server != null)
          TextButton(
            key: ValueKey('$id.remove'),
            style: quiet,
            onPressed: busy ? null : () => _disconnect(s),
            child: Text(t.gglSvcRemove),
          ),
      ],
    );
    return Container(
      key: ValueKey(id),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 600;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      GoogleArt.product(GoogleProduct.ofRemote(s)),
                      const SizedBox(width: 12),
                      Expanded(child: words),
                      if (wide) ...[const SizedBox(width: 14), actions],
                    ],
                  ),
                  if (!wide) ...[const SizedBox(height: 8), actions],
                ],
              );
            },
          ),
          if (_errors[s] case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: GoogleNotice(
                key: ValueKey('$id.error'),
                tone: HudTheme.danger,
                title: e,
              ),
            ),
        ],
      ),
    );
  }
}
