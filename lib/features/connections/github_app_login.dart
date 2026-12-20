import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/services/github/gh_client.dart';
import '../../core/services/github/github_app.dart';
import '../../core/services/github/github_app_token.dart';
import '../../core/services/github/github_device_flow.dart';
import '../../core/theme/app_icons.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// The Client ID of the BrainiacPlus GitHub App ([kGithubAppClientId]);
/// empty hides the login. A seam for tests.
final githubAppClientIdProvider = Provider<String>((_) => kGithubAppClientId);

/// Where the app token lives: `$HOME`, none under `flutter test`.
final githubAppHomeProvider = Provider<String?>(
  (_) => Platform.environment['FLUTTER_TEST'] == 'true' ? null : userHomeDir(),
);

/// The token the app holds, re-read when someone invalidates it.
final githubAppTokenProvider = Provider<GithubAppToken?>((ref) {
  final home = ref.watch(githubAppHomeProvider);
  return home == null ? null : GithubAppTokenStore(home).read();
});

/// Builds the device flow for a Client ID. A seam for tests.
final githubDeviceFlowProvider = Provider<GithubDeviceFlow Function(String)>(
  (_) =>
      (clientId) => GithubDeviceFlow(clientId: clientId),
);

/// Opens a URL in the browser. A seam for tests.
final githubOpenUrlProvider = Provider<Future<bool> Function(Uri)>(
  (_) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// Logs in with the BrainiacPlus GitHub App through the device flow: the
/// dialog with the code, then the token saved for `gh`. Answers the note
/// for the card, null when the login went through. The GitHub card's main
/// button and «Accedi con BrainiacPlus» both start it here.
Future<String?> runGithubAppLogin(BuildContext context, WidgetRef ref) async {
  final clientId = ref.read(githubAppClientIdProvider);
  final home = ref.read(githubAppHomeProvider);
  if (home == null) return context.l10n.ghHomeMissing;
  final note = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => GithubDeviceFlowDialog(
      flow: ref.read(githubDeviceFlowProvider)(clientId),
      store: GithubAppTokenStore(home),
      openUrl: ref.read(githubOpenUrlProvider),
    ),
  );
  ref.invalidate(githubAppTokenProvider);
  ref.invalidate(ghAuthProvider);
  return note;
}

const _muted = TextStyle(color: Color(0x99FFFFFF), fontSize: 12, height: 1.4);

/// The «Accedi con BrainiacPlus» part of the GitHub card (spec
/// 2026-11-24-github-app-design): the person logs in with the GitHub App
/// through the device flow; `gh` then acts with that token (`GH_TOKEN`).
class GithubAppLoginSection extends ConsumerStatefulWidget {
  const GithubAppLoginSection({super.key});

  @override
  ConsumerState<GithubAppLoginSection> createState() =>
      _GithubAppLoginSectionState();
}

class _GithubAppLoginSectionState extends ConsumerState<GithubAppLoginSection> {
  String? _note;

  void _refresh() {
    ref.invalidate(githubAppTokenProvider);
    ref.invalidate(ghAuthProvider);
  }

  Future<void> _login() async {
    setState(() => _note = null);
    final note = await runGithubAppLogin(context, ref);
    if (!mounted) return;
    setState(() => _note = note);
  }

  void _logout() {
    final home = ref.read(githubAppHomeProvider);
    final ok = home != null && GithubAppTokenStore(home).delete();
    setState(
      () => _note = ok ? context.l10n.ghLoggedOut : context.l10n.ghDeleteFailed,
    );
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final token = ref.watch(githubAppTokenProvider);
    final expired = token != null && token.expiredAt(DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        if (token == null)
          Text(context.l10n.ghAppIntro, style: _muted)
        else
          Text(
            expired
                ? context.l10n.ghAppExpired(token.login)
                : context.l10n.ghAppActive(token.login),
            key: const ValueKey('ghapp.status'),
            style: _muted,
          ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: [
            if (token == null || expired)
              TextButton.icon(
                key: const ValueKey('ghapp.login'),
                onPressed: _login,
                icon: const Icon(AppIcons.gitBranch, size: 14),
                label: Text(context.l10n.ghSignIn),
              ),
            if (token != null)
              TextButton.icon(
                key: const ValueKey('ghapp.logout'),
                onPressed: _logout,
                icon: const Icon(AppIcons.close, size: 14),
                label: Text(context.l10n.ghSignOut),
              ),
          ],
        ),
        if (_note != null)
          Text(
            _note!,
            key: const ValueKey('ghapp.note'),
            style: const TextStyle(
              color: HudTheme.amber,
              fontSize: 12,
              height: 1.4,
            ),
          ),
      ],
    );
  }
}

/// The device-flow dialog: asks GitHub for a code, shows it, waits for
/// the approval, saves the token. Pops with a note for the card (null on
/// success).
class GithubDeviceFlowDialog extends StatefulWidget {
  const GithubDeviceFlowDialog({
    super.key,
    required this.flow,
    required this.store,
    required this.openUrl,
  });

  final GithubDeviceFlow flow;
  final GithubAppTokenStore store;
  final Future<bool> Function(Uri) openUrl;

  @override
  State<GithubDeviceFlowDialog> createState() => _GithubDeviceFlowDialogState();
}

class _GithubDeviceFlowDialogState extends State<GithubDeviceFlowDialog> {
  /// The words, read when a message is made (never across an await).
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  GithubDeviceCode? _code;
  String? _error;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }

  void _finish(String? note) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop(note);
  }

  Future<void> _run() async {
    final GithubDeviceCode code;
    try {
      code = await widget.flow.start();
    } on DeviceFlowStartFailed catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    }
    if (!mounted) return;
    setState(() => _code = code);
    final out = await widget.flow.waitForToken(code, cancelled: () => _closed);
    switch (out) {
      case DeviceFlowGranted(:final token, :final expiresAt):
        final login = await widget.flow.loginOf(token);
        if (login == null) {
          return _finish(_t.ghNoLogin);
        }
        final saved = widget.store.write(
          GithubAppToken(
            token: token,
            login: login,
            createdAt: DateTime.now(),
            expiresAt: expiresAt,
          ),
        );
        _finish(saved ? null : _t.ghSaveFailed);
      case DeviceFlowDenied():
        _finish(_t.ghDenied);
      case DeviceFlowExpired():
        _finish(_t.ghCodeExpired);
      case DeviceFlowCancelled():
        break;
      case DeviceFlowFailed(:final message):
        _finish(message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    return AlertDialog(
      title: Text(context.l10n.ghSignIn),
      content: SizedBox(
        width: 380,
        child: _error != null
            ? Text(_error!, key: const ValueKey('ghapp.error'))
            : code == null
            ? Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text(context.l10n.ghAskingCode),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.l10n.ghPasteCode),
                  const SizedBox(height: 14),
                  SelectableText(
                    code.userCode,
                    key: const ValueKey('ghapp.code'),
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 4,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(code.verificationUri),
                ],
              ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('ghapp.cancel'),
          onPressed: () => _finish(null),
          child: Text(
            _error != null
                ? context.l10n.commonClose
                : context.l10n.commonCancel,
          ),
        ),
        if (code != null) ...[
          TextButton(
            key: const ValueKey('ghapp.copy'),
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: code.userCode)),
            child: Text(context.l10n.ghCopyCode),
          ),
          FilledButton(
            key: const ValueKey('ghapp.open'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code.userCode));
              await widget.openUrl(Uri.parse(code.verificationUri));
            },
            child: Text(context.l10n.ghCopyOpen),
          ),
        ],
      ],
    );
  }
}
