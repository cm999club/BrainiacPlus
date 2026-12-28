import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../research/notebooklm_client.dart';
import '../../research/project_research_link.dart';
import '../../research/project_sources_service.dart';
import '../../research/web_fetch.dart';
import 'panel_chrome.dart';

/// The project's web sources: the ones proposals cite and the ones added by
/// hand, kept in `.brainiac/sources.json`. Frame-less: lives inside a docked
/// or floating panel that supplies the title bar.
class ProjectSourcesPanel extends StatefulWidget {
  final String projectPath;
  final ProjectSourcesService service;

  /// Title of the page at a URL the user adds. Defaults to fetching the page;
  /// any failure (or an empty title) falls back to the host. Injected in
  /// tests so they never touch the network.
  final Future<String> Function(String url)? fetchTitle;

  /// Opens a page in the browser; true when it was launched. Defaults to
  /// `launchUrl`. Injected in tests.
  final Future<bool> Function(Uri url)? openUrl;

  /// The project's link to a NotebookLM notebook (`.brainiac/research.json`).
  final ProjectResearchLinkService links;

  /// The `nlm` CLI behind «Collega NotebookLM» and «Invia fonti al notebook».
  /// Defaults to the real one, made when first needed. Injected in tests.
  final NotebookLmClient? notebookClient;

  const ProjectSourcesPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectSourcesService(),
    this.fetchTitle,
    this.openUrl,
    this.links = const ProjectResearchLinkService(),
    this.notebookClient,
  });

  @override
  State<ProjectSourcesPanel> createState() => _ProjectSourcesPanelState();
}

class _ProjectSourcesPanelState extends State<ProjectSourcesPanel> {
  late List<ProjectSource> _sources;
  late ResearchLink? _link;
  NotebookLmClient? _client;
  final _address = TextEditingController();
  final _search = TextEditingController();
  bool _invalid = false;
  bool _adding = false;

  /// The source just taken away, and where it was.
  ({ProjectSource source, int at})? _removed;

  static const _worthSearching = 8;
  bool _sending = false;

  NotebookLmClient get _nlm =>
      widget.notebookClient ?? (_client ??= NotebookLmClient());

  @override
  void initState() {
    super.initState();
    _sources = widget.service.list(widget.projectPath);
    _link = widget.links.read(widget.projectPath);
    _search.addListener(() => setState(() {}));
    _address.addListener(() {
      if (_invalid) setState(() => _invalid = false);
    });
  }

  @override
  void dispose() {
    _address.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Re-reads the file: what the panel shows is what is on disk, also when
  /// a write failed or an agent run added sources meanwhile.
  void _reload() {
    if (!mounted) return;
    setState(() => _sources = widget.service.list(widget.projectPath));
  }

  void _remove(ProjectSource source) {
    final at = _sources.indexOf(source);
    if (widget.service.remove(widget.projectPath, source.id)) {
      _removed = (source: source, at: at);
    }
    _reload();
  }

  void _restore() {
    final removed = _removed;
    if (removed == null) return;
    widget.service.restore(widget.projectPath, removed.source, at: removed.at);
    _removed = null;
    _reload();
  }

  static Future<bool> _launch(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  /// Opens the page in the browser, over http(s) only: a registry file can
  /// hold any string, and `file:` or an app scheme must not be launched.
  Future<void> _open(ProjectSource source) =>
      _openAddress(Uri.tryParse(source.url));

  Future<void> _openAddress(Uri? uri) async {
    var opened = false;
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      try {
        opened = await (widget.openUrl ?? _launch)(uri);
      } catch (_) {
        // Reported below, like a refusal.
      }
    }
    if (opened || !mounted) return;
    _say(context.l10n.srcCantOpenLink);
  }

  void _say(String message) => ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));

  // --- NotebookLM ------------------------------------------------------------

  Future<void> _linkNotebook() async {
    final link = await showDialog<ResearchLink>(
      context: context,
      builder: (_) => _NotebookLinkDialog(
        client: _nlm,
        newTitle: 'BrainiacPlus · ${p.basename(widget.projectPath)}',
      ),
    );
    if (link == null || !mounted) return;
    if (!widget.links.save(widget.projectPath, link)) {
      _say(context.l10n.srcCantSaveLink);
    }
    setState(() => _link = widget.links.read(widget.projectPath));
  }

  void _unlinkNotebook() {
    widget.links.clear(widget.projectPath);
    setState(() => _link = widget.links.read(widget.projectPath));
  }

  /// Hands the registry's pages to the notebook. Left out: addresses of this
  /// machine or of the local network ([isPublicWebUrl]), and what came out of
  /// the notebook itself (`provider == 'notebooklm'`): sending those back would
  /// only grow it with its own answers. The message counts both sides.
  Future<void> _sendSources() async {
    final l10n = context.l10n;
    // What is on disk now: an agent run may have added sources meanwhile.
    final all = widget.service.list(widget.projectPath);
    final sendable = <String>[];
    var local = 0;
    var own = 0;
    for (final source in all) {
      if (source.provider == _notebookProvider) {
        own++;
      } else if (isPublicWebUrl(source.url)) {
        sendable.add(source.url);
      } else {
        local++;
      }
    }
    final skipped = local + own;
    final link = _link;
    if (link == null) return;
    if (sendable.isEmpty) {
      _say(
        skipped == 0
            ? l10n.srcNothingToSend
            : l10n.srcNothingToSendWhy(_nothingSent(local, own, l10n)),
      );
      return;
    }
    setState(() => _sending = true);
    String message;
    try {
      await _nlm.addUrls(link.notebookId, sendable);
      final n = sendable.length;
      message =
          '${l10n.srcSent(n)}'
          '${skipped == 0 ? '' : ', $skipped ${_skippedBecause(local, own, l10n)}'}';
    } on NlmException catch (e) {
      message = e.message;
    } catch (e) {
      message = l10n.srcNotAnswering('$e');
    }
    if (!mounted) return;
    setState(() => _sending = false);
    _say(message);
  }

  /// The provider of what a NotebookLM answer registered as a source.
  static const _notebookProvider = 'notebooklm';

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

  static Future<String> _readTitle(String url) async =>
      (await fetchReadable(url)).title;

  Future<String> _titleFor(String url) async {
    final host = Uri.parse(url).host;
    try {
      final title = (await (widget.fetchTitle ?? _readTitle)(
        url,
      ).timeout(const Duration(seconds: 20))).trim();
      return title.isEmpty ? host : title;
    } catch (_) {
      return host;
    }
  }

  /// The web addresses in [text]: one, or a whole list pasted from
  /// elsewhere with the words around them.
  static List<String> _addressesIn(String text) => {
    for (final m in RegExp(r'https?://[^\s<>"]+').allMatches(text))
      if (m[0]!.replaceFirst(RegExp(r'[),.;]+$'), '') case final url
          when (Uri.tryParse(url)?.host ?? '').isNotEmpty)
        url,
  }.toList();

  Future<void> _add() async {
    final urls = _addressesIn(_address.text);
    if (urls.isEmpty) {
      setState(() => _invalid = true);
      return;
    }
    _address.clear();
    setState(() {
      _adding = true;
      _removed = null;
    });
    final titles = await Future.wait(urls.map(_titleFor));
    // Saved even if the panel was closed meanwhile; only the UI is guarded.
    widget.service.addAll(widget.projectPath, [
      for (final (i, url) in urls.indexed)
        SourceDraft(
          url: url,
          title: titles[i],
          provider: ProjectSourcesService.manualProvider,
        ),
    ]);
    if (!mounted) return;
    setState(() => _adding = false);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final searchable = _sources.length >= _worthSearching;
    final asked = searchable ? _search.text.trim().toLowerCase() : '';
    final shown = [
      for (final s in _sources)
        if ('${s.title} ${s.url} ${s.excerpt}'.toLowerCase().contains(asked)) s,
    ];
    final removed = _removed;
    return GlassPane(
      child: ProjectPanelBody(
        top: [
          ProjectPanelHeader(
            icon: AppIcons.sources,
            title: t.srcTitle,
            hint: t.srcHint,
            trailing: _sources.isEmpty ? null : GlassPill('${_sources.length}'),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: _notebookSection(),
          ),
        ],
        content: [
          if (_sources.isEmpty)
            GlassEmpty(
              icon: AppIcons.sources,
              title: t.srcNone,
              text: t.srcEmptyBody,
            ),
          if (searchable)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: GlassSearch(
                controller: _search,
                hint: t.srcSearch,
                clearLabel: t.panelClearSearch,
              ),
            ),
          if (_sources.isNotEmpty && shown.isEmpty) Text(t.panelNoMatch),
          for (final source in shown) _row(source),
        ],
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (removed != null)
              GlassUndo(
                text: t.panelRemoved(
                  removed.source.title.isEmpty
                      ? removed.source.url
                      : removed.source.title,
                ),
                label: t.commonRestore,
                onUndo: _restore,
              ),
            if (_invalid)
              GlassNotice(
                text: t.srcBadUrl,
                color: GlassInk.danger,
                margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              ),
            if (_adding) const LinearProgressIndicator(minHeight: 2),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: PanelAddField(
                controller: _address,
                hint: t.srcAddHint,
                addLabel: t.srcAddUrl,
                onAdd: _adding ? null : _add,
                fieldKey: const Key('sources-add-field'),
                addKey: const Key('sources-add-confirm'),
                maxLines: 4,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// NotebookLM, per project and opt-in: the link, or the way to make one.
  Widget _notebookSection() {
    final t = context.l10n;
    final link = _link;
    if (link == null) {
      return GlassTile(
        icon: AppIcons.library,
        title: 'NotebookLM',
        subtitle: t.srcNotebookHint,
        body: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: GlassButton(
            key: const Key('nlm-link'),
            label: t.srcLinkNotebook,
            icon: AppIcons.plug,
            onPressed: _linkNotebook,
          ),
        ),
      );
    }
    final name = link.notebookTitle.isEmpty
        ? link.notebookId
        : link.notebookTitle;
    return GlassTile(
      icon: AppIcons.library,
      tone: GlassInk.done,
      title: t.srcNotebook(name),
      body: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            GlassButton(
              key: const Key('nlm-open'),
              label: t.commonOpen,
              icon: AppIcons.externalLink,
              onPressed: () => _openAddress(
                Uri.tryParse(NotebookLmClient.notebookUrl(link.notebookId)),
              ),
            ),
            GlassButton(
              key: const Key('nlm-send'),
              label: t.srcSendToNotebook,
              icon: AppIcons.arrowUp,
              busy: _sending,
              onPressed: _sending ? null : _sendSources,
            ),
            TextButton(
              key: const Key('nlm-unlink'),
              onPressed: _unlinkNotebook,
              child: Text(t.srcUnlink),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(ProjectSource source) {
    final host = Uri.tryParse(source.url)?.host ?? '';
    final title = source.title.isEmpty ? host : source.title;
    final date =
        '${source.addedAt.day.toString().padLeft(2, '0')}/'
        '${source.addedAt.month.toString().padLeft(2, '0')}';
    final meta = [
      if (host.isNotEmpty) host,
      if (source.provider.isNotEmpty) source.provider,
      date,
    ].join(' · ');
    return GlassTile(
      icon: source.provider == ProjectSourcesService.manualProvider
          ? AppIcons.globe
          : AppIcons.search,
      title: title,
      subtitle: meta,
      onTap: () => _open(source),
      body: source.excerpt.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                source.excerpt,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, height: 1.4),
              ),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('source-open-${source.id}'),
            tooltip: context.l10n.srcOpenInBrowser,
            onPressed: () => _open(source),
            icon: const Icon(AppIcons.externalLink, size: 17),
          ),
          IconButton(
            key: Key('source-delete-${source.id}'),
            tooltip: context.l10n.srcRemove,
            onPressed: () => _remove(source),
            icon: const Icon(AppIcons.delete, size: 17),
          ),
        ],
      ),
    );
  }
}

/// «Collega NotebookLM»: says what leaves the machine, then links the project
/// to a notebook of the account — a new one named after the folder, or one
/// that exists. Pops with the [ResearchLink], or null on cancel. The notebook
/// is made here, so a failure stays in the dialog where it can be retried.
class _NotebookLinkDialog extends StatefulWidget {
  final NotebookLmClient client;

  /// The title a new notebook gets.
  final String newTitle;

  const _NotebookLinkDialog({required this.client, required this.newTitle});

  @override
  State<_NotebookLinkDialog> createState() => _NotebookLinkDialogState();
}

class _NotebookLinkDialogState extends State<_NotebookLinkDialog> {
  static const _create = '__create__';

  List<NlmNotebook>? _notebooks;
  String? _loadError;
  String? _error;
  String _choice = _create;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _notebooks = null;
      _loadError = null;
    });
    try {
      final list = await widget.client.listNotebooks();
      if (!mounted) return;
      setState(() => _notebooks = list);
    } on NlmException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _loadError = context.l10n.srcNotAnswering('$e'));
      }
    }
  }

  Future<void> _confirm() async {
    final list = _notebooks;
    if (list == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final NlmNotebook nb = _choice == _create
          ? await widget.client.createNotebook(widget.newTitle)
          : list.firstWhere((n) => n.id == _choice);
      if (!mounted) return;
      Navigator.of(context).pop(
        ResearchLink(
          notebookId: nb.id,
          notebookTitle: nb.title.isEmpty ? nb.id : nb.title,
        ),
      );
    } on NlmException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = context.l10n.srcNotAnswering('$e');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _notebooks;
    final ready = list != null && !_busy;
    return PopScope(
      // A notebook being made must end up linked.
      canPop: !_busy,
      child: AlertDialog(
        title: Text(context.l10n.srcLinkNotebook),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10n.srcPrivacy,
                style: TextStyle(fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 14),
              if (_loadError != null) ...[
                Text(
                  _loadError!,
                  style: const TextStyle(
                    color: AppColors.systemOrange,
                    fontSize: 12,
                  ),
                ),
                TextButton(
                  onPressed: _load,
                  child: Text(context.l10n.commonRetry),
                ),
              ] else if (list == null)
                Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 10),
                    Text(
                      context.l10n.srcReadingNotebooks,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                )
              else
                DropdownButton<String>(
                  key: const Key('nlm-notebook-choice'),
                  isExpanded: true,
                  value: _choice,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _choice = v ?? _create),
                  items: [
                    DropdownMenuItem(
                      value: _create,
                      child: Text(
                        context.l10n.srcCreateNotebook(widget.newTitle),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    for (final nb in list)
                      DropdownMenuItem(
                        value: nb.id,
                        child: Text(
                          nb.title.isEmpty ? nb.id : nb.title,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: AppColors.systemRed,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            key: const Key('nlm-link-confirm'),
            onPressed: ready ? _confirm : null,
            child: _busy
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(context.l10n.srcLink),
          ),
        ],
      ),
    );
  }
}
