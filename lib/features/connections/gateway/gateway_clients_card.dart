import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/gateway/gateway_client.dart';
import '../../../core/gateway/gateway_process.dart';
import '../../../core/gateway/gateway_token_file.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/glassmorphism.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../connections_screen.dart' show CommandBox;
import 'gateway_bridge_command.dart';
import 'gateway_providers.dart';
import '../../../core/services/trusted_tools.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/widgets/service_mark.dart';

export 'gateway_providers.dart' show gatewayHomeProvider;

/// Dà a un percorso i permessi [mode] (`700` alla cartella, `600` al file);
/// vero quando ci riesce. Iniettabile come in `ChatShareStore`.
final gatewayChmodProvider = Provider<Future<bool> Function(String, String)>(
  (ref) =>
      (path, mode) async =>
          Platform.isWindows || await trustedChmod(path, mode),
);

/// «Chiudi il vecchio gateway»: seam per i test.
final gatewayOrphanCloserProvider = Provider<Future<bool> Function()>(
  (ref) =>
      () => closeOrphanGateway(),
);

/// Riaccende il gateway dopo aver chiuso l'orfano: seam per i test.
final gatewayEnsureRunningProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => ref.read(gatewayProcessProvider).ensureRunning(),
);

/// Il comando appena dato per Claude Code. Non porta nessun segreto (il
/// token sta nel suo file `0600`), ma non deve restare a lungo: `autoDispose`
/// lo toglie quando si lascia la pagina, «Fatto» e «Revoca» lo tolgono prima.
final _pendingCommandProvider = StateProvider.autoDispose<String?>(
  (ref) => null,
);

/// Una riga per la persona sotto i pulsanti: l'esito di un «Aggiungi» o di
/// un «Chiudi». Anche questa sparisce lasciando la pagina.
final _noticeProvider = StateProvider.autoDispose<_Notice?>((ref) => null);

/// L'avviso, una volta, di un collegamento vecchio di Claude Code revocato
/// all'avvio (HTTP col token nel comando, non sicuro).
const kGatewayLegacyNotice =
    'Il collegamento vecchio di Claude Code (HTTP con il token nel comando) è '
    'stato revocato perché non era sicuro. Premi «Aggiungi Claude Code» e '
    'poi, in un terminale, togli la registrazione vecchia: '
    '`claude mcp remove brainiacplus -s local` nella cartella dove l\'avevi '
    'aggiunta, e `claude mcp remove brainiacplus -s user`.';

/// L'avviso, una volta, di un collegamento vecchio di Claude Desktop
/// revocato all'avvio (l'estensione vecchia non controllava di chi è la porta).
const kGatewayDesktopLegacyNotice =
    'Il collegamento di Claude Desktop è stato rinnovato perché l\'estensione '
    'vecchia non era sicura: reinstalla l\'estensione 1.4.1, premi «Aggiungi '
    'Claude Desktop» e riavvia Claude Desktop.';

/// Colore e frase di uno stato del gateway: le leggono la card dei client
/// e la striscia in cima a «Server MCP» in Connessioni. Le frasi sono brevi e in italiano: il
/// testo grezzo di un guasto sta nel log (`~/.brainiac/logs/gateway.log`),
/// non qui.
(Color, String) gatewayStateLine(GatewayState s, AppLocalizations t) =>
    switch (s) {
      GatewayRunning() => (HudTheme.ok, t.gwOn),
      GatewayStarting() => (HudTheme.amber, t.gwStarting),
      GatewayStopped() => (Colors.white.withValues(alpha: 0.45), t.gwOff),
      GatewayCrashed(:final attempt) => (
        HudTheme.amber,
        t.gwCrashed('$attempt'),
      ),
      // La resa è definitiva: rosso. Un'altra versione ha già la sua frase.
      GatewayGivenUp(canRetry: false, :final reason) => (
        HudTheme.danger,
        t.gwGivenUpUpdate(reason),
      ),
      GatewayGivenUp() => (HudTheme.danger, t.gwGivenUp),
      GatewayPortBusy(:final foreignUid?) => (
        HudTheme.danger,
        t.gwPortForeign('$kGatewayPort', '$foreignUid'),
      ),
      GatewayPortBusy() => (HudTheme.amber, t.gwPortBusy('$kGatewayPort')),
      GatewayMissing() => (HudTheme.amber, t.gwMissing),
    };

class _Notice {
  const _Notice(this.text, {this.isError = false});
  final String text;
  final bool isError;
}

/// Un «Aggiungi» è in corso: un secondo tocco prima della fine non ne parte
/// un altro (due token in gara per lo stesso file o per il registro). Non è
/// `autoDispose`: chi finisce dopo aver lasciato la pagina lo riabbassa
/// comunque, senza lasciare i due pulsanti morti.
final _addingProvider = StateProvider<bool>((ref) => false);

const _kClaudeCodeName = 'Claude Code';
const _kClaudeDesktopName = 'Claude Desktop';

/// Scrive il token del ponte di [name] con lo scrittore comune
/// (`writeGatewayTokenFile`): cartella `0700`, file `0600`, mai seguendo un
/// link piantato da altri.
Future<void> _writeBridgeToken({
  required String fileName,
  required String home,
  required String token,
  required Future<bool> Function(String, String) chmod,
}) => writeGatewayTokenFile(
  fileName,
  token,
  root: File(gatewayDesktopTokenPath(home)).parent,
  chmod: chmod,
);

/// La sezione «Client collegati» di «Connessioni»: chi può parlare al
/// gateway MCP, con che permessi, e lo stato del gateway. Nessun token
/// si vede: sta in `~/.brainiac/gateway/*.token` (0600) e le impostazioni
/// tengono solo l'impronta.
class GatewayClientsCard extends ConsumerWidget {
  const GatewayClientsCard({super.key, this.fallbackBinaryPath});

  /// `brainiac-mcp`, il server stdio che il ponte usa come riserva quando il
  /// gateway non c'è. Va nel comando solo se il file esiste.
  final String? fallbackBinaryPath;

  static String _newId(String tokenSha256) =>
      'gw-${tokenSha256.substring(0, 10)}';

  /// Il giro comune di un «Aggiungi»: un solo giro alla volta, e niente `ref`
  /// dopo un `await` (la pagina può essere stata lasciata nel frattempo).
  Future<void> _guarded(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function(void Function(_Notice?) say) body,
  ) async {
    final adding = ref.read(_addingProvider.notifier);
    if (adding.state) return;
    adding.state = true;
    final notice = ref.read(_noticeProvider.notifier);
    notice.state = null;
    // Una riga per la persona solo se la pagina c'è ancora.
    void say(_Notice? n) {
      if (context.mounted) notice.state = n;
    }

    try {
      await body(say);
    } finally {
      adding.state = false;
    }
  }

  Future<void> _addClaudeCode(BuildContext context, WidgetRef ref) =>
      _guarded(context, ref, (say) async {
        final t = context.l10n;
        final home = ref.read(gatewayHomeProvider);
        if (home.isEmpty) {
          say(_Notice(t.gwNoHome, isError: true));
          return;
        }
        final chmod = ref.read(gatewayChmodProvider);
        final gateway = ref.read(gatewayBinaryPathProvider);
        final pending = ref.read(_pendingCommandProvider.notifier);
        final settings = ref.read(extendedSettingsProvider);
        final settingsNotifier = ref.read(extendedSettingsProvider.notifier);
        final fallback = fallbackBinaryPath;
        // Senza il gateway non c'è niente da lanciare: niente comando e
        // nessun client che nessuno potrà usare.
        if (!File(gateway).existsSync()) {
          say(_Notice(t.gwNoGateway, isError: true));
          return;
        }
        final token = newGatewayToken();
        try {
          await _writeBridgeToken(
            fileName: 'claude-code.token',
            home: home,
            token: token,
            chmod: chmod,
          );
        } on Object catch (e) {
          say(_tokenError(e, t));
          return;
        }
        final client = GatewayClient(
          id: _newId(gatewayTokenSha256(token)),
          name: _kClaudeCodeName,
          kind: GatewayClientKind.claudeCode,
          tokenSha256: gatewayTokenSha256(token),
          createdAt: DateTime.now(),
        );
        // Un solo Claude Code: il token nuovo ha preso il posto del file di
        // prima, e il client di prima non ha più il suo token.
        await settingsNotifier.setSettings(
          settings.copyWith(
            gatewayClients: [
              for (final c in settings.gatewayClients)
                if (c.kind != GatewayClientKind.claudeCode) c,
              client,
            ],
          ),
        );
        if (!context.mounted) return;
        pending.state = gatewayBridgeCommand(
          gatewayBinary: gateway,
          tokenFile: gatewayClaudeCodeTokenPath(home),
          fallback: fallback != null && File(fallback).existsSync()
              ? fallback
              : null,
        );
      });

  Future<void> _addClaudeDesktop(BuildContext context, WidgetRef ref) =>
      _guarded(context, ref, (say) async {
        final t = context.l10n;
        final home = ref.read(gatewayHomeProvider);
        if (home.isEmpty) {
          say(_Notice(t.gwNoHome, isError: true));
          return;
        }
        final chmod = ref.read(gatewayChmodProvider);
        final settings = ref.read(extendedSettingsProvider);
        final settingsNotifier = ref.read(extendedSettingsProvider.notifier);
        final token = newGatewayToken();
        try {
          await _writeBridgeToken(
            fileName: 'claude-desktop.token',
            home: home,
            token: token,
            chmod: chmod,
          );
        } on Object catch (e) {
          say(_tokenError(e, t));
          return;
        }
        final client = GatewayClient(
          id: _newId(gatewayTokenSha256(token)),
          name: _kClaudeDesktopName,
          kind: GatewayClientKind.claudeDesktop,
          tokenSha256: gatewayTokenSha256(token),
          createdAt: DateTime.now(),
        );
        // Un solo Desktop: il token nuovo ha preso il posto del file di prima.
        await settingsNotifier.setSettings(
          settings.copyWith(
            gatewayClients: [
              for (final c in settings.gatewayClients)
                if (c.kind != GatewayClientKind.claudeDesktop) c,
              client,
            ],
          ),
        );
        if (!context.mounted) return;
        say(_Notice(t.gwRestartDesktop));
      });

  /// Il messaggio della scrittura che non riesce: la frase dello scrittore
  /// (già per la persona) o una generica; l'errore grezzo non va a video.
  static _Notice _tokenError(Object e, AppLocalizations t) => _Notice(
    e is GatewayTokenFileException
        ? t.gwTokenWriteFailed(e.message)
        : t.gwTokenWritePerms,
    isError: true,
  );

  Future<void> _revoke(WidgetRef ref, GatewayClient client) async {
    final settings = ref.read(extendedSettingsProvider);
    final notifier = ref.read(extendedSettingsProvider.notifier);
    final home = ref.read(gatewayHomeProvider);
    final pending = ref.read(_pendingCommandProvider.notifier);
    final remaining = [
      for (final c in settings.gatewayClients)
        if (c.id != client.id) c,
    ];
    // Il comando in sospeso era di un client che non c'è più.
    pending.state = null;
    await notifier.setSettings(settings.copyWith(gatewayClients: remaining));
    // L'ultimo client di quel tipo se ne va: il suo file di token con lui.
    final fileName = switch (client.kind) {
      GatewayClientKind.claudeDesktop => 'claude-desktop.token',
      GatewayClientKind.claudeCode => 'claude-code.token',
      GatewayClientKind.other => null,
    };
    if (home.isNotEmpty &&
        fileName != null &&
        !remaining.any((c) => c.kind == client.kind)) {
      try {
        final f = File(
          '${File(gatewayDesktopTokenPath(home)).parent.path}/$fileName',
        );
        if (f.existsSync()) f.deleteSync();
      } on Object {
        // Il client è già fuori dal registro: il gateway rifiuta quel token.
      }
    }
  }

  Future<void> _setPermissions(
    WidgetRef ref,
    GatewayClient client,
    GatewayPermissions permissions,
  ) => _save(
    ref,
    (all) => [
      for (final c in all)
        c.id == client.id ? c.copyWith(permissions: permissions) : c,
    ],
  );

  Future<void> _save(
    WidgetRef ref,
    List<GatewayClient> Function(List<GatewayClient>) change,
  ) {
    final settings = ref.read(extendedSettingsProvider);
    return ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          settings.copyWith(gatewayClients: change(settings.gatewayClients)),
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clients = ref.watch(
      extendedSettingsProvider.select((s) => s.gatewayClients),
    );
    final state =
        ref.watch(gatewayStateProvider).valueOrNull ?? const GatewayStopped();
    final pending = ref.watch(_pendingCommandProvider);
    final notice = ref.watch(_noticeProvider);
    final legacyRevoked = ref.watch(
      extendedSettingsProvider.select((s) => s.gatewayLegacyRevoked),
    );
    final desktopLegacyRevoked = ref.watch(
      extendedSettingsProvider.select((s) => s.gatewayDesktopLegacyRevoked),
    );
    final (tone, line) = gatewayStateLine(state, context.l10n);
    // Resa o porta tenuta da un programma altrui: da qui non si riparte da
    // soli, ma la persona può riprovare (la porta può essersi liberata).
    // Un'altra versione dell'app non si aggiusta riprovando.
    final canRetry = switch (state) {
      GatewayGivenUp(canRetry: final r) => r,
      GatewayPortBusy(ours: false) => true,
      _ => false,
    };
    final muted = Colors.white.withValues(alpha: 0.6);

    return GlassCard(
      key: const ValueKey('gateway.card'),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.plug, size: 18, color: tone),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.gwTitle,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.gwSub,
            style: TextStyle(color: muted, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 8),
          Text(
            line,
            key: const ValueKey('gateway.state'),
            style: TextStyle(color: tone, fontSize: 12, height: 1.4),
          ),
          if (state case GatewayPortBusy(ours: true)) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('gateway.closeOrphan'),
                onPressed: () async {
                  final closer = ref.read(gatewayOrphanCloserProvider);
                  final ensure = ref.read(gatewayEnsureRunningProvider);
                  final notice = ref.read(_noticeProvider.notifier);
                  final failed = context.l10n.gwOrphanFailed;
                  final closed = await closer();
                  if (!closed && context.mounted) {
                    notice.state = _Notice(failed, isError: true);
                  }
                  await ensure();
                },
                child: Text(context.l10n.gwCloseOrphan),
              ),
            ),
          ],
          if (canRetry) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('gateway.retry'),
                onPressed: () => ref.read(gatewayEnsureRunningProvider)(),
                child: Text(context.l10n.commonRetry),
              ),
            ),
          ],
          if (legacyRevoked) ...[
            const SizedBox(height: 10),
            Text(
              context.l10n.gwLegacyNotice,
              key: const ValueKey('gateway.legacyNotice'),
              style: const TextStyle(
                color: HudTheme.amber,
                fontSize: 12,
                height: 1.4,
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('gateway.legacyNoticeDone'),
                onPressed: () {
                  final settings = ref.read(extendedSettingsProvider);
                  unawaited(
                    ref
                        .read(extendedSettingsProvider.notifier)
                        .setSettings(
                          settings.copyWith(gatewayLegacyRevoked: false),
                        ),
                  );
                },
                child: Text(context.l10n.engineUnderstood),
              ),
            ),
          ],
          if (desktopLegacyRevoked) ...[
            const SizedBox(height: 10),
            Text(
              context.l10n.gwDesktopLegacyNotice,
              key: const ValueKey('gateway.desktopLegacyNotice'),
              style: const TextStyle(
                color: HudTheme.amber,
                fontSize: 12,
                height: 1.4,
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('gateway.desktopLegacyNoticeDone'),
                onPressed: () {
                  final settings = ref.read(extendedSettingsProvider);
                  unawaited(
                    ref
                        .read(extendedSettingsProvider.notifier)
                        .setSettings(
                          settings.copyWith(gatewayDesktopLegacyRevoked: false),
                        ),
                  );
                },
                child: Text(context.l10n.engineUnderstood),
              ),
            ),
          ],
          for (final c in clients) ...[
            const SizedBox(height: 10),
            _ClientRow(
              client: c,
              onRevoke: () => _revoke(ref, c),
              onPermissions: (p) => _setPermissions(ref, c, p),
            ),
          ],
          if (pending != null) ...[
            const SizedBox(height: 10),
            Text(
              context.l10n.cnBridgeBefore,
              style: TextStyle(color: muted, fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 6),
            CommandBox(command: pending),
            const SizedBox(height: 6),
            Text(
              context.l10n.cnBridgeAfter,
              style: TextStyle(color: muted, fontSize: 12, height: 1.4),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('gateway.done'),
                onPressed: () =>
                    ref.read(_pendingCommandProvider.notifier).state = null,
                child: Text(context.l10n.gwDone),
              ),
            ),
          ],
          if (notice != null) ...[
            const SizedBox(height: 8),
            Text(
              notice.text,
              key: const ValueKey('gateway.notice'),
              style: TextStyle(
                color: notice.isError ? HudTheme.danger : muted,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              TextButton.icon(
                key: const ValueKey('gateway.addClaudeCode'),
                onPressed: () => _addClaudeCode(context, ref),
                icon: const ServiceMark(logos: [ServiceLogo.claude], size: 18),
                label: Text(context.l10n.gwAddCode),
              ),
              TextButton.icon(
                key: const ValueKey('gateway.addClaudeDesktop'),
                onPressed: () => _addClaudeDesktop(context, ref),
                icon: const ServiceMark(logos: [ServiceLogo.claude], size: 18),
                label: Text(context.l10n.gwAddDesktop),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ClientRow extends StatelessWidget {
  final GatewayClient client;
  final VoidCallback onRevoke;
  final ValueChanged<GatewayPermissions> onPermissions;

  const _ClientRow({
    required this.client,
    required this.onRevoke,
    required this.onPermissions,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.6);
    final p = client.permissions;
    Widget toggle(
      String key,
      String name,
      String label,
      bool value,
      GatewayPermissions to,
    ) {
      return Row(
        children: [
          // Orca legge il nome del client, non un interruttore senza nome.
          Semantics(
            label: '$name: ${client.name}',
            child: Switch(
              key: ValueKey('gateway.permission.$key.${client.id}'),
              value: value,
              onChanged: (v) => onPermissions(to),
            ),
          ),
          Expanded(
            child: ExcludeSemantics(
              child: Text(label, style: TextStyle(color: muted, fontSize: 12)),
            ),
          ),
        ],
      );
    }

    return Container(
      key: ValueKey('gateway.client.${client.id}'),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (client.kind != GatewayClientKind.other)
                const ServiceMark(
                  logos: [ServiceLogo.claude],
                  size: 22,
                  gap: 8,
                ),
              Expanded(
                child: Text(
                  client.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                key: ValueKey('gateway.revoke.${client.id}'),
                onPressed: onRevoke,
                icon: const Icon(AppIcons.delete, size: 16),
                color: Colors.white.withValues(alpha: 0.5),
                tooltip: context.l10n.gwRevoke(client.name),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
            ],
          ),
          toggle(
            'socialPublish',
            context.l10n.gwSocialName,
            context.l10n.gwSocialLabel,
            p.socialPublish,
            p.copyWith(socialPublish: !p.socialPublish),
          ),
        ],
      ),
    );
  }
}
