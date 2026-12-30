import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../../../core/widgets/heading_semantics.dart';
import '../../research/project_research_link.dart';
import '../../research/project_sources_service.dart';
import '../../research/web_fetch.dart';
import 'notebook_access.dart' show NotebookMark;
import 'panel_chrome.dart';
import 'project_notebook_section.dart';

/// Gemini Notebook in the project, and under it what it answers from: the
/// project's web sources. They work without Google too. The sources are the ones proposals cite and the ones added by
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

  /// The link or the list changed on disk: whoever shows them reads again.
  final VoidCallback? onChanged;

  const ProjectSourcesPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectSourcesService(),
    this.fetchTitle,
    this.openUrl,
    this.links = const ProjectResearchLinkService(),
    this.onChanged,
  });

  @override
  State<ProjectSourcesPanel> createState() => _ProjectSourcesPanelState();
}

class _ProjectSourcesPanelState extends State<ProjectSourcesPanel> {
  late List<ProjectSource> _sources;
  late bool _linked = _readLinked();

  bool _readLinked() => widget.links.read(widget.projectPath) != null;
  final _address = TextEditingController();
  final _search = TextEditingController();
  bool _invalid = false;
  bool _adding = false;

  /// The source just taken away, and where it was.
  ({ProjectSource source, int at})? _removed;

  static const _worthSearching = 8;

  @override
  void initState() {
    super.initState();
    _sources = widget.service.list(widget.projectPath);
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
    widget.onChanged?.call();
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
            art: const NotebookMark(size: 46),
            title: 'Gemini Notebook',
            hint: t.srcNbWhat,
            trailing: _linked
                ? GlassPill(
                    t.kitState('linked'),
                    key: const Key('nlm-linked'),
                    icon: AppIcons.check,
                    color: GlassInk.done,
                  )
                : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: ProjectNotebookSection(
              projectPath: widget.projectPath,
              service: widget.service,
              links: widget.links,
              openAddress: _openAddress,
              onLinked: () {
                setState(() => _linked = _readLinked());
                widget.onChanged?.call();
              },
            ),
          ),
        ],
        content: [
          _listTitle(t),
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

  Widget _listTitle(AppLocalizations t) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 10, 2, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: HeadingSemantics(
                level: 3,
                child: Text(
                  t.srcTitle,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            if (_sources.isNotEmpty) ...[
              const SizedBox(width: 9),
              GlassPill('${_sources.length}'),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Text(
          t.srcHint,
          style: TextStyle(color: GlassInk.soft, fontSize: 12, height: 1.4),
        ),
      ],
    ),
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
