import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/google/google_health.dart';
import '../../../core/google/google_workspace.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/install/system_install_banner.dart';
import '../../../core/widgets/logo_tile.dart';
import '../../ai_assistant/mcp/mcp_providers.dart' show mcpConnectionProvider;
import '../../ai_assistant/mcp/mcp_registry.dart';
import '../../ai_assistant/mcp/mcp_server_config.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/mcp_servers_controller.dart';
import '../github_app_login.dart' show githubOpenUrlProvider;
import 'google_parts.dart';
import 'google_providers.dart';
import 'google_services_section.dart';
import 'google_setup.dart';

export 'google_providers.dart'
    show GoogleStep, googleHomeProvider, googleStepProvider;

/// Where a sign-in started from the card is.
enum _Going { no, starting, inBrowser, unseen }

/// «Google» in Connessioni: the account, the suite for the chat agent
/// (workspace-mcp with the person's own OAuth client, see
/// `lib/core/google/google_workspace.dart`) and Google's own online servers.
///
/// One thing to do at a time: the way in ([GoogleSetup]) until there is a
/// client, then the sign-in, then the account with its services. What does
/// not work comes first, with the button that fixes it.
///
/// Design: docs/superpowers/specs/2026-12-26-google-section-redesign-design.md
class GoogleCard extends ConsumerStatefulWidget {
  const GoogleCard({super.key});

  @override
  ConsumerState<GoogleCard> createState() => _GoogleCardState();
}

class _GoogleCardState extends ConsumerState<GoogleCard> {
  GoogleWorkspaceChoice? _choice;
  bool _editClient = false;
  bool _advanced = false;
  _Going _going = _Going.no;
  Uri? _signInUrl;
  String? _error;
  Timer? _waitSignIn;

  /// Raised when a sign-in starts or is given up: an answer that comes back
  /// for an older one is dropped.
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    // Signed in: ask Google whether it still holds, at most every ten
    // minutes. A file on disk does not know that the access has ended.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(googleStepProvider) == GoogleStep.ready) {
        _check(force: false);
      }
    });
  }

  @override
  void dispose() {
    _waitSignIn?.cancel();
    super.dispose();
  }

  GoogleStore get _store => GoogleStore(ref.read(googleHomeProvider));

  McpServerConfig? get _server => ref
      .read(extendedSettingsProvider)
      .mcpServers
      .where((s) => s.name == kGoogleMcpServerName)
      .firstOrNull;

  GoogleWorkspaceChoice get _saved => switch (_server) {
    final s? => GoogleWorkspaceChoice.fromServer(s),
    null => const GoogleWorkspaceChoice(),
  };

  void _open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));

  void _check({bool force = true}) => unawaited(
    ref
        .read(googleHealthProvider.notifier)
        .check(_saved.services, force: force),
  );

  void _clientSaved() {
    setState(() {
      _editClient = false;
      _error = null;
    });
    // Un server già salvato prende il nuovo account.
    if (_server != null) _saveServer(_saved);
    ref.read(googleHealthProvider.notifier).forget();
    ref.invalidate(googleStepProvider);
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
    } else if (!previous.sameProcess(server)) {
      editor.replace(kGoogleMcpServerName, server);
    }
    ref.invalidate(googleStepProvider);
  }

  void _fail(String why) => setState(() {
    _going = _Going.no;
    _error = why;
  });

  /// One press: the server with the chosen services if it is not there yet,
  /// then Google's page in the browser, then the wait for its answer.
  Future<void> _signIn() async {
    final t = context.l10n;
    final account = _store.readAccount();
    if (account == null) return setState(() => _editClient = true);
    final attempt = ++_attempt;
    _waitSignIn?.cancel();
    setState(() {
      _going = _Going.starting;
      _signInUrl = null;
      _error = null;
    });
    _saveServer(_choice ?? _saved);
    setState(() => _choice = null);
    bool stale() => !mounted || attempt != _attempt;

    final McpRegistry registry;
    try {
      registry = await ref.read(mcpConnectionProvider.future);
    } catch (e) {
      if (!stale()) _fail('$e');
      return;
    }
    if (stale()) return;
    if (_server?.enabled == false) return _fail(t.gglSrvOff);
    if (registry.failures[kGoogleMcpServerName] case final why?) {
      return _fail(why);
    }
    final before = _store.readRefreshToken();
    final result = await registry.call(
      '$kMcpToolPrefix${kGoogleMcpServerName}__start_google_auth',
      jsonEncode({
        'service_name': 'Google Workspace',
        'user_google_email': account,
      }),
    );
    if (stale()) return;
    if (!result.ok) return _fail(result.output);
    setState(() {
      _going = _Going.inBrowser;
      _signInUrl = googleSignInUrlIn(result.output);
    });
    // Il ritorno da Google scrive i token: si guarda la cartella ogni 3 s,
    // per tre minuti al più. Rifacendo l'accesso il file c'è già: conta un
    // token diverso da quello di prima.
    var left = 60;
    _waitSignIn = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (stale()) return timer.cancel();
      final now = _store.readRefreshToken();
      if (before == null ? _store.signedIn : now != null && now != before) {
        timer.cancel();
        setState(() => _going = _Going.no);
        ref.read(googleHealthProvider.notifier).forget();
        ref.invalidate(googleStepProvider);
        _check();
      } else if (--left <= 0) {
        timer.cancel();
        setState(() => _going = _Going.unseen);
      }
    });
  }

  void _stopWaiting() {
    _attempt++;
    _waitSignIn?.cancel();
    setState(() => _going = _Going.no);
  }

  void _signOut() {
    _stopWaiting();
    _store.signOut();
    ref.read(googleHealthProvider.notifier).forget();
    ref.invalidate(googleStepProvider);
  }

  void _apply(GoogleWorkspaceChoice choice) {
    _saveServer(choice);
    setState(() => _choice = null);
    ref.read(googleHealthProvider.notifier).forget();
    _check();
  }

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
    final saved = server == null
        ? const GoogleWorkspaceChoice()
        : GoogleWorkspaceChoice.fromServer(server);
    final choice = _choice ?? saved;
    final health = ref.watch(googleHealthProvider);
    final setup = step == GoogleStep.noClient || _editClient;
    return GoogleNight(
      child: Column(
        key: const ValueKey('google.card'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(step, health),
          const SizedBox(height: 16),
          if (setup)
            GoogleSetup(
              services: choice.services,
              startAtFile: _editClient,
              onSaved: _clientSaved,
              onCancel: _editClient
                  ? () => setState(() => _editClient = false)
                  : null,
            )
          else ...[
            ..._notices(step, server, health.health),
            if (step == GoogleStep.signIn) ...[
              _signInPanel(choice),
              const SizedBox(height: 16),
            ],
            _suite(step, server, saved, choice, health.health),
          ],
          const SizedBox(height: 16),
          GooglePanel(
            title: t.gglMoreTitle,
            subtitle: t.gglMoreIntro,
            child: GoogleServicesSection(
              hasClient: step != GoogleStep.noClient,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            t.gglLegal,
            key: const ValueKey('google.legal'),
            style: googleMuted(11.5),
          ),
        ],
      ),
    );
  }

  String _time(DateTime at) => MaterialLocalizations.of(
    context,
  ).formatTimeOfDay(TimeOfDay.fromDateTime(at), alwaysUse24HourFormat: true);

  String _day(DateTime at) =>
      '${MaterialLocalizations.of(context).formatMediumDate(at)}, ${_time(at)}';

  // ── L'account ──────────────────────────────────────────────────────────

  Widget _header(GoogleStep step, GoogleHealthState state) {
    final t = context.l10n;
    final health = state.health;
    final account = step == GoogleStep.noClient ? null : _store.readAccount();
    final (label, color) = googleStatus(t, step, health);
    final line = switch (step) {
      GoogleStep.ready when state.busy => t.gglChecking,
      GoogleStep.ready when health?.access == GoogleAccess.offline =>
        t.gglCheckOffline,
      GoogleStep.ready when health != null => t.gglCheckedAt(
        _time(health.checkedAt),
      ),
      GoogleStep.ready => t.gglHeadReady,
      _ => t.gglHeadIntro,
    };
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          account ?? t.gglHeadTitle,
          key: const ValueKey('google.head'),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 2),
        Text(line, style: googleMuted()),
      ],
    );
    final trailing = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        GooglePill(
          key: const ValueKey('google.pill'),
          label: label,
          color: color,
        ),
        if (step == GoogleStep.ready)
          IconButton(
            key: const ValueKey('google.check'),
            tooltip: t.gglCheckNow,
            onPressed: state.busy ? null : _check,
            icon: state.busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(AppIcons.refresh, size: 18, color: Colors.white),
          ),
        if (step != GoogleStep.noClient && !_editClient) _menu(step),
      ],
    );
    final mark = LogoTile(
      asset: ServiceLogo.google.asset,
      label: ServiceLogo.google.label,
      size: 48,
      radius: BorderRadius.circular(13),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 560;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                mark,
                const SizedBox(width: 14),
                Expanded(child: words),
                if (wide) ...[const SizedBox(width: 12), trailing],
              ],
            ),
            if (!wide) ...[const SizedBox(height: 10), trailing],
          ],
        );
      },
    );
  }

  Widget _menu(GoogleStep step) {
    final t = context.l10n;
    return PopupMenuButton<void Function()>(
      key: const ValueKey('google.menu'),
      tooltip: t.gglMenu,
      icon: const Icon(AppIcons.moreVert, size: 18, color: Colors.white),
      onSelected: (go) => go(),
      itemBuilder: (_) => [
        PopupMenuItem(
          key: const ValueKey('google.client.change'),
          value: () => setState(() => _editClient = true),
          child: Text(t.gglChangeClient),
        ),
        PopupMenuItem(
          value: () => _open(googleEnableApisUrl(_saved.services)),
          child: Text(t.gglOpenApis),
        ),
        if (step == GoogleStep.ready)
          PopupMenuItem(
            key: const ValueKey('google.signout'),
            value: _signOut,
            child: Text(t.gglSignOut),
          ),
      ],
    );
  }

  // ── Cosa non va ────────────────────────────────────────────────────────

  List<Widget> _notices(
    GoogleStep step,
    McpServerConfig? server,
    GoogleHealth? health,
  ) {
    final t = context.l10n;
    final found = <Widget>[];
    if (!ref.watch(googleUvReadyProvider)) {
      found.add(
        SystemInstallBanner(
          key: const ValueKey('google.uv'),
          id: 'uv',
          name: 'uv',
          message: t.gglNoUv,
          onInstalled: () {
            ref.invalidate(googleUvReadyProvider);
            ref.invalidate(mcpConnectionProvider);
          },
        ),
      );
    } else if (server != null && _going == _Going.no) {
      final state = mcpServerState(server, ref.watch(mcpConnectionProvider));
      if (state.health == McpHealth.failed && _error == null) {
        found.add(
          GoogleNotice(
            key: const ValueKey('google.server.state'),
            tone: HudTheme.danger,
            title: t.gglSrvFailedTitle,
            body: state.reason,
            actions: [
              OutlinedButton(
                onPressed: () => ref.invalidate(mcpConnectionProvider),
                style: googleQuietButton,
                child: Text(t.gglRetry),
              ),
            ],
          ),
        );
      } else if (state.health == McpHealth.disabled) {
        found.add(
          GoogleNotice(
            key: const ValueKey('google.server.state'),
            tone: HudTheme.amber,
            title: t.gglSrvOff,
          ),
        );
      }
    }
    if (_error case final e?) {
      found.add(
        GoogleNotice(
          key: const ValueKey('google.note'),
          tone: HudTheme.danger,
          title: t.gglSignInFailed,
          body: e,
        ),
      );
    }
    if (_goingNotice() case final going?) found.add(going);
    if (step == GoogleStep.ready && _going == _Going.no) {
      found.addAll(_healthNotices(health));
    }
    return [
      for (final n in found) ...[n, const SizedBox(height: 12)],
    ];
  }

  Widget? _goingNotice() {
    final t = context.l10n;
    final open = _signInUrl;
    return switch (_going) {
      _Going.no => null,
      _Going.starting => GoogleNotice(
        key: const ValueKey('google.going'),
        tone: HudTheme.violetSoft,
        busy: true,
        title: t.gglSignInWait,
        body: t.gglServerStarting,
      ),
      _Going.inBrowser => GoogleNotice(
        key: const ValueKey('google.going'),
        tone: HudTheme.violetSoft,
        busy: true,
        title: t.gglSignInSent,
        body: t.gglUnverified,
        actions: [
          if (open != null)
            OutlinedButton(
              key: const ValueKey('google.reopen'),
              onPressed: () => _open(open),
              style: googleQuietButton,
              child: Text(t.gglReopen),
            ),
          TextButton(
            key: const ValueKey('google.stop'),
            onPressed: _stopWaiting,
            child: Text(
              t.gglCancel,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
      _Going.unseen => GoogleNotice(
        key: const ValueKey('google.unseen'),
        tone: HudTheme.amber,
        title: t.gglUnseen,
        body: t.gglUnseenHow,
        actions: [
          GoogleSignInButton(
            label: t.gglSignIn,
            onPressed: () => unawaited(_signIn()),
          ),
        ],
      ),
    };
  }

  List<Widget> _healthNotices(GoogleHealth? health) {
    final t = context.l10n;
    if (health == null) return const [];
    final again = GoogleSignInButton(
      key: const ValueKey('google.again'),
      label: t.gglSignIn,
      onPressed: () => unawaited(_signIn()),
    );
    String names(List<GoogleService> l) => l.map((s) => s.label).join(', ');
    final soon =
        health.endsAt != null &&
        health.endsAt!.difference(DateTime.now()) < const Duration(days: 2);
    return [
      if (health.access == GoogleAccess.expired)
        GoogleNotice(
          key: const ValueKey('google.expired'),
          tone: HudTheme.amber,
          title: t.gglExpired,
          body: t.gglExpiredHow,
          actions: [again],
        )
      else if (health.access == GoogleAccess.clientRejected)
        GoogleNotice(
          key: const ValueKey('google.rejected'),
          tone: HudTheme.danger,
          title: t.gglRejected,
          body: t.gglRejectedHow,
          actions: [
            OutlinedButton(
              onPressed: () => setState(() => _editClient = true),
              style: googleQuietButton,
              child: Text(t.gglChangeClient),
            ),
          ],
        )
      else if (soon)
        GoogleNotice(
          key: const ValueKey('google.soon'),
          tone: HudTheme.amber,
          title: t.gglEndsSoon(_day(health.endsAt!.toLocal())),
          body: t.gglExpiredHow,
          actions: [again],
        ),
      if (health.apiOff.isNotEmpty)
        GoogleNotice(
          key: const ValueKey('google.apioff'),
          tone: HudTheme.amber,
          title: t.gglApiOff(names(health.apiOff)),
          body: t.gglApiOffHow,
          actions: [
            OutlinedButton.icon(
              key: const ValueKey('google.apioff.open'),
              onPressed: () => _open(googleEnableApisUrl(health.apiOff)),
              style: googleQuietButton,
              icon: const Icon(AppIcons.externalLink, size: 14),
              label: Text(t.gglOpenApis),
            ),
          ],
        ),
      if (health.noPermission.isNotEmpty)
        GoogleNotice(
          key: const ValueKey('google.nopermission'),
          tone: HudTheme.amber,
          title: t.gglNoPermission(names(health.noPermission)),
          body: t.gglNoPermissionHow,
          actions: [again],
        ),
    ];
  }

  // ── L'accesso ──────────────────────────────────────────────────────────

  Widget _signInPanel(GoogleWorkspaceChoice choice) {
    final t = context.l10n;
    final none = choice.services.isEmpty;
    return GooglePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GoogleSteps(
            current: 2,
            onOpen: (_) => setState(() => _editClient = true),
          ),
          const SizedBox(height: 22),
          Text(t.gglSignInTitle, style: googleTitleStyle),
          const SizedBox(height: 3),
          Text(t.gglSignInWhy, style: googleMuted()),
          const SizedBox(height: 14),
          GoogleSignInButton(
            key: const ValueKey('google.signin'),
            label: t.gglSignIn,
            onPressed: none || _going == _Going.starting
                ? null
                : () => unawaited(_signIn()),
          ),
        ],
      ),
    );
  }

  // ── I servizi della suite ──────────────────────────────────────────────

  Widget _suite(
    GoogleStep step,
    McpServerConfig? server,
    GoogleWorkspaceChoice saved,
    GoogleWorkspaceChoice choice,
    GoogleHealth? health,
  ) {
    final t = context.l10n;
    final changed =
        server != null &&
        !server.sameProcess(
          googleWorkspaceServer(
            ref.read(googleHomeProvider),
            choice,
            previous: server,
          ),
        );
    final none = choice.services.isEmpty;
    // Un servizio in più, o la scrittura riaccesa, vuole un permesso nuovo.
    final wider =
        choice.services.difference(saved.services).isNotEmpty ||
        (saved.readOnly && !choice.readOnly);
    void set(GoogleWorkspaceChoice c) => setState(() => _choice = c);
    return GooglePanel(
      title: t.gglSuiteTitle,
      subtitle: t.gglSuiteSub,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GoogleTileGrid(
            children: [
              for (final s in GoogleService.values)
                _tile(s, choice, health, set),
            ],
          ),
          if (none) ...[
            const SizedBox(height: 10),
            Text(t.gglNoService, style: googleMuted()),
          ],
          const SizedBox(height: 6),
          TextButton.icon(
            key: const ValueKey('google.advanced'),
            onPressed: () => setState(() => _advanced = !_advanced),
            icon: Icon(
              _advanced ? AppIcons.chevronUp : AppIcons.chevronDown,
              size: 16,
              color: Colors.white,
            ),
            label: Text(
              t.gglAdvanced,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
          if (_advanced) ..._options(choice, set),
          if (step == GoogleStep.ready && changed) ...[
            const SizedBox(height: 12),
            GoogleNotice(
              key: const ValueKey('google.changed'),
              tone: HudTheme.violetSoft,
              title: t.gglChanged,
              body: wider ? t.gglChangedWider : t.gglChangedSame,
              actions: [
                if (wider)
                  GoogleSignInButton(
                    key: const ValueKey('google.apply'),
                    label: t.gglSignIn,
                    onPressed: none ? null : () => unawaited(_signIn()),
                  )
                else
                  FilledButton(
                    key: const ValueKey('google.apply'),
                    onPressed: none ? null : () => _apply(choice),
                    child: Text(t.gglApply),
                  ),
                TextButton(
                  key: const ValueKey('google.undo'),
                  onPressed: () => setState(() => _choice = null),
                  child: Text(
                    t.gglCancel,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _tile(
    GoogleService s,
    GoogleWorkspaceChoice choice,
    GoogleHealth? health,
    ValueChanged<GoogleWorkspaceChoice> set,
  ) {
    final t = context.l10n;
    final on = choice.services.contains(s);
    final (state, color) = switch (on ? health?.services[s] : null) {
      GoogleServiceHealth.ok => (t.gglTileOk, HudTheme.ok),
      GoogleServiceHealth.apiOff => (t.gglTileApiOff, HudTheme.amber),
      GoogleServiceHealth.noPermission => (
        t.gglTileNoPermission,
        HudTheme.amber,
      ),
      GoogleServiceHealth.unknown || null => (null, null),
    };
    return GoogleServiceTile(
      key: ValueKey('google.service.${s.cli}'),
      service: s,
      on: on,
      state: state,
      stateColor: color,
      onTap: () => set(
        choice.copyWith(
          services: on
              ? ({...choice.services}..remove(s))
              : {...choice.services, s},
        ),
      ),
    );
  }

  List<Widget> _options(
    GoogleWorkspaceChoice choice,
    ValueChanged<GoogleWorkspaceChoice> set,
  ) {
    final t = context.l10n;
    return [
      SwitchListTile(
        key: const ValueKey('google.readonly'),
        contentPadding: EdgeInsets.zero,
        dense: true,
        value: choice.readOnly,
        onChanged: (on) => set(choice.copyWith(readOnly: on)),
        title: Text(
          t.gglReadOnly,
          style: const TextStyle(color: Colors.white, fontSize: 13.5),
        ),
        subtitle: Text(t.gglReadOnlySub, style: googleMuted()),
      ),
      const SizedBox(height: 8),
      Text(
        t.gglTierTitle,
        style: const TextStyle(color: Colors.white, fontSize: 13.5),
      ),
      const SizedBox(height: 2),
      Text(t.gglTierSub, style: googleMuted()),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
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
    ];
  }
}

/// Google's sign-in page in what the server answered, to open it again when
/// the browser did not: only an https address of accounts.google.com.
Uri? googleSignInUrlIn(String text) {
  final found = RegExp(
    r'https://accounts\.google\.com/[^\s"<>)\]]+',
  ).firstMatch(text);
  final url = found == null ? null : Uri.tryParse(found[0]!);
  return url?.host == 'accounts.google.com' ? url : null;
}
