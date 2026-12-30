import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../../connections/google/google_parts.dart'
    show GoogleNotice, googleMuted;
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../research/notebooklm_client.dart';
import '../../research/project_research_link.dart';
import '../../research/project_sources_service.dart';
import '../../research/research_providers.dart';
import '../../services/agentic_runner.dart'
    show AgentRunCancelled, CancellationSignal;
import '../chat/markdown_text.dart';
import 'notebook_access.dart';

/// The system's «open files» for the notebook: the paths, none when the
/// person closes it. A seam for the tests.
final notebookPickFilesProvider =
    Provider<Future<List<String>> Function(String title)>(
      (_) => (title) async {
        final result = await FilePicker.platform.pickFiles(
          dialogTitle: title,
          type: FileType.custom,
          allowedExtensions: kNotebookFileTypes.keys.toList(),
          allowMultiple: true,
          withData: false,
        );
        return [for (final f in result?.files ?? const []) ?f.path];
      },
    );

/// NotebookLM in the project's sources, per project and opt-in: the link to
/// a notebook, or the way to make one; then sending it sources and files and
/// asking it. Nothing is asked to Google until the person presses something.
class ProjectNotebookSection extends ConsumerStatefulWidget {
  const ProjectNotebookSection({
    super.key,
    required this.projectPath,
    required this.service,
    required this.links,
    required this.openAddress,
    this.onLinked,
  });

  final String projectPath;

  /// The project was linked to a notebook, or the link taken away.
  final VoidCallback? onLinked;
  final ProjectSourcesService service;
  final ProjectResearchLinkService links;

  /// Opens a page in the browser, and says so when it cannot.
  final Future<void> Function(Uri? url) openAddress;

  @override
  ConsumerState<ProjectNotebookSection> createState() =>
      _ProjectNotebookSectionState();
}

class _ProjectNotebookSectionState
    extends ConsumerState<ProjectNotebookSection> {
  late ResearchLink? _link = widget.links.read(widget.projectPath);

  /// What the notebook holds, as last read; null until then.
  List<NlmSource>? _held;

  /// What is being done, null when nothing is.
  String? _doing;

  /// How the last thing went.
  String? _done;
  List<String> _refused = const [];
  NlmException? _problem;

  /// Stops what is still running when the panel goes away.
  CancellationSignal _running = CancellationSignal();

  @override
  void dispose() {
    _running.cancel();
    super.dispose();
  }

  Future<void> _linkNotebook() async {
    final link = await showRoomDialog<ResearchLink>(
      context,
      builder: (_) => _NotebookLinkDialog(
        newTitle: 'BrainiacPlus · ${p.basename(widget.projectPath)}',
      ),
    );
    if (link == null || !mounted) return;
    final saved = widget.links.save(widget.projectPath, link);
    setState(() {
      _forget();
      _link = widget.links.read(widget.projectPath);
      if (!saved) {
        _problem = NlmException(
          NlmFailure.failed,
          context.l10n.srcCantSaveLink,
        );
      }
    });
    widget.onLinked?.call();
  }

  void _unlink() {
    _running.cancel();
    widget.links.clear(widget.projectPath);
    setState(() {
      _forget();
      _link = widget.links.read(widget.projectPath);
    });
    widget.onLinked?.call();
  }

  void _forget() {
    _held = null;
    _doing = null;
    _done = null;
    _refused = const [];
    _problem = null;
  }

  /// Runs [work], one at a time, with what it says while it goes; a failure
  /// stays in the card with its way out.
  Future<void> _run(
    String doing,
    Future<void> Function(NotebookLmClient client, CancellationSignal signal)
    work,
  ) async {
    if (_doing != null) return;
    final signal = _running = CancellationSignal();
    setState(() {
      _doing = doing;
      _done = null;
      _refused = const [];
      _problem = null;
    });
    NlmException? problem;
    try {
      await work(ref.read(notebookLmClientProvider), signal);
    } on AgentRunCancelled {
      return;
    } on NlmException catch (e) {
      problem = e;
    } catch (e) {
      if (mounted) {
        problem = NlmException(
          NlmFailure.failed,
          context.l10n.srcNotAnswering('$e'),
        );
      }
    }
    if (!mounted || signal.isCancelled) return;
    setState(() {
      _doing = null;
      _problem = problem;
    });
  }

  void _show(CancellationSignal signal, VoidCallback change) {
    if (mounted && !signal.isCancelled) setState(change);
  }

  /// Follows NotebookLM while it reads what it was just given. The work is
  /// done by then: a reading that fails is not a problem of the sending.
  Future<void> _follow(String id, CancellationSignal signal) async {
    _show(signal, () => _doing = null);
    try {
      await ref
          .read(notebookLmClientProvider)
          .settle(
            id,
            onRead: (now) => _show(signal, () => _held = now),
            signal: signal,
          );
    } on NlmException {
      return;
    } on AgentRunCancelled {
      return;
    }
  }

  Future<void> _refresh(ResearchLink link) =>
      _run(context.l10n.srcReadingNotebooks, (client, signal) async {
        final now = await client.sources(link.notebookId, signal: signal);
        _show(signal, () => _held = now);
      });

  /// The provider of what a NotebookLM answer registered as a source.
  static const _notebookProvider = 'notebooklm';

  /// Hands the registry's pages to the notebook. Left out: addresses of this
  /// machine or of the local network ([isPublicWebUrl]), and what came out of
  /// the notebook itself (`provider == 'notebooklm'`): sending those back
  /// would only grow it with its own answers. The message counts both sides.
  Future<void> _sendSources(ResearchLink link) async {
    final t = context.l10n;
    // What is on disk now: an agent run may have added sources meanwhile.
    final sendable = <String>[];
    var local = 0;
    var own = 0;
    for (final source in widget.service.list(widget.projectPath)) {
      if (source.provider == _notebookProvider) {
        own++;
      } else if (isPublicWebUrl(source.url)) {
        sendable.add(source.url);
      } else {
        local++;
      }
    }
    if (sendable.isEmpty) {
      setState(() {
        _problem = null;
        _refused = const [];
        _done = local + own == 0
            ? t.srcNothingToSend
            : t.srcNothingToSendWhy(_nothingSent(local, own, t));
      });
      return;
    }
    await _run(t.srcSending, (client, signal) async {
      final sent = await client.addUrls(
        link.notebookId,
        sendable,
        signal: signal,
      );
      _show(signal, () {
        _done = [
          if (sent.added > 0 || sent.already + sent.refused.length == 0)
            t.srcSent(sent.added),
          if (sent.already > 0) t.srcAlready(sent.already),
          if (sent.refused.isNotEmpty) t.srcRefused(sent.refused.length),
          if (local + own > 0)
            '${local + own} ${_skippedBecause(local, own, t)}',
        ].join(', ');
        _refused = [
          for (final r in sent.refused)
            '${Uri.tryParse(r.url)?.host ?? r.url}: ${r.reason}',
        ];
      });
      if (sent.added > 0) unawaited(_follow(link.notebookId, signal));
    });
  }

  static String _skippedBecause(int local, int own, AppLocalizations t) {
    final n = local + own;
    if (own == 0) return t.srcSkippedLocal(n);
    if (local == 0) return t.srcSkippedOwn(n);
    return t.srcSkippedBoth;
  }

  static String _nothingSent(int local, int own, AppLocalizations t) {
    final n = local + own;
    if (own == 0) return t.srcNothingLocal(n);
    if (local == 0) return t.srcNothingOwn(n);
    return t.srcNothingBoth('$n');
  }

  Future<void> _addFiles(ResearchLink link) async {
    final t = context.l10n;
    final paths = await ref.read(notebookPickFilesProvider)(t.srcPickFiles);
    if (paths.isEmpty || !mounted) return;
    await _run(t.srcSending, (client, signal) async {
      var sent = 0;
      final refused = <String>[];
      void tell() => _show(signal, () {
        _done = [
          if (sent > 0) t.srcFilesSent(sent),
          if (refused.isNotEmpty) t.srcRefused(refused.length),
        ].join(', ');
        _refused = [...refused];
      });
      for (final (i, path) in paths.indexed) {
        _show(
          signal,
          () =>
              _doing = t.srcFileSending(p.basename(path), i + 1, paths.length),
        );
        try {
          await client.addFile(link.notebookId, path, signal: signal);
          sent++;
        } on NlmException catch (e) {
          if (e.failure.endsEverything || e.failure == NlmFailure.notFound) {
            if (sent > 0) tell();
            rethrow;
          }
          refused.add(e.message);
        }
      }
      tell();
      if (sent > 0) unawaited(_follow(link.notebookId, signal));
    });
  }

  void _ask(ResearchLink link) => unawaited(
    showRoomDialog<void>(
      context,
      builder: (_) => _AskNotebookDialog(
        link: link,
        name: _nameOf(link),
        openAddress: widget.openAddress,
      ),
    ),
  );

  Future<void> _signInAgain() async {
    if (await showNotebookSignIn(context) && mounted) {
      setState(() => _problem = null);
    }
  }

  static String _nameOf(ResearchLink link) =>
      link.notebookTitle.isEmpty ? link.notebookId : link.notebookTitle;

  @override
  Widget build(BuildContext context) {
    final link = _link;
    return link == null ? _unlinked() : _linked(link);
  }

  static final _quiet = TextStyle(
    color: GlassInk.soft,
    fontSize: 12,
    height: 1.4,
  );

  /// What it does here, then the way in. The name and the sign are the
  /// panel's own, right above.
  Widget _unlinked() {
    final t = context.l10n;
    return GlassSection(
      tone: KitTone.going,
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (icon, words) in [
            (AppIcons.chat, t.srcCanAsk),
            (AppIcons.upload, t.srcCanSend),
            (AppIcons.filePlus, t.srcCanFiles),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(icon, size: 16, color: GlassInk.going),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      words,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 5),
          GlassButton(
            key: const Key('nlm-link'),
            label: t.srcLinkNotebook,
            icon: AppIcons.plug,
            primary: true,
            onPressed: _linkNotebook,
          ),
          const SizedBox(height: 10),
          Text(t.srcPrivacy, style: _quiet),
        ],
      ),
    );
  }

  Widget _linked(ResearchLink link) {
    final t = context.l10n;
    final busy = _doing != null;
    final problem = _problem;
    final fix = problem == null
        ? null
        : notebookFix(context, ref, problem.failure, signIn: _signInAgain);
    return GlassTile(
      titleWidget: Text(
        _nameOf(link),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            ['Gemini Notebook', ?_heldWords(t)].join(' · '),
            key: const Key('nlm-held'),
            style: _quiet,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GlassButton(
                key: const Key('nlm-ask'),
                label: t.srcAsk,
                icon: AppIcons.chat,
                primary: true,
                onPressed: () => _ask(link),
              ),
              GlassButton(
                key: const Key('nlm-send'),
                label: t.srcSendToNotebook,
                icon: AppIcons.upload,
                onPressed: busy ? null : () => _sendSources(link),
              ),
              GlassButton(
                key: const Key('nlm-file'),
                label: t.srcAddFile,
                icon: AppIcons.filePlus,
                onPressed: busy ? null : () => _addFiles(link),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: const Key('nlm-refresh'),
                    tooltip: t.srcNbRefresh,
                    onPressed: busy ? null : () => _refresh(link),
                    icon: const Icon(AppIcons.refresh, size: 17),
                  ),
                  IconButton(
                    key: const Key('nlm-open'),
                    tooltip: t.srcOpenInBrowser,
                    onPressed: () => widget.openAddress(
                      Uri.tryParse(
                        NotebookLmClient.notebookUrl(link.notebookId),
                      ),
                    ),
                    icon: const Icon(AppIcons.externalLink, size: 17),
                  ),
                  IconButton(
                    key: const Key('nlm-unlink'),
                    tooltip: t.srcUnlink,
                    onPressed: _unlink,
                    icon: const Icon(AppIcons.unlink, size: 17),
                  ),
                ],
              ),
            ],
          ),
          if (_doing case final doing?) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const SizedBox.square(
                  dimension: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(doing, style: _quiet)),
              ],
            ),
          ],
          if (_done case final done?) ...[
            const SizedBox(height: 8),
            Text(
              done,
              key: const Key('nlm-done'),
              style: const TextStyle(fontSize: 12),
            ),
            for (final line in _refused.take(3)) Text(line, style: _quiet),
          ],
          if (problem != null) ...[
            const SizedBox(height: 8),
            Text(
              problem.message,
              key: const Key('nlm-problem'),
              style: const TextStyle(color: GlassInk.warn, fontSize: 12.5),
            ),
            if (fix != null)
              Padding(padding: const EdgeInsets.only(top: 6), child: fix),
          ],
        ],
      ),
    );
  }

  /// «12 fonti, 1 in lettura», null until the notebook was read.
  String? _heldWords(AppLocalizations t) {
    final held = _held;
    if (held == null) return null;
    int count(NlmSourceState s) => held.where((e) => e.state == s).length;
    final reading = count(NlmSourceState.reading);
    final failed = count(NlmSourceState.failed);
    return [
      t.srcNbSources(held.length),
      if (reading > 0) t.srcNbReading(reading),
      if (failed > 0) t.srcNbFailed(failed),
    ].join(', ');
  }
}

/// «Collega NotebookLM»: the sign-in when it is missing, then the notebook
/// of this project — a new one named after the folder, or one that exists.
/// Pops with the [ResearchLink], or null on cancel. The notebook is made
/// here, so a failure stays in the dialog where it can be retried.
class _NotebookLinkDialog extends ConsumerStatefulWidget {
  const _NotebookLinkDialog({required this.newTitle});

  /// The title a new notebook gets.
  final String newTitle;

  @override
  ConsumerState<_NotebookLinkDialog> createState() =>
      _NotebookLinkDialogState();
}

class _NotebookLinkDialogState extends ConsumerState<_NotebookLinkDialog> {
  /// More notebooks than this get a search field.
  static const _searchFrom = 6;

  late bool _signedIn = notebookSignedIn(ref);
  final _find = TextEditingController();
  List<NlmNotebook>? _notebooks;
  NlmException? _problem;

  /// The notebook chosen, null for a new one.
  String? _choice;
  bool _busy = false;

  NotebookLmClient get _client => ref.read(notebookLmClientProvider);

  @override
  void initState() {
    super.initState();
    if (_signedIn) _load();
  }

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _notebooks = null;
      _problem = null;
    });
    await _try(() async {
      final list = await _client.listNotebooks();
      if (mounted) setState(() => _notebooks = list);
    });
  }

  Future<void> _try(Future<void> Function() work) async {
    NlmException? problem;
    try {
      await work();
    } on NlmException catch (e) {
      problem = e;
    } catch (e) {
      if (mounted) {
        problem = NlmException(
          NlmFailure.failed,
          context.l10n.srcNotAnswering('$e'),
        );
      }
    }
    if (mounted && problem != null) setState(() => _problem = problem);
  }

  Future<void> _confirm() async {
    final list = _notebooks;
    if (list == null) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    await _try(() async {
      final nb = _choice == null
          ? await _client.createNotebook(widget.newTitle)
          : list.firstWhere((n) => n.id == _choice);
      if (!mounted) return;
      Navigator.of(context).pop(
        ResearchLink(
          notebookId: nb.id,
          notebookTitle: nb.title.isEmpty ? nb.id : nb.title,
        ),
      );
    });
    if (mounted) setState(() => _busy = false);
  }

  void _signInAgain() => setState(() {
    _signedIn = false;
    _problem = null;
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return RoomDialog(
      key: const Key('nlm-link-dialog'),
      title: t.srcLinkNotebook,
      subtitle: _signedIn ? t.srcChoose : null,
      size: RoomDialogSize.wide,
      maxHeight: 640,
      // A notebook being made must end up linked.
      locked: _busy,
      autoFocus: false,
      body: [
        if (_signedIn)
          ..._chooser(t)
        else ...[
          Text(t.srcNbWhat, style: googleMuted()),
          const SizedBox(height: 14),
          NotebookAccessSteps(
            onSignedIn: () {
              setState(() => _signedIn = true);
              _load();
            },
          ),
        ],
        const SizedBox(height: 14),
        Text(t.srcPrivacy, style: googleMuted(12)),
      ],
      cancel: RoomAction(
        key: const Key('nlm-link-cancel'),
        label: t.commonCancel,
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
      ),
      primary: _signedIn
          ? RoomAction(
              key: const Key('nlm-link-confirm'),
              label: t.srcLink,
              tone: RoomActionTone.primary,
              onPressed: _notebooks != null && !_busy ? _confirm : null,
            )
          : null,
    );
  }

  List<Widget> _chooser(AppLocalizations t) {
    final list = _notebooks;
    final problem = _problem;
    final words = _find.text.trim().toLowerCase();
    return [
      if (problem != null) ...[
        GoogleNotice(
          key: const Key('nlm-link-problem'),
          tone: HudTheme.amber,
          title: problem.message,
          actions: [
            ?notebookFix(context, ref, problem.failure, signIn: _signInAgain),
            if (list == null)
              TextButton(
                key: const Key('nlm-retry'),
                onPressed: _load,
                child: Text(t.commonRetry),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ] else if (list == null)
        Row(
          children: [
            const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(t.srcReadingNotebooks, style: googleMuted())),
          ],
        ),
      if (list != null) ...[
        _row(null, t.srcCreateNotebook(widget.newTitle), AppIcons.add),
        if (list.length > _searchFrom)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: TextField(
              key: const Key('nlm-find'),
              controller: _find,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: t.srcFind,
                prefixIcon: const Icon(AppIcons.search, size: 16),
                isDense: true,
              ),
            ),
          ),
        for (final nb in list)
          if (nb.title.toLowerCase().contains(words) || nb.id == _choice)
            _row(nb.id, nb.title.isEmpty ? nb.id : nb.title, null),
      ],
    ];
  }

  Widget _row(String? id, String title, IconData? icon) {
    final on = _choice == id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        selected: on,
        inMutuallyExclusiveGroup: true,
        child: Material(
          color: on
              ? HudTheme.violet.withValues(alpha: 0.28)
              : Colors.white.withValues(alpha: 0.05),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: on
                  ? HudTheme.violetSoft
                  : Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: InkWell(
            key: Key('nlm-notebook-${id ?? 'new'}'),
            borderRadius: BorderRadius.circular(8),
            onTap: _busy ? null : () => setState(() => _choice = id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  if (icon != null)
                    SizedBox.square(
                      dimension: 24,
                      child: Icon(icon, size: 16, color: Colors.white),
                    )
                  else
                    const NotebookMark(size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                  if (on)
                    const Icon(AppIcons.check, size: 16, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// «Chiedi al notebook»: a question, and NotebookLM's answer with the number
/// of the source beside what it takes from it. The newest is on top; they
/// last as long as the dialog.
class _AskNotebookDialog extends ConsumerStatefulWidget {
  const _AskNotebookDialog({
    required this.link,
    required this.name,
    required this.openAddress,
  });

  final ResearchLink link;
  final String name;
  final Future<void> Function(Uri? url) openAddress;

  @override
  ConsumerState<_AskNotebookDialog> createState() => _AskNotebookDialogState();
}

class _AskNotebookDialogState extends ConsumerState<_AskNotebookDialog> {
  final _question = TextEditingController();
  final _answers = <({String question, NlmAnswer answer})>[];
  final _signal = CancellationSignal();
  String? _asking;
  NlmException? _problem;

  /// The answer just copied.
  int? _copied;

  @override
  void dispose() {
    _signal.cancel();
    _question.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    final question = _question.text.trim();
    if (question.isEmpty || _asking != null) return;
    setState(() {
      _asking = question;
      _problem = null;
      _copied = null;
    });
    NlmAnswer? answer;
    NlmException? problem;
    try {
      answer = await ref
          .read(notebookLmClientProvider)
          .query(widget.link.notebookId, question, signal: _signal);
    } on AgentRunCancelled {
      return;
    } on NlmException catch (e) {
      problem = e;
    } catch (e) {
      if (mounted) {
        problem = NlmException(
          NlmFailure.failed,
          context.l10n.srcNotAnswering('$e'),
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _asking = null;
      _problem = problem;
      if (answer != null) {
        _answers.insert(0, (question: question, answer: answer));
        // What failed stays written, to be tried again.
        _question.clear();
      }
    });
  }

  Future<void> _signIn() async {
    if (await showNotebookSignIn(context) && mounted) {
      setState(() => _problem = null);
    }
  }

  Future<void> _copy(int i) async {
    final a = _answers[i].answer;
    final sources = [
      for (final (n, r) in a.references.indexed)
        '[${n + 1}] ${[if (r.title.isNotEmpty) r.title, ?r.url].join(' · ')}',
    ];
    try {
      await Clipboard.setData(
        ClipboardData(
          text: [
            a.withMarks,
            if (sources.isNotEmpty) '',
            ...sources,
          ].join('\n'),
        ),
      );
    } on PlatformException {
      return;
    }
    if (mounted) setState(() => _copied = i);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final problem = _problem;
    return RoomDialog(
      key: const Key('nlm-ask-dialog'),
      title: t.srcAskTitle(roomName(widget.name)),
      size: RoomDialogSize.wide,
      maxHeight: 720,
      body: [
        TextField(
          key: const Key('nlm-question'),
          controller: _question,
          minLines: 1,
          maxLines: 5,
          maxLength: 10000,
          buildCounter:
              (_, {required currentLength, required isFocused, maxLength}) =>
                  null,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _ask(),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(hintText: t.srcAskHint),
        ),
        const SizedBox(height: 8),
        Text(t.srcAskNote, style: googleMuted(12)),
        if (_asking != null) ...[
          const SizedBox(height: 14),
          GoogleNotice(
            key: const Key('nlm-asking'),
            tone: HudTheme.violetSoft,
            busy: true,
            title: t.srcAskBusy,
          ),
        ],
        if (problem != null) ...[
          const SizedBox(height: 14),
          GoogleNotice(
            key: const Key('nlm-ask-problem'),
            tone: HudTheme.amber,
            title: problem.message,
            actions: [
              ?notebookFix(context, ref, problem.failure, signIn: _signIn),
            ],
          ),
        ],
        for (final (i, a) in _answers.indexed) ...[
          const SizedBox(height: 18),
          _answer(t, i, a.question, a.answer),
        ],
      ],
      cancel: RoomAction(
        key: const Key('nlm-ask-close'),
        label: t.commonClose,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const Key('nlm-ask-send'),
        label: t.srcAsk,
        icon: AppIcons.send,
        tone: RoomActionTone.primary,
        onPressed: _asking != null || _question.text.trim().isEmpty
            ? null
            : _ask,
      ),
    );
  }

  Widget _answer(AppLocalizations t, int i, String question, NlmAnswer a) =>
      Column(
        key: Key('nlm-answer-$i'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  question,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                key: Key('nlm-copy-$i'),
                tooltip: _copied == i ? t.commonCopied : t.srcAskCopy,
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                onPressed: () => _copy(i),
                icon: Icon(_copied == i ? AppIcons.check : AppIcons.copy),
              ),
            ],
          ),
          const SizedBox(height: 6),
          MarkdownText(a.withMarks, fontSize: 13.5, artifacts: false),
          if (a.references.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(t.srcAskSources, style: googleMuted(12)),
            const SizedBox(height: 6),
            for (final (n, r) in a.references.indexed) _reference(i, n, r),
          ],
        ],
      );

  Widget _reference(int answer, int n, NlmReference r) {
    final url = r.url == null ? null : Uri.tryParse(r.url!);
    final web = url != null && (url.scheme == 'https' || url.scheme == 'http');
    final title = r.title.isEmpty ? (url?.host ?? r.sourceId) : r.title;
    return InkWell(
      key: Key('nlm-ref-$answer-$n'),
      borderRadius: BorderRadius.circular(6),
      onTap: web ? () => widget.openAddress(url) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
        child: Row(
          children: [
            Text('[${n + 1}]', style: googleMuted(12)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
              ),
            ),
            if (web)
              Icon(
                AppIcons.externalLink,
                size: 13,
                color: Colors.white.withValues(alpha: 0.66),
              ),
          ],
        ),
      ),
    );
  }
}
