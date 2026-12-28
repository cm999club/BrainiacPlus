import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/google/google_client_file.dart';
import '../../../core/google/google_workspace.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../github_app_login.dart' show githubOpenUrlProvider;
import 'google_parts.dart';
import 'google_providers.dart';

/// Where the person is on the way in: prepare Google Cloud, give the file,
/// sign in. Steps already done can be opened again.
class GoogleSteps extends StatelessWidget {
  const GoogleSteps({super.key, required this.current, this.onOpen});

  final int current;
  final ValueChanged<int>? onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final labels = [t.gglStepPrepare, t.gglStepFile, t.gglStepSignIn];
    return Semantics(
      container: true,
      child: Row(
        children: [
          for (final (i, label) in labels.indexed) ...[
            if (i > 0)
              Expanded(
                child: Container(
                  height: 2,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  color: i <= current
                      ? HudTheme.violetSoft
                      : Colors.white.withValues(alpha: 0.14),
                ),
              ),
            Flexible(flex: 4, child: _step(context, i, label)),
          ],
        ],
      ),
    );
  }

  Widget _step(BuildContext context, int i, String label) {
    final done = i < current, here = i == current;
    // The sign-in opens only once the client is saved.
    final open = i < 2 && !here ? onOpen : null;
    return Semantics(
      selected: here,
      child: InkWell(
        key: ValueKey('google.step.$i'),
        borderRadius: BorderRadius.circular(20),
        onTap: open == null ? null : () => open(i),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: here || done
                      ? HudTheme.violet
                      : Colors.white.withValues(alpha: 0.08),
                ),
                child: done
                    ? const Icon(AppIcons.check, size: 15, color: Colors.white)
                    : Text(
                        '${i + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    color: Colors.white.withValues(
                      alpha: here || done ? 1 : 0.6,
                    ),
                    fontSize: 13,
                    fontWeight: here ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Steps one and two: from nothing to the person's own OAuth client saved in
/// `~/.brainiac/google`. The file is checked as soon as it is given, and
/// each wrong file says what it is and what to do.
class GoogleSetup extends ConsumerStatefulWidget {
  const GoogleSetup({
    super.key,
    required this.services,
    required this.onSaved,
    this.startAtFile = false,
    this.onCancel,
  });

  /// The services whose APIs the first link enables.
  final Set<GoogleService> services;
  final VoidCallback onSaved;

  /// Changing the client of a card already set up starts from the file.
  final bool startAtFile;
  final VoidCallback? onCancel;

  @override
  ConsumerState<GoogleSetup> createState() => _GoogleSetupState();
}

class _GoogleSetupState extends ConsumerState<GoogleSetup> {
  late int _step = widget.startAtFile ? 1 : 0;
  final _id = TextEditingController();
  final _secret = TextEditingController();
  final _account = TextEditingController();

  GoogleOAuthClient? _client;
  GoogleClientFileProblem? _problem;
  bool _byHand = false;
  bool _accountBad = false;
  bool _dragging = false;
  bool _saving = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _account.text =
        GoogleStore(ref.read(googleHomeProvider)).readAccount() ?? '';
  }

  @override
  void dispose() {
    _id.dispose();
    _secret.dispose();
    _account.dispose();
    super.dispose();
  }

  void _open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));

  void _take(GoogleClientFileCheck check) => setState(() {
    _step = 1;
    _client = check.client;
    _problem = check.problem;
    _failure = null;
  });

  Future<void> _pick() async {
    final path = await ref.read(googlePickClientFileProvider)(
      context.l10n.gglPickTitle,
    );
    if (path == null || !mounted) return;
    _take(checkGoogleClientFile(path));
  }

  void _drop(DropDoneDetails details) {
    setState(() => _dragging = false);
    final file = details.files.firstOrNull;
    if (file != null) _take(checkGoogleClientFile(file.path));
  }

  /// The hand field takes the whole JSON too, for who opened the file.
  void _readHand() {
    final text = _id.text.trim();
    _take(
      text.startsWith('{')
          ? checkGoogleClient(text)
          : checkGoogleClientParts(text, _secret.text),
    );
  }

  Future<void> _save() async {
    final client = _client;
    if (client == null) return;
    final account = _account.text.trim();
    if (!isGoogleAccount(account)) {
      return setState(() => _accountBad = true);
    }
    setState(() {
      _saving = true;
      _accountBad = false;
      _failure = null;
    });
    final store = GoogleStore(ref.read(googleHomeProvider));
    try {
      await store.writeClient(client);
      await store.writeAccount(account);
    } catch (e) {
      if (!mounted) return;
      return setState(() {
        _saving = false;
        _failure = '$e';
      });
    }
    if (mounted) widget.onSaved();
  }

  @override
  Widget build(BuildContext context) => DropTarget(
    onDragEntered: (_) => setState(() => _dragging = true),
    onDragExited: (_) => setState(() => _dragging = false),
    onDragDone: _drop,
    child: GooglePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GoogleSteps(current: _step, onOpen: (i) => setState(() => _step = i)),
          const SizedBox(height: 22),
          ...(_step == 0 ? _prepare() : _file()),
        ],
      ),
    ),
  );

  // ── 1 · Google Cloud ───────────────────────────────────────────────────

  List<Widget> _prepare() {
    final t = context.l10n;
    return [
      Text(t.gglPrepareTitle, style: googleTitleStyle),
      const SizedBox(height: 3),
      Text(t.gglPrepareWhy, style: googleMuted()),
      const SizedBox(height: 14),
      _todo(
        'apis',
        1,
        t.gglTodoApis,
        t.gglTodoApisHow,
        t.gglOpenApis,
        googleEnableApisUrl(widget.services),
      ),
      _todo(
        'consent',
        2,
        t.gglTodoConsent,
        t.gglTodoConsentHow,
        t.gglOpenConsent,
        kGoogleConsentUrl,
      ),
      _todo(
        'credentials',
        3,
        t.gglTodoClient,
        t.gglTodoClientHow,
        t.gglOpenCredentials,
        kGoogleCredentialsUrl,
      ),
      const SizedBox(height: 18),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          FilledButton(
            key: const ValueKey('google.setup.next'),
            onPressed: () => setState(() => _step = 1),
            child: Text(t.gglHaveFile),
          ),
          if (widget.onCancel case final cancel?)
            TextButton(
              onPressed: cancel,
              child: Text(t.gglCancel, style: _linkStyle),
            ),
        ],
      ),
    ];
  }

  Widget _todo(
    String id,
    int n,
    String title,
    String how,
    String open,
    Uri url,
  ) {
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$n. $title',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(how, style: googleMuted()),
      ],
    );
    final button = OutlinedButton.icon(
      key: ValueKey('google.open.$id'),
      onPressed: () => _open(url),
      style: _quietButton,
      icon: const Icon(AppIcons.externalLink, size: 14),
      label: Text(open),
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 520
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [words, const SizedBox(height: 8), button],
              )
            : Row(
                children: [
                  Expanded(child: words),
                  const SizedBox(width: 18),
                  button,
                ],
              ),
      ),
    );
  }

  // ── 2 · Il file ────────────────────────────────────────────────────────

  List<Widget> _file() {
    final t = context.l10n;
    final client = _client;
    return [
      Text(t.gglFileTitle, style: googleTitleStyle),
      const SizedBox(height: 3),
      Text(t.gglFileWhy, style: googleMuted()),
      const SizedBox(height: 14),
      if (client == null) _dropZone() else _accepted(client),
      if (_problem case final p?) ...[
        const SizedBox(height: 10),
        GoogleNotice(
          key: const ValueKey('google.client.problem'),
          tone: HudTheme.danger,
          title: _problemWords(p),
          actions: [
            OutlinedButton.icon(
              onPressed: () => _open(kGoogleCredentialsUrl),
              style: _quietButton,
              icon: const Icon(AppIcons.externalLink, size: 14),
              label: Text(t.gglOpenCredentials),
            ),
          ],
        ),
      ],
      if (client == null) ...[
        const SizedBox(height: 8),
        TextButton(
          key: const ValueKey('google.byhand'),
          onPressed: () => setState(() => _byHand = !_byHand),
          child: Text(t.gglByHand, style: _linkStyle),
        ),
        if (_byHand) ..._hand(),
      ] else
        ..._accountForm(),
      if (_failure case final f?) ...[
        const SizedBox(height: 10),
        GoogleNotice(tone: HudTheme.danger, title: t.gglSaveFailed, body: f),
      ],
      if (widget.onCancel case final cancel?)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: TextButton(
            key: const ValueKey('google.setup.cancel'),
            onPressed: cancel,
            child: Text(t.gglCancel, style: _linkStyle),
          ),
        ),
    ];
  }

  Widget _dropZone() {
    final t = context.l10n;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
      decoration: BoxDecoration(
        color: HudTheme.violetSoft.withValues(alpha: _dragging ? 0.16 : 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: HudTheme.violetSoft.withValues(alpha: _dragging ? 1 : 0.35),
          width: 1.5,
        ),
      ),
      child: Column(
        children: [
          Icon(
            AppIcons.upload,
            size: 28,
            color: HudTheme.violetSoft.withValues(alpha: 0.95),
          ),
          const SizedBox(height: 10),
          Text(
            t.gglDropHere,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 13.5),
          ),
          const SizedBox(height: 2),
          Text(
            t.gglDropName,
            textAlign: TextAlign.center,
            style: googleMuted(12),
          ),
          const SizedBox(height: 14),
          FilledButton(
            key: const ValueKey('google.client.pick'),
            onPressed: () => unawaited(_pick()),
            child: Text(t.gglPickFile),
          ),
        ],
      ),
    );
  }

  Widget _accepted(GoogleOAuthClient client) {
    final t = context.l10n;
    return GoogleNotice(
      key: const ValueKey('google.client.accepted'),
      tone: HudTheme.ok,
      title: t.gglFileGood,
      body: client.clientId,
      actions: [
        TextButton(
          onPressed: () => setState(() => _client = null),
          child: Text(t.gglOtherFile, style: _linkStyle),
        ),
      ],
    );
  }

  List<Widget> _hand() {
    final t = context.l10n;
    return [
      const SizedBox(height: 6),
      TextField(
        key: const ValueKey('google.client.field'),
        controller: _id,
        style: _fieldText,
        decoration: googleField(t.gglFieldId),
      ),
      const SizedBox(height: 10),
      TextField(
        key: const ValueKey('google.secret.field'),
        controller: _secret,
        obscureText: true,
        style: _fieldText,
        decoration: googleField(t.gglFieldSecret),
        onSubmitted: (_) => _readHand(),
      ),
      const SizedBox(height: 10),
      OutlinedButton(
        key: const ValueKey('google.hand.use'),
        onPressed: _readHand,
        style: _quietButton,
        child: Text(t.gglUseThese),
      ),
    ];
  }

  List<Widget> _accountForm() {
    final t = context.l10n;
    return [
      const SizedBox(height: 14),
      TextField(
        key: const ValueKey('google.account.field'),
        controller: _account,
        style: _fieldText,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        decoration: googleField(
          t.gglFieldAccount,
          helper: t.gglFieldAccountHelp,
          error: _accountBad ? t.gglAccountBad : null,
        ),
        onSubmitted: (_) => unawaited(_save()),
      ),
      const SizedBox(height: 14),
      FilledButton(
        key: const ValueKey('google.client.save'),
        onPressed: _saving ? null : () => unawaited(_save()),
        child: Text(t.gglContinue),
      ),
    ];
  }

  String _problemWords(GoogleClientFileProblem p) {
    final t = context.l10n;
    return switch (p) {
      GoogleClientFileProblem.notJson ||
      GoogleClientFileProblem.tooBig ||
      GoogleClientFileProblem.otherFile => t.gglBadFile,
      GoogleClientFileProblem.unreadable => t.gglBadUnreadable,
      GoogleClientFileProblem.webApp => t.gglBadWeb,
      GoogleClientFileProblem.serviceAccount => t.gglBadServiceAccount,
      GoogleClientFileProblem.noSecret => t.gglBadSecret,
      GoogleClientFileProblem.badId => t.gglBadId,
    };
  }
}

const _linkStyle = TextStyle(color: Colors.white, fontSize: 13);
const _fieldText = TextStyle(color: Colors.white, fontSize: 14);

/// The second-rank button: white words on a quiet line, so the one coral
/// button of the page stays the thing to press.
final googleQuietButton = OutlinedButton.styleFrom(
  foregroundColor: Colors.white,
  side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
);
final _quietButton = googleQuietButton;

/// A text field of the page, with its label, a word of help and its error.
InputDecoration googleField(String label, {String? helper, String? error}) {
  OutlineInputBorder line(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: c, width: w),
  );
  return InputDecoration(
    labelText: label,
    labelStyle: googleMuted(13.5),
    helperText: helper,
    helperMaxLines: 3,
    helperStyle: googleMuted(12),
    errorText: error,
    errorMaxLines: 3,
    errorStyle: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12),
    filled: true,
    fillColor: Colors.white.withValues(alpha: 0.05),
    border: line(Colors.white24),
    enabledBorder: line(Colors.white.withValues(alpha: 0.2)),
    focusedBorder: line(HudTheme.violetSoft, 1.5),
    errorBorder: line(HudTheme.danger),
    focusedErrorBorder: line(HudTheme.danger, 1.5),
  );
}
