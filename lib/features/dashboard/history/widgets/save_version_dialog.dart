/// «Salva versione» (spec 2026-12-27-save-version): what goes in, how it is
/// called, and whether it stays here or goes to GitHub too. A version is
/// always saved on the computer first; what leaves is shown again and asked
/// for, every time.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/git_history/ai_context.dart';
import '../../../../core/git_history/diff_model.dart';
import '../../../../core/git_history/history_reader.dart';
import '../../../../core/git_history/ignore_file.dart';
import '../../../../core/git_history/save_and_update.dart';
import '../../../../core/git_history/save_selection.dart';
import '../../../../core/git_history/time_travel.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/platform/primary_shortcut.dart';
import '../../../../core/services/github/gh_client.dart';
import '../../../../core/services/github/gh_publisher.dart';
import '../../../../core/services/github/github_app.dart';
import '../../../../core/services/github/github_destination.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../routes/app_routes.dart';
import '../../../connections/github_app_login.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_explainer.dart';
import '../history_providers.dart';
import 'history_style.dart';
import 'save_version/change_list_view.dart';
import 'save_version/destination_card.dart';
import 'save_version/file_preview_dialog.dart';
import 'save_version/message_section.dart';
import 'save_version/publish_step.dart';
import 'update_dialog.dart';

/// Opens «Salva versione» on the project at [path]; with [publish] already
/// on «Anche su GitHub».
Future<void> showSaveVersion(
  BuildContext context,
  String path, {
  bool publish = false,
}) => showRoomDialog<void>(
  context,
  builder: (_) => SaveVersionDialog(projectPath: path, publish: publish),
);

enum _Step { choose, confirm, done }

class SaveVersionDialog extends ConsumerStatefulWidget {
  const SaveVersionDialog({
    super.key,
    required this.projectPath,
    this.publish = false,
  });
  final String projectPath;
  final bool publish;

  @override
  ConsumerState<SaveVersionDialog> createState() => _SaveVersionDialogState();
}

class _SaveVersionDialogState extends ConsumerState<SaveVersionDialog> {
  final _title = TextEditingController();
  final _details = TextEditingController();
  final _proposal = ExplainNotifier();
  final _search = FocusNode(debugLabel: 'save.search');
  final _scroll = ScrollController();
  final _dirty = ValueNotifier(false);
  late final _repoName = TextEditingController(
    text: suggestedRepoName(p.basename(p.normalize(_path))),
  );
  late final AppLifecycleListener _life;

  _Step _step = _Step.choose;
  SaveSelection _selection = SaveSelection(const []);
  bool _stopFollowing = false;
  late bool _github = widget.publish;
  bool _busy = false;
  String? _error;
  String? _notice;

  /// The person wrote the text: the model does not touch it unless asked.
  bool _typed = false;
  bool _asked = false;
  bool _preparing = false;
  int _turn = 0;
  ({String title, String details})? _before;

  bool _private = true;
  GithubDestination? _created;
  bool _checking = false;
  String? _signInNote;

  /// A page of github.com was opened from here: on the way back the state
  /// is asked again.
  bool _wentOut = false;

  PublishPlan? _plan;

  /// The destination [_plan] was made with: what the person read is what
  /// is used, whatever GitHub answers meanwhile.
  GithubDestination? _planned;
  bool _openPr = false;
  PublishResult? _result;

  String get _path => widget.projectPath;
  bool get _writing => _preparing || _proposal.current.busy;

  @override
  void initState() {
    super.initState();
    _proposal.addListener(_heard);
    _repoName.addListener(_renamed);
    _life = AppLifecycleListener(onResume: _cameBack);
  }

  @override
  void dispose() {
    _life.dispose();
    _proposal.dispose();
    _title.dispose();
    _details.dispose();
    _repoName.dispose();
    _search.dispose();
    _scroll.dispose();
    _dirty.dispose();
    super.dispose();
  }

  // The message.

  void _heard(ExplainState s) {
    if (!mounted) return;
    if (!_typed && s.text.trim().isNotEmpty) {
      final m = splitMessage(s.text);
      _title.text = m.title;
      _details.text = m.details;
    }
    setState(() {});
  }

  void _onTyped() {
    _turn++;
    _preparing = false;
    if (!_typed) {
      _typed = true;
      unawaited(_proposal.stop());
    }
    _dirty.value = _title.text.trim().isNotEmpty || _details.text.isNotEmpty;
    setState(() {});
  }

  void _restore() {
    final b = _before;
    if (b == null) return;
    _title.text = b.title;
    _details.text = b.details;
    _before = null;
    _onTyped();
  }

  Future<void> _propose({bool shorter = false, bool italian = false}) async {
    final turn = ++_turn;
    final reader = ref.read(historyReaderProvider);
    final explainer = ref.read(historyExplainerProvider);
    final had = (title: _title.text, details: _details.text);
    setState(() {
      _preparing = true;
      _typed = false;
      _before = had.title.trim().isEmpty ? _before : had;
    });
    final wanted = {for (final c in _selection.chosen) c.path};
    String text;
    String style;
    try {
      final stats = await reader.files(_path, 'HEAD', kWorkingTree);
      final chosen = [
        for (final s in stats)
          if (wanted.contains(s.path)) s,
      ];
      final diffs = <FileDiff>[];
      for (final s in chosen.take(20)) {
        final d = await reader.fileDiff(_path, 'HEAD', kWorkingTree, s);
        if (d != null) diffs.add(d);
      }
      style = commitStyleHint(await reader.recentSubjects(_path));
      text = buildDiffContext(
        subject: '(nuova versione)',
        stats: chosen,
        diffs: diffs,
        totalFiles: chosen.length,
        // commitMessage adds nothing after the context: the whole ceiling.
        limit: kAiContextChars,
      ).text;
    } finally {
      if (mounted && turn == _turn) setState(() => _preparing = false);
    }
    if (!mounted || turn != _turn) return;
    await _proposal.run(
      (cancel) => explainer.commitMessage(
        text,
        style: style,
        shorter: shorter,
        italian: italian,
        cancelToken: cancel,
      ),
    );
  }

  // The files.

  void _put(Iterable<WorkingChange> which, bool inside) =>
      setState(() => _selection = _selection.put(which, inside));

  Future<void> _act(
    WorkingChange c,
    ChangeAction action,
    List<WorkingChange> visible,
    Map<String, FileStat> stats,
  ) async {
    switch (action) {
      case ChangeAction.preview:
        await showFilePreview(
          context,
          projectPath: _path,
          files: visible,
          index: visible.indexWhere((v) => v.path == c.path),
          stats: stats,
          isIn: (c) => _selection.isIn(c),
          onPut: (c, inside) => _put([c], inside),
        );
      case ChangeAction.only:
        setState(() => _selection = _selection.only(c));
      case ChangeAction.copyPath:
        final said = context.l10n.commonCopied;
        await Clipboard.setData(ClipboardData(text: c.path));
        if (mounted) setState(() => _notice = said);
      case ChangeAction.ignore:
        _ignore(c.path);
    }
  }

  void _ignore(String path, {bool folder = false}) {
    final o = ignoreFromNowOn(_path, path, folder: folder);
    setState(() {
      if (o is TravelRefused) {
        _error = o.reason;
      } else {
        _error = null;
        _notice = context.l10n.saveVIgnoredNow(path);
      }
    });
    _readAgain();
  }

  void _readAgain() {
    refreshHistory(ref, _path);
    ref.invalidate(changedFilesProvider((_path, 'HEAD', kWorkingTree)));
  }

  // GitHub.

  GithubDestination? get _destination =>
      ref.read(githubDestinationProvider(_path)).valueOrNull;

  void _renamed() {
    if (!mounted) return;
    setState(() => _created = null);
  }

  void _cameBack() {
    if (!_wentOut || _step != _Step.choose || !_github || _busy) return;
    final d = _destination;
    if (d?.state == DestinationState.noRepository && !(d?.canCreate ?? true)) {
      unawaited(_checkCreated());
    } else {
      _recheck();
    }
  }

  void _recheck() {
    ref.invalidate(ghAuthProvider);
    ref.invalidate(githubDestinationProvider(_path));
  }

  Future<void> _goOut(Uri uri) async {
    _wentOut = true;
    final failed = context.l10n.saveVCannotOpen('$uri');
    var ok = false;
    try {
      ok = await ref.read(githubOpenUrlProvider)(uri);
    } catch (_) {
      ok = false;
    }
    if (mounted) setState(() => _error = ok ? null : failed);
  }

  Future<void> _checkCreated() async {
    final d = _destination;
    if (d == null || d.login == null || _checking) return;
    final name = _repoName.text.trim();
    if (!isGithubNewRepoName(name)) return;
    setState(() => _checking = true);
    final made = await checkCreatedRepository(
      '${d.login}/$name',
      gh: ref.read(ghClientProvider),
      viaApp: d.viaApp,
      login: d.login,
      branch: d.branch,
    );
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (name == _repoName.text.trim()) _created = made;
    });
  }

  Future<void> _signIn() async {
    final note = await runGithubAppLogin(context, ref);
    if (!mounted) return;
    setState(() => _signInNote = note);
    _recheck();
  }

  Future<void> _connections() async {
    await Navigator.of(context).pushNamed(AppRoutes.connections);
    if (mounted) _recheck();
  }

  void _installApp() {
    final id = _destination?.installationId ?? _created?.installationId;
    unawaited(
      _goOut(
        Uri.parse(
          id == null ? kGithubAppInstallUrl : githubInstallationUrl(id),
        ),
      ),
    );
  }

  Future<void> _update() async {
    await showUpdate(context, _path);
    if (mounted) _readAgain();
  }

  /// Why «Anche su GitHub» cannot start now; null when it can.
  String? _blocked(GithubDestination? d, AheadBehind? ab) {
    final l10n = context.l10n;
    if (d == null) return l10n.ghReading;
    if (d.state == DestinationState.noRepository) {
      if (!isGithubNewRepoName(_repoName.text.trim())) {
        return l10n.saveVRepoNameBad;
      }
      if (!d.canCreate && _created?.state != DestinationState.ready) {
        return l10n.saveVFinishRepo;
      }
      return null;
    }
    if (!d.canPush) return l10n.saveVFinishGithub;
    if (d.branch == null) return l10n.saveVNoBranch;
    if ((ab?.behind ?? 0) > 0) return l10n.saveVBehind(ab!.behind);
    return null;
  }

  // Saving and publishing.

  Future<bool> _save() async {
    final what = _selection.toSave(stopFollowing: _stopFollowing);
    final o = await ref
        .read(saveAndUpdateProvider)
        .save(
          _path,
          what.paths,
          joinMessage(_title.text, _details.text),
          renamedFrom: what.renamedFrom,
          unfollow: what.unfollow,
        );
    if (!mounted) return false;
    if (o is TravelRefused) {
      setState(() => _error = o.reason);
      return false;
    }
    _dirty.value = false;
    _readAgain();
    return true;
  }

  Future<void> _go({required bool save}) async {
    if (_busy) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final d = _destination;
    _turn++;
    unawaited(_proposal.stop());
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      if (save && !await _save()) return;
      if (!mounted) return;
      if (!_github) {
        roomClose<void>(context);
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.historyVersionSaved)),
        );
        return;
      }
      await _askToPublish(d!);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Reads again what would leave, now that the version is saved, and shows
  /// it; or says why it cannot.
  Future<void> _askToPublish(GithubDestination d) async {
    final publisher = ref.read(historyPublisherProvider);
    final isNew = d.state == DestinationState.noRepository;
    final name = _repoName.text.trim();
    final made = _created?.state == DestinationState.ready ? _created : null;
    final facts = await publisher.inspect(_path, first: isNew);
    final refusal = isNew
        ? await publisher.publishRefusal(_path, name, facts)
        : publisher.pushRefusal(facts);
    if (!mounted) return;
    setState(() {
      _planned = d;
      if (refusal != null) {
        _result = PublishResult.failed(refusal);
        _plan = null;
        _step = _Step.done;
        return;
      }
      _plan = PublishPlan(
        facts: facts,
        repo: isNew
            ? made?.repo ?? '${d.login}/$name'
            : d.repo ?? facts.repo.host ?? 'origin',
        isPrivate: isNew
            ? made != null
                  ? made.isPrivate
                  : _private
            : d.isPrivate,
        isNew: isNew,
        login: d.login,
        prBase: d.canOpenPr ? d.defaultBranch : null,
        prNumber: d.pr?.number,
      );
      _step = _Step.confirm;
    });
  }

  Future<void> _publish() async {
    final plan = _plan;
    final d = _planned;
    if (plan == null || _busy) return;
    final l10n = context.l10n;
    setState(() => _busy = true);
    PublishResult result;
    try {
      result = await _send(plan, d);
    } catch (e) {
      result = PublishResult.failed(l10n.saveVUnexpected('$e'));
    }
    if (!mounted) return;
    _readAgain();
    setState(() {
      _busy = false;
      _result = result;
      _step = _Step.done;
    });
  }

  Future<PublishResult> _send(PublishPlan plan, GithubDestination? d) async {
    final publisher = ref.read(historyPublisherProvider);
    final branch = plan.facts.branch;
    final byHand = _created?.state == DestinationState.ready;
    // A second try after the repository was made and the push was not:
    // `origin` is there already, only the push is missing.
    final connected =
        !plan.isNew ||
        (await publisher.inspect(_path, first: false)).repo.hasOrigin;
    var r = connected
        ? await publisher.push(_path, branch)
        : byHand
        ? await publisher.connect(_path, plan.repo)
        : (d?.viaApp ?? false)
        ? await publisher.publishThroughApi(
            _path,
            plan.repo.split('/').last,
            branch,
            owner: plan.login!,
            private: plan.isPrivate!,
          )
        : await publisher.publish(
            _path,
            plan.repo.split('/').last,
            private: plan.isPrivate!,
          );
    if (r.ok && byHand && !connected) r = await publisher.push(_path, branch);
    if (!r.ok) return PublishResult.failed(explainPushFailure(r.stderr));

    final onGithub = isGithubRepoName(plan.repo);
    Uri? page;
    if (onGithub) {
      page = Uri(
        scheme: 'https',
        host: 'github.com',
        pathSegments: [
          ...plan.repo.split('/'),
          if (!plan.isNew) ...['tree', ...branch.split('/')],
        ],
      );
    }
    Uri? pr = d?.pr == null ? null : Uri.tryParse(d!.pr!.url);
    String? note;
    if (_openPr && plan.prBase != null && plan.facts.commits.isNotEmpty) {
      final commits = plan.facts.commits;
      final made = await publisher.openPullRequest(
        _path,
        plan.repo,
        head: branch,
        base: plan.prBase!,
        title: commits.first.subject.isEmpty ? branch : commits.first.subject,
        body: [for (final c in commits.reversed) '- ${c.subject}'].join('\n'),
      );
      if (made.url != null) {
        pr = Uri.parse(made.url!);
      } else if (mounted) {
        note = context.l10n.saveVPrFailed(made.error ?? '');
      }
    }
    return PublishResult.ok(url: page, prUrl: pr, note: note);
  }

  void _notNow() {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final text = context.l10n.historySavedNotPublished;
    roomClose<void>(context);
    messenger?.showSnackBar(SnackBar(content: Text(text)));
  }

  // The dialog.

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      if (_step == _Step.choose)
        primaryActivator(LogicalKeyboardKey.keyF): _search.requestFocus,
    },
    // The shortcuts work from the start, before anything is clicked.
    child: Focus(
      autofocus: true,
      skipTraversal: true,
      child: switch (_step) {
        _Step.choose => _choose(),
        _Step.confirm => _confirm(),
        _Step.done => _done(),
      },
    ),
  );

  Widget _choose() {
    final l10n = context.l10n;
    final read = ref.watch(workingChangesProvider(_path));
    final changes = read.valueOrNull ?? const <WorkingChange>[];
    final stats = {
      for (final s
          in ref
                  .watch(changedFilesProvider((_path, 'HEAD', kWorkingTree)))
                  .valueOrNull ??
              const <FileStat>[])
        s.path: s,
    };
    final ab = ref.watch(aheadBehindProvider(_path)).valueOrNull;
    final branch = ref.watch(headBranchProvider(_path)).valueOrNull;
    // Read from the start: the state is on the card before it is chosen.
    final destination = ref.watch(githubDestinationProvider(_path));
    _selection = _selection.over(changes);
    if (!_asked && _selection.chosen.isNotEmpty) {
      _asked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_typed) unawaited(_propose());
      });
    }

    final what = _selection.toSave(stopFollowing: _stopFollowing);
    final something = what.paths.isNotEmpty || what.unfollow.isNotEmpty;
    // Nothing to save, and versions that never left: only publishing.
    final onlyPublish = _github && !something && (ab?.ahead ?? 0) > 0;
    final named = _title.text.trim().isNotEmpty;
    final why = _busy
        ? l10n.saveVWorking
        : !something && !onlyPublish
        ? l10n.saveVPickOne
        : something && _writing
        ? l10n.historyWritingMessage
        : something && !named
        ? l10n.saveVNameMissing
        : _github
        ? _blocked(destination.valueOrNull, ab)
        : null;
    void start() => unawaited(_go(save: something));

    final list = ChangeListView(
      selection: _selection,
      stats: stats,
      stopFollowing: _stopFollowing,
      enabled: !_busy,
      searchFocus: _search,
      onPut: _put,
      onStopFollowing: (v) => setState(() => _stopFollowing = v),
      onAction: (c, action, visible) =>
          unawaited(_act(c, action, visible, stats)),
      onFolderIgnore: (folder) => _ignore(folder, folder: true),
    );
    final side = Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!onlyPublish) ...[
            _heading(l10n.saveVNameTitle),
            MessageSection(
              title: _title,
              details: _details,
              writing: _writing,
              silent:
                  !_typed && _proposal.current.status == ExplainStatus.failed,
              enabled: !_busy,
              onTyped: _onTyped,
              onRewrite: _selection.chosen.isEmpty
                  ? null
                  : ({bool shorter = false, bool italian = false}) =>
                        unawaited(_propose(shorter: shorter, italian: italian)),
              onStop: () {
                _turn++;
                setState(() => _preparing = false);
                unawaited(_proposal.stop());
              },
              onRestore: _before == null ? null : _restore,
              onSubmit: () {
                if (why == null) start();
              },
            ),
            const SizedBox(height: 20),
          ],
          _heading(l10n.saveVWhereTitle),
          DestinationCard(
            github: _github,
            onGithub: (v) => setState(() {
              _github = v;
              _error = null;
            }),
            destination: destination.valueOrNull,
            created: _created,
            checking: _checking,
            aheadBehind: ab,
            name: _repoName,
            private: _private,
            onPrivate: (v) => setState(() => _private = v),
            signInNote: _signInNote,
            enabled: !_busy,
            onSignIn: () => unawaited(_signIn()),
            onConnections: () => unawaited(_connections()),
            onInstallApp: _installApp,
            onCreateOnGithub: () => unawaited(
              _goOut(
                newRepositoryUrl(_repoName.text.trim(), private: _private),
              ),
            ),
            onCheckCreated: () => unawaited(_checkCreated()),
            onRecheck: _recheck,
            onUpdate: () => unawaited(_update()),
          ),
        ],
      ),
    );

    return RoomDialog(
      key: const ValueKey('hist.save.choose'),
      closeKey: const ValueKey('hist.save.close'),
      title: l10n.historySaveVersion,
      subtitle: [
        p.basename(p.normalize(_path)),
        if (branch != null) l10n.saveVOnBranch(branch),
      ].join(' · '),
      icon: AppIcons.gitBranch,
      size: RoomDialogSize.gallery,
      maxHeight: 780,
      tight: true,
      dirty: _dirty,
      discardMessage: l10n.saveVDiscard,
      locked: _busy,
      autoFocus: false,
      top: _error == null && _notice == null ? null : _banner(l10n),
      body: const [],
      panel: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth >= 820) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: list),
                VerticalDivider(width: 1, color: kLine),
                SizedBox(
                  width: (box.maxWidth * 0.44).clamp(360, 470),
                  child: _scrolling(side),
                ),
              ],
            );
          }
          return _scrolling(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The list scrolls by itself: the name and the place are
                // never at the end of three hundred files.
                SizedBox(
                  height: (box.maxHeight * 0.55).clamp(220, 420),
                  child: list,
                ),
                Divider(height: 1, color: kLine),
                side,
              ],
            ),
          );
        },
      ),
      cancel: RoomAction(
        key: const ValueKey('hist.save.cancel'),
        label: l10n.commonCancel,
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('hist.save.ok'),
        label: _busy
            ? l10n.saveVWorking
            : onlyPublish
            ? l10n.saveVPublishEllipsis
            : _github
            ? l10n.saveVSaveThenPublish
            : l10n.historySaveVersion,
        icon: _github ? AppIcons.chevronRight : AppIcons.check,
        tone: RoomActionTone.primary,
        why: why,
        onPressed: why == null ? start : null,
      ),
    );
  }

  Widget _scrolling(Widget child) => Scrollbar(
    controller: _scroll,
    child: SingleChildScrollView(controller: _scroll, child: child),
  );

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: const TextStyle(
          color: kText,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );

  Widget _banner(AppLocalizations l10n) {
    final bad = _error != null;
    final color = bad ? HudTheme.danger : HudTheme.ok;
    return Container(
      key: ValueKey(bad ? 'hist.save.error' : 'hist.save.notice'),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(
            bad ? AppIcons.warning : AppIcons.checkCircle,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _error ?? _notice!,
              style: const TextStyle(color: kText, fontSize: 13, height: 1.35),
            ),
          ),
          IconButton(
            tooltip: l10n.commonClose,
            visualDensity: VisualDensity.compact,
            icon: const Icon(AppIcons.close, size: 14),
            onPressed: () => setState(() => _error = _notice = null),
          ),
        ],
      ),
    );
  }

  Widget _confirm() {
    final l10n = context.l10n;
    return RoomDialog(
      key: const ValueKey('hist.save.confirm'),
      closeKey: const ValueKey('hist.save.close'),
      title: l10n.historyPublishTitle,
      subtitle: l10n.saveVAlreadySafe,
      icon: AppIcons.gitBranch,
      size: RoomDialogSize.wide,
      maxHeight: 700,
      locked: _busy,
      autoFocus: false,
      // Going outside is only ever its own button.
      ctrlEnter: false,
      body: [
        PublishStep(
          plan: _plan!,
          openPr: _openPr,
          onOpenPr: _busy ? null : (v) => setState(() => _openPr = v),
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('hist.publish.notNow'),
        label: l10n.historyNotNow,
        onPressed: _busy ? null : _notNow,
      ),
      primary: RoomAction(
        key: const ValueKey('hist.publish.confirm'),
        label: _busy ? l10n.saveVPublishing : l10n.historyPublish,
        icon: AppIcons.upload,
        tone: RoomActionTone.primary,
        onPressed: _busy ? null : () => unawaited(_publish()),
      ),
    );
  }

  Widget _done() {
    final l10n = context.l10n;
    final r = _result!;
    return RoomDialog(
      key: const ValueKey('hist.save.done'),
      closeKey: const ValueKey('hist.save.close'),
      title: r.ok ? l10n.saveVDoneTitle : l10n.saveVNotSentTitle,
      icon: AppIcons.gitBranch,
      size: RoomDialogSize.wide,
      body: [
        ResultStep(
          result: r,
          repo: _plan?.repo,
          onOpen: (uri) => unawaited(_goOut(uri)),
        ),
      ],
      leading: [
        if (!r.ok && _plan != null)
          RoomAction(
            key: const ValueKey('hist.publish.retry'),
            label: l10n.commonRetry,
            icon: AppIcons.refresh,
            // Back to the question: a second try is a second yes.
            onPressed: () => setState(() => _step = _Step.confirm),
          ),
      ],
      cancel: RoomAction(
        key: const ValueKey('hist.save.finish'),
        label: l10n.commonClose,
        onPressed: () => Navigator.of(context).pop(),
      ),
    );
  }
}
