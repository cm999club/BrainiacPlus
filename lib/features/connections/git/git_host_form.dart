import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/git_host_connect.dart';
import '../../../core/git_hosts/git_host_probe.dart';
import '../../../core/git_hosts/gitea_api.dart';
import '../../../core/git_hosts/gitlab_api.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import 'git_parts.dart';
import 'git_providers.dart';
import 'git_words.dart';

/// Connecting an account on a server that is not GitHub: where it is, the
/// token, done. The app finds out by itself whether the address is a GitLab,
/// a Gitea or neither, and asks only for what that server needs.
class GitHostForm extends ConsumerStatefulWidget {
  const GitHostForm({
    super.key,
    this.gitlabCom = false,
    this.server,
    this.address,
    required this.onDone,
    this.onClose,
  });

  /// Starts from gitlab.com, with «Un server tuo» as the other choice.
  final bool gitlabCom;

  /// A server known already: only its token is asked for.
  final GitHostFound? server;

  /// An address to start from, looked at at once.
  final String? address;

  /// The account is kept.
  final ValueChanged<GitHostAccount> onDone;

  /// Null hides «Annulla».
  final VoidCallback? onClose;

  @override
  ConsumerState<GitHostForm> createState() => _GitHostFormState();
}

class _GitHostFormState extends ConsumerState<GitHostForm> {
  static final _gitlabCom = (
    server: GitServer.gitlabCom,
    kind: GitHostKind.gitlab,
  );

  late final _address = TextEditingController(text: widget.address);
  final _token = TextEditingController();
  final _user = TextEditingController();
  final _repo = TextEditingController();

  late GitHostFound? _found =
      widget.server ?? (widget.gitlabCom ? _gitlabCom : null);
  bool _looking = false;
  bool _connecting = false;
  bool _seen = false;
  String? _addressError;
  String? _tokenError;

  /// The address is GitHub's, which has a tab of its own.
  bool _isGithub = false;

  @override
  void initState() {
    super.initState();
    if (widget.address != null) {
      // The words of an error need the context, which is not there yet.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_look());
      });
    }
  }

  @override
  void dispose() {
    for (final c in [_address, _token, _user, _repo]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _busy => _looking || _connecting;

  void _pick(bool gitlabCom) => setState(() {
    _found = gitlabCom ? _gitlabCom : null;
    _addressError = _tokenError = null;
    _isGithub = false;
  });

  Future<void> _look() async {
    if (_busy) return;
    final t = context.l10n;
    final GitServer typed;
    try {
      typed = GitServer.parse(_address.text);
    } on GitAddressException catch (e) {
      return setState(() {
        _found = null;
        _isGithub = false;
        _addressError = gitAddressWords(t, e.problem);
      });
    }
    if (typed.base.host == 'github.com') {
      return setState(() {
        _found = null;
        _addressError = null;
        _isGithub = true;
      });
    }
    setState(() {
      _looking = true;
      _found = null;
      _isGithub = false;
      _addressError = null;
    });
    GitHostFound? found;
    String? error;
    try {
      found = await probeGitServer(typed, open: ref.read(gitHttpProvider));
    } on Object catch (e) {
      error = gitProblemWords(t, e, typed.authority);
    }
    if (!mounted) return;
    setState(() {
      _looking = false;
      _found = found;
      _addressError = error;
      if (found != null) {
        // A pasted repository says where to try the password too.
        final rest = typed.base.path.substring(found.server.base.path.length);
        if (found.kind == GitHostKind.other && rest.length > 1) {
          _repo.text = rest.substring(1);
        }
      }
    });
  }

  Future<void> _connect() async {
    final found = _found;
    if (found == null || _busy) return;
    final t = context.l10n;
    if (_token.text.trim().isEmpty) {
      return setState(() => _tokenError = t.gitcTokenEmpty);
    }
    setState(() {
      _connecting = true;
      _tokenError = null;
    });
    GitHostAccount? account;
    String? error;
    final open = ref.read(gitHttpProvider);
    try {
      account = found.kind.hasApi
          ? await connectWithToken(
              found.kind,
              found.server,
              _token.text,
              open: open,
            )
          : await connectWithPassword(
              found.server,
              username: _user.text,
              token: _token.text,
              path: _repo.text.trim(),
              open: open,
            );
      ref.read(gitHostsProvider.notifier).keep(account);
    } on Object catch (e) {
      account = null;
      error = gitProblemWords(t, e, found.server.label);
    }
    if (!mounted) return;
    setState(() {
      _connecting = false;
      _tokenError = error;
    });
    if (account != null) widget.onDone(account);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final found = _found;
    final known = widget.server != null;
    var step = 0;
    final onGitlabCom = found == _gitlabCom;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!known)
          GitStep(
            number: ++step,
            title: t.gitcStepWhere,
            done: found != null,
            last: found == null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.gitlabCom)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        key: const ValueKey('git.form.gitlabCom'),
                        label: const Text('gitlab.com'),
                        selected: onGitlabCom,
                        onSelected: _busy ? null : (_) => _pick(true),
                      ),
                      ChoiceChip(
                        key: const ValueKey('git.form.own'),
                        label: Text(t.gitcOwnServer),
                        selected: !onGitlabCom,
                        onSelected: _busy ? null : (_) => _pick(false),
                      ),
                    ],
                  ),
                if (!onGitlabCom) ...[
                  if (widget.gitlabCom) const SizedBox(height: 12),
                  _addressRow(t),
                  if (_isGithub)
                    GitSaid(
                      t.gitcIsGithub,
                      key: const ValueKey('git.form.github'),
                      action: TextButton(
                        onPressed: () =>
                            ref.read(gitTabProvider.notifier).state =
                                GitTab.github,
                        child: Text(t.gitcOpenGithub),
                      ),
                    ),
                  if (found != null)
                    GitSaid(
                      found.kind.hasApi
                          ? t.gitcFound(
                              gitKindName(t, found.kind),
                              found.server.label,
                            )
                          : t.gitcFoundOther(found.server.label),
                      key: const ValueKey('git.form.found'),
                      good: true,
                    ),
                ],
              ],
            ),
          ),
        if (found != null) ...[
          if (found.kind.hasApi)
            GitStep(
              number: ++step,
              title: t.gitcStepMake,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GitHint(
                    found.kind == GitHostKind.gitlab
                        ? t.gitcMakeGitlab
                        : t.gitcMakeGitea,
                  ),
                  const SizedBox(height: 10),
                  GlassButton(
                    key: const ValueKey('git.form.make'),
                    icon: AppIcons.externalLink,
                    label: t.gitcMakeOn(found.server.label),
                    onPressed: () => gitOpen(ref, _makePage(found)),
                  ),
                ],
              ),
            ),
          GitStep(
            number: ++step,
            title: found.kind.hasApi ? t.gitcStepPaste : t.gitcStepSignIn,
            last: true,
            child: _signIn(t, found),
          ),
        ],
        if (widget.onClose != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              key: const ValueKey('git.form.cancel'),
              onPressed: _busy ? null : widget.onClose,
              child: Text(t.commonCancel),
            ),
          ),
      ],
    );
  }

  static Uri _makePage(GitHostFound found) => found.kind == GitHostKind.gitlab
      ? GitlabApi.newTokenPage(found.server)
      : GiteaApi.tokensPage(found.server);

  Widget _addressRow(AppLocalizations t) => GitFieldRow(
    field: TextField(
      key: const ValueKey('git.form.address'),
      controller: _address,
      autocorrect: false,
      enabled: !_busy,
      keyboardType: TextInputType.url,
      onSubmitted: (_) => _look(),
      decoration: InputDecoration(
        labelText: t.gitcAddress,
        hintText: t.gitcAddressHint,
        errorText: _addressError,
        errorMaxLines: 3,
      ),
    ),
    button: GlassButton(
      key: const ValueKey('git.form.look'),
      icon: AppIcons.search,
      label: t.gitcLook,
      busy: _looking,
      onPressed: _busy ? null : _look,
    ),
  );

  Widget _signIn(AppLocalizations t, GitHostFound found) {
    final api = found.kind.hasApi;
    final now = ref
        .watch(gitHostsProvider)
        .where((a) => a.server.authority == found.server.authority)
        .firstOrNull;
    final token = TextField(
      key: const ValueKey('git.form.token'),
      controller: _token,
      obscureText: !_seen,
      autocorrect: false,
      enableSuggestions: false,
      enabled: !_connecting,
      onSubmitted: (_) => _connect(),
      decoration: InputDecoration(
        labelText: api ? t.gitcToken : t.gitcPassword,
        errorText: _tokenError,
        errorMaxLines: 4,
        suffixIcon: IconButton(
          key: const ValueKey('git.form.see'),
          tooltip: _seen ? t.commonHide : t.commonShow,
          onPressed: () => setState(() => _seen = !_seen),
          icon: Icon(
            _seen ? AppIcons.visibilityOff : AppIcons.visibilityOn,
            size: 18,
          ),
        ),
      ),
    );
    final go = GlassButton(
      key: const ValueKey('git.form.connect'),
      icon: AppIcons.plug,
      label: api ? t.gitcConnect : t.gitcTryConnect,
      primary: true,
      busy: _connecting,
      onPressed: _busy ? null : _connect,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!api) ...[
          GitPair(
            TextField(
              key: const ValueKey('git.form.user'),
              controller: _user,
              autocorrect: false,
              enabled: !_connecting,
              decoration: InputDecoration(labelText: t.gitcUser),
            ),
            TextField(
              key: const ValueKey('git.form.repo'),
              controller: _repo,
              autocorrect: false,
              enabled: !_connecting,
              decoration: InputDecoration(
                labelText: t.gitcTryRepo,
                hintText: t.gitcTryRepoHint,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        GitFieldRow(field: token, button: go),
        GitHint(t.gitcTokenKept, top: 10),
        if (now != null)
          GitHint(t.gitcReplaces(now.username, now.server.label), top: 6),
      ],
    );
  }
}
