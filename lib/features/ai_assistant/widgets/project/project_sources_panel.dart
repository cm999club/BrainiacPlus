import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/theme/colors.dart';
import '../../research/notebooklm_client.dart';
import '../../research/project_research_link.dart';
import '../../research/project_sources_service.dart';
import '../../research/web_fetch.dart';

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
  bool _adding = false;
  bool _sending = false;

  NotebookLmClient get _nlm =>
      widget.notebookClient ?? (_client ??= NotebookLmClient());

  @override
  void initState() {
    super.initState();
    _sources = widget.service.list(widget.projectPath);
    _link = widget.links.read(widget.projectPath);
  }

  /// Re-reads the file: what the panel shows is what is on disk, also when
  /// a write failed or an agent run added sources meanwhile.
  void _reload() {
    if (!mounted) return;
    setState(() => _sources = widget.service.list(widget.projectPath));
  }

  void _remove(ProjectSource source) {
    widget.service.remove(widget.projectPath, source.id);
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

  Future<void> _add() async {
    final url = await showDialog<String>(
      context: context,
      builder: (_) => const _AddUrlDialog(),
    );
    if (url == null || !mounted) return;
    setState(() => _adding = true);
    final title = await _titleFor(url);
    // Saved even if the panel was closed meanwhile; only the UI is guarded.
    widget.service.addAll(widget.projectPath, [
      SourceDraft(
        url: url,
        title: title,
        provider: ProjectSourcesService.manualProvider,
      ),
    ]);
    if (!mounted) return;
    setState(() => _adding = false);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              const Icon(Icons.travel_explore, size: 18),
              const SizedBox(width: 8),
              Text(
                context.l10n.srcTitle,
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              _countBadge(),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Text(
            context.l10n.srcHint,
            style: TextStyle(color: AppColors.textTertiary, fontSize: 11),
          ),
        ),
        Expanded(
          child: _sources.isEmpty
              ? Center(
                  child: Text(
                    context.l10n.srcNone,
                    style: TextStyle(
                      color: AppColors.textTertiary,
                      fontSize: 12,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: _sources.length,
                  itemBuilder: (context, i) => _row(_sources[i]),
                ),
        ),
        _notebookSection(),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const Key('sources-add'),
              onPressed: _adding ? null : _add,
              icon: _adding
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_link, size: 16),
              label: Text(context.l10n.srcAddUrl),
            ),
          ),
        ),
      ],
    );
  }

  /// NotebookLM, per project and opt-in: the link, or the way to make one.
  Widget _notebookSection() {
    final link = _link;
    if (link == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('nlm-link'),
            onPressed: _linkNotebook,
            icon: const Icon(Icons.hub_outlined, size: 16),
            label: Text(context.l10n.srcLinkNotebook),
          ),
        ),
      );
    }
    final name = link.notebookTitle.isEmpty
        ? link.notebookId
        : link.notebookTitle;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 4),
      decoration: BoxDecoration(
        color: AppColors.systemBlue.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.systemBlue.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.hub_outlined, size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.srcNotebook(name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: const Key('nlm-open'),
                onPressed: () => _openAddress(
                  Uri.tryParse(NotebookLmClient.notebookUrl(link.notebookId)),
                ),
                icon: const Icon(Icons.open_in_new, size: 14),
                label: Text(context.l10n.commonOpen),
                style: _linkedButton,
              ),
              TextButton.icon(
                key: const Key('nlm-send'),
                onPressed: _sending ? null : _sendSources,
                icon: _sending
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.upload_outlined, size: 14),
                label: Text(context.l10n.srcSendToNotebook),
                style: _linkedButton,
              ),
              TextButton.icon(
                key: const Key('nlm-unlink'),
                onPressed: _unlinkNotebook,
                icon: const Icon(Icons.link_off, size: 14),
                label: Text(context.l10n.srcUnlink),
                style: _linkedButton,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static final _linkedButton = TextButton.styleFrom(
    visualDensity: VisualDensity.compact,
    textStyle: const TextStyle(fontSize: 12),
  );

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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textTertiary,
                    fontSize: 11,
                  ),
                ),
                if (source.excerpt.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    source.excerpt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            key: Key('source-open-${source.id}'),
            tooltip: context.l10n.srcOpenInBrowser,
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: () => _open(source),
            icon: const Icon(Icons.open_in_new),
          ),
          IconButton(
            key: Key('source-delete-${source.id}'),
            tooltip: context.l10n.srcRemove,
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: () => _remove(source),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }

  Widget _countBadge() {
    const color = AppColors.systemGray;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '${_sources.length}',
        style: const TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Asks for one address. Pops with the trimmed URL, or null on cancel.
class _AddUrlDialog extends StatefulWidget {
  const _AddUrlDialog();

  @override
  State<_AddUrlDialog> createState() => _AddUrlDialogState();
}

class _AddUrlDialogState extends State<_AddUrlDialog> {
  final _controller = TextEditingController();
  bool _invalid = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    final uri = Uri.tryParse(text);
    final ok =
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (!ok) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.l10n.srcAddTitle),
      content: SizedBox(
        width: 380,
        child: TextField(
          key: const Key('sources-add-field'),
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            hintText: 'https://…',
            errorText: _invalid ? context.l10n.srcBadUrl : null,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('sources-add-confirm'),
          onPressed: _submit,
          child: Text(context.l10n.envAdd),
        ),
      ],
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
