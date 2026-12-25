import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/google/google_workspace.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/colors.dart';
import '../../ai_assistant/mcp/mcp_providers.dart' show mcpConnectionProvider;
import '../../ai_assistant/mcp/mcp_registry.dart';
import '../../ai_assistant/mcp/mcp_server_config.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/mcp_servers_controller.dart';
import '../github_app_login.dart' show githubOpenUrlProvider;
import 'package:brainiac_plus/core/platform/user_home.dart';
import 'google_services_section.dart';

/// The home whose `~/.brainiac/google` the card reads. A seam for the tests.
final googleHomeProvider = Provider<String>((ref) => userHomeDir() ?? '');

/// Where the Google part stands, read from the files of
/// `~/.brainiac/google` and from the settings: no client yet, a client but
/// no sign-in, signed in.
enum GoogleStep { noClient, signIn, ready }

/// The step, re-read on [ref.invalidate] (after a save, a sign-in, a
/// sign-out). Only file checks: no network, no process.
final googleStepProvider = Provider.autoDispose<GoogleStep>((ref) {
  final store = GoogleStore(ref.watch(googleHomeProvider));
  if (!store.hasClient) return GoogleStep.noClient;
  final hasServer = ref.watch(
    extendedSettingsProvider.select(
      (s) => s.mcpServers.any((m) => m.name == kGoogleMcpServerName),
    ),
  );
  return hasServer && store.signedIn ? GoogleStep.ready : GoogleStep.signIn;
});

/// «Google» in Connessioni: the whole suite for the person and for the chat
/// agent, through workspace-mcp and the person's own OAuth client (see
/// `lib/core/google/google_workspace.dart`). Three steps: the client, the
/// services, the server and the sign-in.
class GoogleCard extends ConsumerStatefulWidget {
  const GoogleCard({super.key});

  @override
  ConsumerState<GoogleCard> createState() => _GoogleCardState();
}

class _GoogleCardState extends ConsumerState<GoogleCard> {
  final _client = TextEditingController();
  final _secret = TextEditingController();
  final _account = TextEditingController();
  GoogleWorkspaceChoice? _choice;
  bool _editClient = false;
  String? _note;
  bool _noteIsError = false;
  Timer? _waitSignIn;

  @override
  void dispose() {
    _client.dispose();
    _secret.dispose();
    _account.dispose();
    _waitSignIn?.cancel();
    super.dispose();
  }

  GoogleStore get _store => GoogleStore(ref.read(googleHomeProvider));

  McpServerConfig? get _server => ref
      .read(extendedSettingsProvider)
      .mcpServers
      .where((s) => s.name == kGoogleMcpServerName)
      .firstOrNull;

  void _say(String? text, {bool error = false}) => setState(() {
    _note = text;
    _noteIsError = error;
  });

  Future<void> _saveClient() async {
    final t = context.l10n;
    final pasted = _client.text.trim();
    final client =
        GoogleOAuthClient.fromJson(pasted) ??
        GoogleOAuthClient(pasted, _secret.text.trim());
    if (client.problem case final p?) return _say(p, error: true);
    if (!isGoogleAccount(_account.text.trim())) {
      return _say(t.gglAccountBad, error: true);
    }
    try {
      await _store.writeClient(client);
      await _store.writeAccount(_account.text);
    } catch (e) {
      return _say('$e', error: true);
    }
    _client.clear();
    _secret.clear();
    _editClient = false;
    // Un server già salvato prende il nuovo account.
    if (_server case final s?) _saveServer(GoogleWorkspaceChoice.fromServer(s));
    ref.invalidate(googleStepProvider);
    _say(null);
  }

  void _saveServer(GoogleWorkspaceChoice choice) {
    final editor = McpServersEditor(ref.read);
    final previous = _server;
    final server = googleWorkspaceServer(
      ref.read(googleHomeProvider),
      choice,
      previous: previous,
    );
    if (previous == null) {
      editor.add([server]);
    } else {
      editor.replace(kGoogleMcpServerName, server);
    }
    ref.invalidate(googleStepProvider);
  }

  Future<void> _signIn() async {
    final t = context.l10n;
    final account = _store.readAccount();
    if (account == null) return _say(t.gglAccountBad, error: true);
    _say(t.gglSignInWait);
    final McpRegistry registry;
    try {
      registry = await ref.read(mcpConnectionProvider.future);
    } catch (e) {
      return _say('$e', error: true);
    }
    final result = await registry.call(
      '$kMcpToolPrefix${kGoogleMcpServerName}__start_google_auth',
      jsonEncode({
        'service_name': 'Google Workspace',
        'user_google_email': account,
      }),
    );
    if (!mounted) return;
    if (!result.ok) return _say(result.output, error: true);
    _say(t.gglSignInSent);
    // Il ritorno da Google scrive i token: si guarda la cartella ogni 3 s,
    // per tre minuti al più.
    _waitSignIn?.cancel();
    var left = 60;
    _waitSignIn = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (!mounted || --left <= 0) return timer.cancel();
      if (_store.signedIn) {
        timer.cancel();
        ref.invalidate(googleStepProvider);
        _say(null);
      }
    });
  }

  void _signOut() {
    _store.signOut();
    ref.invalidate(googleStepProvider);
    _say(null);
  }

  void _open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final step = ref.watch(googleStepProvider);
    final server = ref.watch(
      extendedSettingsProvider.select(
        (s) => s.mcpServers
            .where((m) => m.name == kGoogleMcpServerName)
            .firstOrNull,
      ),
    );
    final choice =
        _choice ??
        (server == null
            ? const GoogleWorkspaceChoice()
            : GoogleWorkspaceChoice.fromServer(server));
    final muted = TextStyle(
      color: Colors.white.withValues(alpha: 0.6),
      fontSize: 12.5,
      height: 1.45,
    );
    final store = _store;
    final client = store.readClient();
    return _NightPanel(
      child: Column(
        key: const ValueKey('google.card'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.gglIntro, style: muted),
          const SizedBox(height: 16),
          _heading(t.gglStep1),
          if (client != null && !_editClient) ...[
            Text(
              t.gglClientSaved(client.clientId, store.readAccount() ?? '—'),
              key: const ValueKey('google.client.saved'),
              style: muted,
            ),
            const SizedBox(height: 6),
            TextButton(
              key: const ValueKey('google.client.change'),
              onPressed: () => setState(() => _editClient = true),
              child: Text(t.gglChangeClient),
            ),
          ] else
            ..._clientForm(choice, muted),
          const SizedBox(height: 18),
          _heading(t.gglStep2),
          _services(choice),
          const SizedBox(height: 18),
          _heading(t.gglStep3),
          ..._connect(step, server, choice, client != null, muted),
          if (_note case final n?) ...[
            const SizedBox(height: 10),
            Text(
              n,
              key: const ValueKey('google.note'),
              style: TextStyle(
                color: _noteIsError ? HudTheme.danger : HudTheme.ok,
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 22),
          _heading(t.gglMoreTitle),
          GoogleServicesSection(hasClient: client != null),
        ],
      ),
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  List<Widget> _clientForm(GoogleWorkspaceChoice choice, TextStyle muted) {
    final t = context.l10n;
    return [
      Text(t.gglStep1How, style: muted),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('google.open.apis'),
            onPressed: () => _open(googleEnableApisUrl(choice.services)),
            icon: const Icon(AppIcons.externalLink, size: 15),
            label: Text(t.gglOpenApis),
          ),
          OutlinedButton.icon(
            key: const ValueKey('google.open.consent'),
            onPressed: () => _open(kGoogleConsentUrl),
            icon: const Icon(AppIcons.externalLink, size: 15),
            label: Text(t.gglOpenConsent),
          ),
          OutlinedButton.icon(
            key: const ValueKey('google.open.credentials'),
            onPressed: () => _open(kGoogleCredentialsUrl),
            icon: const Icon(AppIcons.externalLink, size: 15),
            label: Text(t.gglOpenCredentials),
          ),
        ],
      ),
      const SizedBox(height: 10),
      TextField(
        key: const ValueKey('google.client.field'),
        controller: _client,
        minLines: 1,
        maxLines: 4,
        decoration: InputDecoration(isDense: true, hintText: t.gglClientField),
      ),
      const SizedBox(height: 8),
      TextField(
        key: const ValueKey('google.secret.field'),
        controller: _secret,
        obscureText: true,
        decoration: InputDecoration(isDense: true, hintText: t.gglSecretField),
      ),
      const SizedBox(height: 8),
      TextField(
        key: const ValueKey('google.account.field'),
        controller: _account,
        decoration: InputDecoration(isDense: true, hintText: t.gglAccountField),
      ),
      const SizedBox(height: 10),
      FilledButton(
        key: const ValueKey('google.client.save'),
        onPressed: _saveClient,
        child: Text(t.wapSave),
      ),
    ];
  }

  Widget _services(GoogleWorkspaceChoice choice) {
    final t = context.l10n;
    final muted = TextStyle(
      color: Colors.white.withValues(alpha: 0.55),
      fontSize: 12,
      height: 1.4,
    );
    void set(GoogleWorkspaceChoice c) => setState(() => _choice = c);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final s in GoogleService.values)
              FilterChip(
                key: ValueKey('google.service.${s.cli}'),
                label: Text(s.label),
                selected: choice.services.contains(s),
                onSelected: (on) => set(
                  choice.copyWith(
                    services: on
                        ? {...choice.services, s}
                        : ({...choice.services}..remove(s)),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(t.gglServicesNote, style: muted),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          children: [
            for (final (tier, label) in [
              (GoogleToolTier.core, t.gglTierCore),
              (GoogleToolTier.extended, t.gglTierExtended),
              (GoogleToolTier.complete, t.gglTierComplete),
            ])
              ChoiceChip(
                key: ValueKey('google.tier.${tier.cli}'),
                label: Text(label),
                selected: choice.tier == tier,
                onSelected: (_) => set(choice.copyWith(tier: tier)),
              ),
          ],
        ),
        const SizedBox(height: 6),
        SwitchListTile(
          key: const ValueKey('google.readonly'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: choice.readOnly,
          onChanged: (on) => set(choice.copyWith(readOnly: on)),
          title: Text(
            t.gglReadOnly,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          subtitle: Text(t.gglReadOnlySub, style: muted),
        ),
      ],
    );
  }

  List<Widget> _connect(
    GoogleStep step,
    McpServerConfig? server,
    GoogleWorkspaceChoice choice,
    bool hasClient,
    TextStyle muted,
  ) {
    final t = context.l10n;
    final changed =
        server == null ||
        !server.sameProcess(
          googleWorkspaceServer(
            ref.read(googleHomeProvider),
            choice,
            previous: server,
          ),
        );
    final noServices = choice.services.isEmpty;
    return [
      if (!hasClient)
        Text(
          t.gglNeedClient,
          key: const ValueKey('google.needclient'),
          style: muted,
        )
      else ...[
        if (server != null) _serverLine(server, muted),
        if (noServices) Text(t.gglNoService, style: muted),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (changed)
              FilledButton(
                key: const ValueKey('google.connect'),
                onPressed: noServices
                    ? null
                    : () {
                        _saveServer(choice);
                        _say(t.gglServerStarting);
                      },
                child: Text(server == null ? t.gglConnect : t.gglUpdate),
              ),
            if (server != null && !changed && step != GoogleStep.ready)
              FilledButton.icon(
                key: const ValueKey('google.signin'),
                onPressed: _signIn,
                icon: const Icon(AppIcons.externalLink, size: 15),
                label: Text(t.gglSignIn),
              ),
            if (step == GoogleStep.ready)
              OutlinedButton(
                key: const ValueKey('google.signout'),
                onPressed: _signOut,
                child: Text(t.gglSignOut),
              ),
          ],
        ),
        if (step == GoogleStep.ready) ...[
          const SizedBox(height: 8),
          Text(
            t.gglSignedIn,
            key: const ValueKey('google.ready'),
            style: muted,
          ),
        ],
      ],
    ];
  }

  Widget _serverLine(McpServerConfig server, TextStyle muted) {
    final t = context.l10n;
    final state = mcpServerState(server, ref.watch(mcpConnectionProvider));
    final (text, color) = switch (state.health) {
      McpHealth.disabled => (t.gglSrvOff, Colors.white.withValues(alpha: 0.5)),
      McpHealth.connecting => (t.gglSrvStarting, HudTheme.amber),
      McpHealth.failed => (t.gglSrvFailed(state.reason ?? ''), HudTheme.danger),
      _ => (t.gglSrvOn(state.total), HudTheme.ok),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        key: const ValueKey('google.server.state'),
        style: TextStyle(color: color, fontSize: 12.5, height: 1.4),
      ),
    );
  }
}

/// The card is written in the page's night colours (white text, coral
/// buttons). With the system in the light theme the page behind turns
/// violet: there the card brings its own dark panel, so it reads the same.
class _NightPanel extends StatelessWidget {
  const _NightPanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final night = AppTheme.darkTheme;
    return Theme(
      data: night.copyWith(
        // The label on a selected chip (violet) is white, not black.
        colorScheme: night.colorScheme.copyWith(
          onSecondaryContainer: Colors.white,
          onSecondary: Colors.white,
        ),
      ),
      child: Material(
        key: const ValueKey('google.panel'),
        type: light ? MaterialType.canvas : MaterialType.transparency,
        color: light ? AppColors.gradientDarkStart : null,
        borderRadius: light ? BorderRadius.circular(20) : null,
        child: Padding(
          padding: light ? const EdgeInsets.all(20) : EdgeInsets.zero,
          child: child,
        ),
      ),
    );
  }
}
