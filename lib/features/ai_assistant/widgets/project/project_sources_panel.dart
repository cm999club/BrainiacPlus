import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/theme/colors.dart';
import '../../research/project_research_link.dart';
import '../../research/project_sources_service.dart';
import '../../research/web_fetch.dart';
import 'project_notebook_section.dart';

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

  const ProjectSourcesPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectSourcesService(),
    this.fetchTitle,
    this.openUrl,
    this.links = const ProjectResearchLinkService(),
  });

  @override
  State<ProjectSourcesPanel> createState() => _ProjectSourcesPanelState();
}

class _ProjectSourcesPanelState extends State<ProjectSourcesPanel> {
  late List<ProjectSource> _sources;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _sources = widget.service.list(widget.projectPath);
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
        ProjectNotebookSection(
          projectPath: widget.projectPath,
          service: widget.service,
          links: widget.links,
          openAddress: _openAddress,
        ),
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
