import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/theme/app_icons.dart';
import '../../../../ai_assistant/mcp/mcp_server_config.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/mcp_servers_controller.dart';
import '../../settings_card.dart';
import '../../settings_switch_row.dart';
import '../../settings_text.dart';
import '../../settings_warning.dart';
import '../../status_pill.dart';
import 'mcp_server_avatar.dart';
import 'mcp_server_brand.dart';

/// The status pill of a server: the words and tone of [McpServerState].
///
/// Un tono e non un colore: un server MCP acceso si legge come il motore e
/// il binario, con la [StatusPill] di tutte le impostazioni.
({String label, StatusTone tone}) mcpPillOf(
  McpServerState state,
  AppLocalizations t,
) => switch (state.health) {
  McpHealth.disabled => (label: t.mcpDisabled, tone: StatusTone.idle),
  McpHealth.connecting => (label: t.mcpConnecting, tone: StatusTone.busy),
  McpHealth.failed => (label: t.mcpUnavailable, tone: StatusTone.error),
  McpHealth.connected => (
    label: t.mcpToolCount(state.shown),
    tone: StatusTone.ok,
  ),
  // Il plurale segue il totale, «1 di 161 strumenti».
  McpHealth.allowed => (
    label: t.mcpShownOf('${state.shown}', state.total),
    tone: StatusTone.ok,
  ),
  // Ambra e non il verde di un server sano: l'agente non riceve niente.
  // La pillola resta corta, il perché va sotto: una pillola non va a capo.
  McpHealth.noneAllowed => (label: t.mcpNoneAllowed, tone: StatusTone.warning),
};

/// The colour of a [StatusTone], for the dot on a server's icon.
Color mcpToneColor(StatusTone tone) => switch (tone) {
  StatusTone.ok => HudTheme.ok,
  StatusTone.idle => Colors.white38,
  StatusTone.busy || StatusTone.warning => HudTheme.amber,
  StatusTone.error => HudTheme.danger,
};

/// The tools a connected server offers, each with whether its allowlist
/// shows it; null when the server is not connected.
typedef McpToolList = List<({String name, String description, bool shown})>;

/// One configured server as a card: who it is, how it stands, the three
/// decisions about it (on, trusted, on demand) as named switches, and the
/// actions. «Dettagli» opens the rest: the tools to tick, timeout, the
/// environment's names (never the values) and the note for the model.
class McpServerCard extends StatefulWidget {
  const McpServerCard({
    super.key,
    required this.server,
    required this.state,
    required this.tools,
    required this.onChanged,
    required this.onEdit,
    required this.onDelete,
    required this.onRetry,
    this.login,
  });

  final McpServerConfig server;
  final McpServerState state;

  /// The tools of the server, read when the details open; null while it is
  /// not connected.
  final ValueGetter<McpToolList?> tools;

  /// The server with one decision changed: switch, trust, on demand or
  /// allowlist. Every other field travels unchanged.
  final ValueChanged<McpServerConfig> onChanged;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onRetry;

  /// For a remote server: whether it is logged in, and the actions. Null for
  /// a local one.
  final McpLoginState? login;

  @override
  State<McpServerCard> createState() => _McpServerCardState();
}

class _McpServerCardState extends State<McpServerCard> {
  bool _open = false;

  McpServerConfig get _s => widget.server;

  /// The same server with [allowed] as allowlist; null = every tool. A new
  /// config because `copyWith` cannot clear a field.
  McpServerConfig _withAllowlist(List<String>? allowed) => McpServerConfig(
    name: _s.name,
    command: _s.command,
    url: _s.url,
    headers: _s.headers,
    args: _s.args,
    env: _s.env,
    enabled: _s.enabled,
    trusted: _s.trusted,
    allowedTools: allowed,
    timeoutSeconds: _s.timeoutSeconds,
    hint: _s.hint,
    onDemand: _s.onDemand,
  );

  String get _commandLine => _s.url ?? [_s.command, ..._s.args].join(' ');

  Future<void> _copyCommand() async {
    final t = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: _commandLine));
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t.mcpCopied)));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final state = widget.state;
    final pill = mcpPillOf(state, t);
    const rowPadding = EdgeInsets.fromLTRB(4, 10, 0, 10);
    return SettingsCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(pill),
          if (state.health == McpHealth.failed && state.reason != null)
            _Problem(reason: state.reason!, onRetry: widget.onRetry),
          if (widget.login case final login?)
            _LoginRow(login: login, failed: state.health == McpHealth.failed),
          if (state.health == McpHealth.noneAllowed)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: SettingsWarning(t.mcpNoneAllowedWhy),
            ),
          const SizedBox(height: 6),
          SettingsSwitchRow(
            icon: AppIcons.power,
            title: t.mcpActiveTitle,
            semanticsLabel: t.mcpEnable(_s.name),
            subtitle: t.mcpActiveSub,
            value: _s.enabled,
            padding: rowPadding,
            onChanged: (v) => widget.onChanged(_s.copyWith(enabled: v)),
          ),
          // La fiducia è un'altra decisione da «è acceso»: un server
          // collegato e non fidato chiede ancora prima di agire.
          SettingsSwitchRow(
            icon: _s.trusted ? AppIcons.shieldCheck : AppIcons.shieldAlert,
            title: t.mcpTrustTitle,
            semanticsLabel: t.mcpTrustLabel(_s.name),
            subtitle: _s.trusted ? t.mcpTrusted : t.mcpUntrusted,
            value: _s.trusted,
            padding: rowPadding,
            onChanged: (v) => widget.onChanged(_s.copyWith(trusted: v)),
          ),
          // Cosa il modello vede subito, non cosa il server può fare: lo
          // decide ancora la fiducia (spec 2026-11-03, «Fase 2»).
          SettingsSwitchRow(
            icon: AppIcons.search,
            title: t.mcpOnDemandTitle,
            semanticsLabel: t.mcpOnDemandLabel(_s.name),
            subtitle: _s.onDemand ? t.mcpOnDemand : t.mcpAlwaysVisible,
            value: _s.onDemand,
            padding: rowPadding,
            onChanged: (v) => widget.onChanged(_s.copyWith(onDemand: v)),
          ),
          Divider(height: 12, color: Colors.white.withValues(alpha: 0.08)),
          _actions(t),
          if (_open) _details(t),
        ],
      ),
    );
  }

  Widget _header(({String label, StatusTone tone}) pill) {
    final brand = mcpBrandOfConfig(_s);
    // Il nome del programma davanti al comando, quando è diverso dal nome
    // del server: «browser» dice poco, «Playwright · npx …» tutto.
    final showLabel =
        brand.known && brand.label.toLowerCase() != _s.name.toLowerCase();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        McpServerAvatar(
          key: ValueKey('mcp.avatar.${_s.name}'),
          brand: brand,
          size: 42,
          status: mcpToneColor(pill.tone),
          dimmed: !_s.enabled,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  _s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text.rich(
                TextSpan(
                  children: [
                    if (showLabel)
                      TextSpan(
                        text: '${brand.label}  ',
                        style: TextStyle(
                          color: Color.lerp(brand.tint, Colors.white, 0.35),
                          fontWeight: FontWeight.w600,
                          fontFamily: DefaultTextStyle.of(
                            context,
                          ).style.fontFamily,
                        ),
                      ),
                    TextSpan(text: _commandLine),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        StatusPill(label: pill.label, tone: pill.tone),
      ],
    );
  }

  Widget _actions(AppLocalizations t) {
    final dim = Colors.white.withValues(alpha: 0.7);
    return Row(
      children: [
        TextButton.icon(
          key: ValueKey('mcp.details.${_s.name}'),
          onPressed: () => setState(() => _open = !_open),
          icon: Icon(
            _open ? AppIcons.chevronUp : AppIcons.chevronDown,
            size: 16,
          ),
          label: Text(_open ? t.mcpHideDetails : t.mcpDetails),
          style: TextButton.styleFrom(
            foregroundColor: Colors.white.withValues(alpha: 0.85),
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
        ),
        const Spacer(),
        IconButton(
          tooltip: t.mcpCopyCommand,
          onPressed: _copyCommand,
          icon: Icon(AppIcons.copy, size: 16),
          color: dim,
        ),
        IconButton(
          tooltip: t.mcpEdit(_s.name),
          onPressed: widget.onEdit,
          icon: Icon(AppIcons.edit, size: 16),
          color: dim,
        ),
        IconButton(
          tooltip: t.mcpRemove(_s.name),
          onPressed: widget.onDelete,
          icon: Icon(AppIcons.delete, size: 16),
          color: dim,
        ),
      ],
    );
  }

  Widget _details(AppLocalizations t) {
    final s = _s;
    final timeout = s.timeoutSeconds;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Fact(
            icon: AppIcons.timer,
            label: t.mcpTimeoutShort,
            value: timeout == null
                ? t.mcpTimeoutDefault(McpServerConfig.defaultTimeoutSeconds)
                : t.mcpSeconds(timeout),
          ),
          if (s.isRemote)
            _Fact(
              icon: AppIcons.shieldCheck,
              label: t.mcpHeadersTitle,
              value: s.headers.isEmpty
                  ? t.mcpEnvNone
                  : s.headers.keys.join(' · '),
              mono: s.headers.isNotEmpty,
            ),
          // I nomi, mai i valori: lì stanno le chiavi API.
          if (!s.isRemote)
            _Fact(
              icon: AppIcons.key,
              label: t.mcpEnvTitle,
              value: s.env.isEmpty ? t.mcpEnvNone : s.env.keys.join(' · '),
              mono: s.env.isNotEmpty,
            ),
          _Fact(
            icon: AppIcons.stickyNote,
            label: t.mcpHint,
            value: s.hint ?? t.mcpHintNone,
          ),
          const SizedBox(height: 10),
          _ToolsPicker(
            tools: widget.tools(),
            allowed: s.allowedTools,
            onAllowlist: (list) => widget.onChanged(_withAllowlist(list)),
          ),
        ],
      ),
    );
  }
}

/// Why a server is unavailable, with «Riprova»: the reason is the whole
/// point of showing it — a silently missing integration is the hard bug to
/// diagnose.
class _Problem extends StatelessWidget {
  const _Problem({required this.reason, required this.onRetry});

  final String reason;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: HudTheme.danger.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudTheme.danger.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              AppIcons.error,
              size: 16,
              color: SettingsText.errorColor,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              reason,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              // Il rosso che si legge: il motivo è la cosa da leggere.
              style: TextStyle(
                color: SettingsText.errorColor,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: onRetry,
            icon: Icon(AppIcons.refresh, size: 14),
            label: Text(t.mcpRetry),
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({
    required this.icon,
    required this.label,
    required this.value,
    this.mono = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: Colors.white60),
        const SizedBox(width: 10),
        SizedBox(
          width: 180,
          child: Text(label, style: SettingsText.fieldLabel),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.9),
              fontSize: 12.5,
              fontFamily: mono ? 'monospace' : null,
            ),
          ),
        ),
      ],
    ),
  );
}

/// The tools of the server, to tick: «Tutti» keeps no allowlist (every
/// tool, new ones included); off, only the ticked ones reach the model.
///
/// Prima l'allowlist si scriveva a mano nel file delle impostazioni, coi
/// nomi presi dal README: un nome sbagliato non dava nessun errore, solo
/// «Nessuno strumento ammesso».
class _ToolsPicker extends StatelessWidget {
  const _ToolsPicker({
    required this.tools,
    required this.allowed,
    required this.onAllowlist,
  });

  final McpToolList? tools;
  final List<String>? allowed;
  final ValueChanged<List<String>?> onAllowlist;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final tools = this.tools;
    final allowed = this.allowed;
    final title = Row(
      children: [
        Icon(AppIcons.listChecks, size: 15, color: Colors.white60),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            tools == null
                ? t.mcpToolsTitle
                : t.mcpToolsTitleCount(tools.length),
            style: SettingsText.fieldLabel.copyWith(
              color: Colors.white.withValues(alpha: 0.9),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
    if (tools == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          const SizedBox(height: 6),
          Text(t.mcpToolsWaiting, style: SettingsText.helper),
          if (allowed != null) ...[
            const SizedBox(height: 6),
            Text(
              allowed.isEmpty ? t.mcpNoneAllowed : allowed.join(' · '),
              style: SettingsText.helper.copyWith(fontFamily: 'monospace'),
            ),
          ],
        ],
      );
    }
    final all = allowed == null;
    final names = {for (final tool in tools) tool.name};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        SettingsSwitchRow(
          title: t.mcpToolsAll,
          subtitle: all ? t.mcpToolsAllSub : t.mcpToolsSomeSub,
          value: all,
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 6),
          // Spento: l'allowlist parte con tutti quelli che il modello vede
          // ora, così niente sparisce al clic; si tolgono poi a uno a uno.
          onChanged: (v) => onAllowlist(
            v
                ? null
                : [
                    for (final tool in tools)
                      if (tool.shown) tool.name,
                  ],
          ),
        ),
        if (!all) ...[
          Row(
            children: [
              TextButton(
                onPressed: () => onAllowlist(names.toList()),
                child: Text(t.mcpToolsSelectAll),
              ),
              TextButton(
                onPressed: () => onAllowlist(const []),
                child: Text(t.mcpToolsSelectNone),
              ),
            ],
          ),
          for (final tool in tools)
            CheckboxListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: allowed.contains(tool.name),
              onChanged: (v) => onAllowlist([
                // Nell'ordine del server, così il file resta leggibile.
                for (final other in tools)
                  if (other.name == tool.name
                      ? v == true
                      : allowed.contains(other.name))
                    other.name,
              ]),
              title: Text(
                tool.name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontFamily: 'monospace',
                ),
              ),
              subtitle: tool.description.isEmpty
                  ? null
                  : Text(
                      tool.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: SettingsText.helper.copyWith(fontSize: 11.5),
                    ),
            ),
          // Nomi dell'allowlist che il server non offre (più): restano nel
          // file finché non si tolgono, e qui si vedono.
          for (final ghost in allowed.where((n) => !names.contains(n)))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SettingsWarning(t.mcpToolsGhost(ghost)),
            ),
        ],
      ],
    );
  }
}

/// The login of a remote server, as its card shows it.
class McpLoginState {
  const McpLoginState({
    required this.loggedIn,
    required this.busy,
    required this.onLogin,
    required this.onLogout,
    this.error,
  });

  final bool loggedIn;

  /// A login in progress: the browser is open on the server's page.
  final bool busy;
  final VoidCallback onLogin;
  final VoidCallback onLogout;

  /// Why the last login did not go through.
  final String? error;
}

/// «Accedi» / «Esci» of a remote server, under its header.
class _LoginRow extends StatelessWidget {
  const _LoginRow({required this.login, required this.failed});

  final McpLoginState login;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final color = login.loggedIn ? HudTheme.ok : HudTheme.violetSoft;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Icon(
            login.loggedIn ? AppIcons.shieldCheck : AppIcons.key,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              login.error ??
                  (login.busy
                      ? t.mcpLoginBusy
                      : login.loggedIn
                      ? t.mcpLoggedIn
                      : t.mcpLoginHint),
              style: TextStyle(
                color: login.error != null
                    ? SettingsText.errorColor
                    : Colors.white.withValues(alpha: 0.85),
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (login.busy)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else if (login.loggedIn)
            TextButton.icon(
              onPressed: login.onLogout,
              icon: Icon(AppIcons.unlink, size: 14),
              label: Text(t.mcpLogout),
              style: TextButton.styleFrom(foregroundColor: Colors.white70),
            )
          else
            FilledButton.icon(
              key: const ValueKey('mcp.login'),
              onPressed: login.onLogin,
              icon: Icon(AppIcons.key, size: 14),
              label: Text(t.mcpLogin),
            ),
        ],
      ),
    );
  }
}
