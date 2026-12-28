import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/google/google_product.dart';
import '../../../../core/google/google_remote_mcp.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../connections/connections_screen.dart';
import '../../../connections/github_app_login.dart' show githubOpenUrlProvider;
import '../../../connections/google/google_parts.dart';
import '../../../connections/google/google_providers.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../../settings/providers/mcp_login_provider.dart';
import '../../../settings/providers/mcp_servers_controller.dart';
import '../../research/notebooklm_client.dart';

const _service = GoogleRemoteService.notebook;

/// NotebookLM's page: an account that never opened it has no notebooks yet.
final Uri notebookSite = Uri.https('notebook.google.com', '/');

/// Whether this app has a sign-in to NotebookLM. It says nothing about
/// Google still taking it.
bool notebookSignedIn(WidgetRef ref) =>
    ref.read(mcpLoginsProvider).isLoggedIn(_service.url);

/// What the person has to do before NotebookLM answers, one step at a time:
/// their Google client in Connections, the API, the sign-in in the browser.
class NotebookAccessSteps extends ConsumerStatefulWidget {
  const NotebookAccessSteps({super.key, required this.onSignedIn});

  final VoidCallback onSignedIn;

  @override
  ConsumerState<NotebookAccessSteps> createState() =>
      _NotebookAccessStepsState();
}

class _NotebookAccessStepsState extends ConsumerState<NotebookAccessSteps> {
  bool _busy = false;
  String? _error;

  void _open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));

  Future<void> _prepareGoogle() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConnectionsScreen(section: ConnectionsSection.google),
      ),
    );
    if (!mounted) return;
    ref.invalidate(googleStepProvider);
    // The Google page can sign in to NotebookLM too.
    if (notebookSignedIn(ref)) widget.onSignedIn();
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    // The browser can take minutes: the sign-in is good also when this is no
    // longer on screen.
    final app = ProviderScope.containerOf(context, listen: false);
    String? error;
    try {
      await app.read(mcpLoginsProvider).login(_service.url);
      final there = app
          .read(extendedSettingsProvider)
          .mcpServers
          .any((m) => m.url == _service.url);
      // Not trusted, as every new server: the chat asks before each call.
      if (!there) {
        McpServersEditor(app.read).add([googleRemoteServer(_service)]);
      }
    } catch (e) {
      error = '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
    if (error == null) widget.onSignedIn();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    if (ref.watch(googleStepProvider) == GoogleStep.noClient) {
      return GoogleNotice(
        key: const Key('nlm-need-client'),
        tone: HudTheme.violetSoft,
        title: t.srcNeedClient,
        actions: [
          FilledButton(
            key: const Key('nlm-open-google'),
            onPressed: _prepareGoogle,
            child: Text(t.srcOpenGoogle),
          ),
        ],
      );
    }
    final api = googleEnableRemoteApiUrl(_service);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _step(
          t.srcStepApi,
          t.srcStepApiWhy,
          OutlinedButton.icon(
            key: const Key('nlm-api'),
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
            onPressed: api == null ? null : () => _open(api),
            icon: const Icon(AppIcons.externalLink, size: 14),
            label: Text(t.gglSvcEnableApi),
          ),
        ),
        const SizedBox(height: 18),
        _step(
          t.srcStepSignIn,
          t.srcStepSignInWhy,
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GoogleSignInButton(
                key: const Key('nlm-sign-in'),
                label: t.gglSignIn,
                onPressed: _busy ? null : _signIn,
              ),
              TextButton(
                key: const Key('nlm-site'),
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: () => _open(notebookSite),
                child: Text(t.srcOpenNotebookSite),
              ),
            ],
          ),
        ),
        if (_busy || _error != null) ...[
          const SizedBox(height: 14),
          GoogleNotice(
            key: const Key('nlm-sign-in-state'),
            tone: _busy ? HudTheme.violetSoft : HudTheme.danger,
            busy: _busy,
            title: _busy ? t.gglSignInSent : _error!,
          ),
        ],
      ],
    );
  }

  Widget _step(String title, String why, Widget action) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: googleTitleStyle.copyWith(fontSize: 14)),
      const SizedBox(height: 3),
      Text(why, style: googleMuted()),
      const SizedBox(height: 10),
      action,
    ],
  );
}

/// The way out of [failure], when there is one better than trying again.
Widget? notebookFix(
  BuildContext context,
  WidgetRef ref,
  NlmFailure failure, {
  required VoidCallback signIn,
}) {
  final t = context.l10n;
  final (Key key, String label, VoidCallback go) = switch (failure) {
    NlmFailure.notConnected || NlmFailure.authExpired => (
      const Key('nlm-fix-sign-in'),
      t.gglSvcSignInAgain,
      signIn,
    ),
    NlmFailure.apiOff => (
      const Key('nlm-fix-api'),
      t.gglSvcEnableApi,
      () => unawaited(
        ref.read(githubOpenUrlProvider)(googleEnableRemoteApiUrl(_service)!),
      ),
    ),
    NlmFailure.account => (
      const Key('nlm-fix-site'),
      t.srcOpenNotebookSite,
      () => unawaited(ref.read(githubOpenUrlProvider)(notebookSite)),
    ),
    NlmFailure.notFound ||
    NlmFailure.tooMany ||
    NlmFailure.noAnswer ||
    NlmFailure.failed => (const Key(''), '', () {}),
  };
  if (label.isEmpty) return null;
  return OutlinedButton(
    key: key,
    style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
    onPressed: go,
    child: Text(label),
  );
}

/// The steps on their own, for who already has a notebook or chooses none
/// here. True when the person signed in.
Future<bool> showNotebookSignIn(BuildContext context) async =>
    await showRoomDialog<bool>(
      context,
      builder: (dialog) => RoomDialog(
        key: const Key('nlm-sign-in-dialog'),
        title: dialog.l10n.srcSignInAgainTitle,
        size: RoomDialogSize.wide,
        body: [
          NotebookAccessSteps(onSignedIn: () => Navigator.pop(dialog, true)),
        ],
        cancel: RoomAction(
          key: const Key('nlm-sign-in-cancel'),
          label: dialog.l10n.commonCancel,
          onPressed: () => Navigator.pop(dialog, false),
        ),
      ),
    ) ??
    false;

/// NotebookLM's icon, Google's own drawing.
class NotebookMark extends StatelessWidget {
  const NotebookMark({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) =>
      GoogleArt.product(GoogleProduct.notebook, size: size);
}
