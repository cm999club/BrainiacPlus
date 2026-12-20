import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../../ai_assistant/mcp/mcp_library.dart';
import '../../../ai_assistant/mcp/mcp_library_jobs.dart';
import '../../../ai_assistant/mcp/mcp_server_config.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/mcp_servers_controller.dart';
import '../../widgets/ai/mcp/mcp_import_dialog.dart';
import '../../widgets/ai/mcp/mcp_server_avatar.dart';
import '../../widgets/ai/mcp/mcp_server_brand.dart';
import '../../widgets/ai/mcp/mcp_server_dialog.dart';
import '../../widgets/ai/mcp/mcp_server_templates.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_input.dart';
import '../../widgets/settings_text.dart';
import '../../widgets/settings_warning.dart';
import 'settings_subpage.dart';

/// «Libreria MCP»: [kMcpLibrary], the most-starred MCP servers on GitHub
/// checked one by one (user's ask of 2026-12-14), with search, categories
/// and Glama's top 25. Nothing is read from the network: the list is in the
/// app. «Aggiungi» opens the add form already written, untrusted, its
/// version pinned, with the keys it needs left empty and required.
class McpLibraryPage extends StatelessWidget {
  const McpLibraryPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const McpLibraryPage()));

  @override
  Widget build(BuildContext context) => SettingsSubpage(
    title: context.l10n.mcpLibraryTitle,
    subtitle: context.l10n.mcpLibrarySub(
      kMcpLibrary.length,
      kMcpLibraryRankedOn,
    ),
    maxContentWidth: Breakpoints.maxContent,
    children: const [McpLibraryBody()],
  );
}

/// The words of a category.
String mcpLibraryCategoryLabel(BuildContext context, McpLibraryCategory c) {
  final t = context.l10n;
  return switch (c) {
    McpLibraryCategory.web => t.mcpCatWeb,
    McpLibraryCategory.search => t.mcpCatSearch,
    McpLibraryCategory.code => t.mcpCatCode,
    McpLibraryCategory.docs => t.mcpCatDocs,
    McpLibraryCategory.database => t.mcpCatDatabase,
    McpLibraryCategory.devops => t.mcpCatDevops,
    McpLibraryCategory.design => t.mcpCatDesign,
    McpLibraryCategory.creative => t.mcpCatCreative,
    McpLibraryCategory.productivity => t.mcpCatProductivity,
    McpLibraryCategory.automation => t.mcpCatAutomation,
    McpLibraryCategory.research => t.mcpCatResearch,
    McpLibraryCategory.memory => t.mcpCatMemory,
    McpLibraryCategory.security => t.mcpCatSecurity,
    McpLibraryCategory.devices => t.mcpCatDevices,
    McpLibraryCategory.business => t.mcpCatBusiness,
  };
}

/// What the chips filter: one card per job (the start), Glama's top 25,
/// or the jobs of one category.
sealed class _Filter {
  const _Filter();
}

class _Jobs extends _Filter {
  const _Jobs();
}

class _GlamaTop extends _Filter {
  const _GlamaTop();
}

class _Category extends _Filter {
  final McpLibraryCategory category;
  const _Category(this.category);

  @override
  bool operator ==(Object other) =>
      other is _Category && other.category == category;

  @override
  int get hashCode => category.hashCode;
}

/// The jobs shown without a search: all of them, or those of [category],
/// in the order of [kMcpJobs].
List<McpJob> mcpJobsShown({McpLibraryCategory? category}) => [
  for (final j in kMcpJobs)
    if (category == null || j.category == category) j,
];

/// The entries [filter] and [query] (lower case) keep, in the order shown:
/// by stars, or by Glama's rank for the top 25.
List<McpLibraryEntry> mcpLibraryShown({
  required String query,
  McpLibraryCategory? category,
  bool glamaTop = false,
}) {
  final q = query.trim().toLowerCase();
  final list = [
    for (final e in kMcpLibrary)
      if ((category == null || e.category == category) &&
          (!glamaTop || e.glamaRank != null) &&
          e.matches(q))
        e,
  ];
  if (glamaTop) {
    list.sort((a, b) => a.glamaRank!.compareTo(b.glamaRank!));
  } else {
    list.sort((a, b) => b.stars.compareTo(a.stars));
  }
  return list;
}

class McpLibraryBody extends ConsumerStatefulWidget {
  const McpLibraryBody({super.key});

  @override
  ConsumerState<McpLibraryBody> createState() => _McpLibraryBodyState();
}

class _McpLibraryBodyState extends ConsumerState<McpLibraryBody> {
  final _query = TextEditingController();
  _Filter _filter = const _Jobs();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _add(McpLibraryEntry e) async {
    final editor = McpServersEditor(ref.read);
    final taken = {for (final s in editor.servers) s.name};
    final template = e.templateId == null
        ? null
        : McpServerTemplate.all.where((t) => t.id == e.templateId).firstOrNull;
    final created = await showDialog<McpServerConfig>(
      context: context,
      builder: (_) => template != null
          ? McpServerDialog(existingNames: taken, template: template)
          : McpServerDialog(
              existingNames: taken,
              draft: e.draft(taken: taken),
              required: e.keys.toSet(),
            ),
    );
    if (created == null || !mounted) return;
    editor.add([created]);
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(context.l10n.mcpCatalogAdded(created.name))),
      );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    final filter = _filter;
    final query = _query.text.trim();
    // Without a search and outside Glama's ranking: one card per job, the
    // recommended server, its alternatives one click away.
    final byJob = query.isEmpty && filter is! _GlamaTop;
    final jobs = mcpJobsShown(
      category: filter is _Category ? filter.category : null,
    );
    final shown = mcpLibraryShown(
      query: _query.text,
      category: filter is _Category ? filter.category : null,
      glamaTop: filter is _GlamaTop,
    );
    final counts = <McpLibraryCategory, int>{};
    for (final j in kMcpJobs) {
      counts[j.category] = (counts[j.category] ?? 0) + 1;
    }
    Widget chip(_Filter f, String label, {IconData? icon}) => ChoiceChip(
      key: ValueKey(switch (f) {
        _Jobs() => 'mcp.library.filter.jobs',
        _GlamaTop() => 'mcp.library.filter.glama',
        _Category(:final category) => 'mcp.library.filter.${category.name}',
      }),
      avatar: icon == null ? null : Icon(icon, size: 14),
      label: Text(label),
      selected: _filter == f,
      onSelected: (_) => setState(() => _filter = f),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          emphasis: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('mcp.library.search'),
                controller: _query,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                style: settingsInputText,
                decoration: settingsInputDecoration(
                  hint: t.mcpLibrarySearchHint,
                ).copyWith(prefixIcon: Icon(AppIcons.search, size: 16)),
              ),
              const SizedBox(height: 12),
              GlassChipTheme(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    chip(
                      const _Jobs(),
                      '${t.mcpLibraryByJob} · ${kMcpJobs.length}',
                      icon: AppIcons.checkCircle,
                    ),
                    chip(
                      const _GlamaTop(),
                      t.mcpLibraryGlamaTop,
                      icon: AppIcons.star,
                    ),
                    for (final c in McpLibraryCategory.values)
                      if ((counts[c] ?? 0) > 0)
                        chip(
                          _Category(c),
                          '${mcpLibraryCategoryLabel(context, c)} · '
                          '${counts[c]}',
                        ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (filter is _GlamaTop) ...[
                Text(t.mcpLibraryGlamaTopSub, style: SettingsText.helper),
                const SizedBox(height: 10),
              ] else if (byJob) ...[
                Text(t.mcpLibraryByJobSub, style: SettingsText.helper),
                const SizedBox(height: 10),
              ],
              SettingsWarning(t.mcpLibraryWarn, boxed: true),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (byJob)
          _Grid(
            children: [
              for (final j in jobs)
                _JobCard(
                  key: ValueKey('mcp.library.job.${j.id}'),
                  job: j,
                  lang: lang,
                  servers: servers,
                  onAdd: _add,
                ),
            ],
          )
        else if (shown.isEmpty)
          SettingsCard(
            padding: const EdgeInsets.all(24),
            child: Text(
              t.mcpLibraryNone,
              textAlign: TextAlign.center,
              style: SettingsText.helper,
            ),
          )
        else
          _Grid(
            children: [
              for (final e in shown)
                _LibraryCard(
                  entry: e,
                  lang: lang,
                  added: mcpLibraryAdded(e, servers),
                  onAdd: () => _add(e),
                ),
            ],
          ),
        const SizedBox(height: 14),
        // Nothing here convinces: look outside, then add it by hand.
        _ElsewhereCard(query: query),
      ],
    );
  }
}

/// Cards one or two by row, by width.
class _Grid extends StatelessWidget {
  const _Grid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 980 ? 2 : 1;
      const gap = 12.0;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final c in children) SizedBox(width: width, child: c)],
      );
    },
  );
}

/// One job: its name, the recommended server and why, and the
/// alternatives behind a button (user's ask of 2026-12-16).
class _JobCard extends StatefulWidget {
  const _JobCard({
    super.key,
    required this.job,
    required this.lang,
    required this.servers,
    required this.onAdd,
  });

  final McpJob job;
  final String lang;
  final List<McpServerConfig> servers;
  final ValueChanged<McpLibraryEntry> onAdd;

  @override
  State<_JobCard> createState() => _JobCardState();
}

class _JobCardState extends State<_JobCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final j = widget.job;
    final pick = j.pickEntry;
    final alternatives = j.alternativeEntries;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
          child: Semantics(
            header: true,
            child: Text(
              j.labelFor(widget.lang).toUpperCase(),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
              ),
            ),
          ),
        ),
        _LibraryCard(
          entry: pick,
          lang: widget.lang,
          added: mcpLibraryAdded(pick, widget.servers),
          onAdd: () => widget.onAdd(pick),
          why: j.whyFor(widget.lang),
        ),
        if (alternatives.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey('mcp.library.alternatives.${j.id}'),
              onPressed: () => setState(() => _open = !_open),
              icon: Icon(
                _open ? AppIcons.chevronUp : AppIcons.chevronDown,
                size: 15,
              ),
              label: Text(
                _open
                    ? t.mcpLibraryHideAlternatives
                    : t.mcpLibraryAlternatives(alternatives.length),
              ),
            ),
          ),
          if (_open)
            for (final e in alternatives)
              Padding(
                padding: const EdgeInsets.only(left: 18, bottom: 10),
                child: _LibraryCard(
                  entry: e,
                  lang: widget.lang,
                  added: mcpLibraryAdded(e, widget.servers),
                  onAdd: () => widget.onAdd(e),
                ),
              ),
        ],
      ],
    );
  }
}

/// «Non trovi quello che cerchi?»: the search on GitHub and on Glama, with
/// the words typed in the library, then the two ways to add by hand.
class _ElsewhereCard extends ConsumerWidget {
  const _ElsewhereCard({required this.query});

  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final links = mcpElsewhereLinks(query);
    Future<void> open(Uri u) =>
        launchUrl(u, mode: LaunchMode.externalApplication);
    return SettingsCard(
      key: const ValueKey('mcp.library.elsewhere'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.search, size: 16, color: McpTint.cyan),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  t.mcpElsewhereTitle,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(t.mcpElsewhereSub, style: SettingsText.helper),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('mcp.library.elsewhere.github'),
                onPressed: () => open(links.github),
                icon: Icon(AppIcons.externalLink, size: 14),
                label: Text(t.mcpElsewhereGithub),
              ),
              OutlinedButton.icon(
                key: const ValueKey('mcp.library.elsewhere.glama'),
                onPressed: () => open(links.glama),
                icon: Icon(AppIcons.externalLink, size: 14),
                label: Text(t.mcpElsewhereGlama),
              ),
              FilledButton.icon(
                key: const ValueKey('mcp.library.elsewhere.paste'),
                onPressed: () => _paste(context, ref),
                icon: Icon(AppIcons.copy, size: 14),
                label: Text(t.mcpElsewherePaste),
              ),
              FilledButton.icon(
                key: const ValueKey('mcp.library.elsewhere.manual'),
                onPressed: () => _manual(context, ref),
                icon: Icon(AppIcons.add, size: 14),
                label: Text(t.mcpElsewhereManual),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _manual(BuildContext context, WidgetRef ref) async {
    final editor = McpServersEditor(ref.read);
    final created = await showDialog<McpServerConfig>(
      context: context,
      builder: (_) => McpServerDialog(
        existingNames: {for (final s in editor.servers) s.name},
      ),
    );
    if (created != null) editor.add([created]);
  }

  Future<void> _paste(BuildContext context, WidgetRef ref) async {
    final editor = McpServersEditor(ref.read);
    final created = await showDialog<List<McpServerConfig>>(
      context: context,
      builder: (_) => McpImportDialog(
        existingNames: {for (final s in editor.servers) s.name},
      ),
    );
    if (created != null && created.isNotEmpty) editor.add(created);
  }
}

/// Where «Cerca altrove» sends the words typed in the library: GitHub's
/// repositories by stars, and Glama's directory (which grades them). Only
/// the typed words leave, and only on a click.
({Uri github, Uri glama}) mcpElsewhereLinks(String query) {
  final q = query.trim();
  return (
    github: Uri.https('github.com', '/search', {
      'q': q.isEmpty ? 'mcp server' : '$q mcp server',
      'type': 'repositories',
      's': 'stars',
      'o': 'desc',
    }),
    glama: Uri.https(
      'glama.ai',
      '/mcp/servers',
      q.isEmpty ? null : {'query': q},
    ),
  );
}

/// «12.3k» for the stars.
String _short(int n) {
  if (n < 1000) return '$n';
  final k = n / 1000;
  return '${k >= 100 ? k.round() : k.toStringAsFixed(1)}k';
}

class _LibraryCard extends StatelessWidget {
  const _LibraryCard({
    required this.entry,
    required this.lang,
    required this.added,
    required this.onAdd,
    this.why,
  });

  final McpLibraryEntry entry;
  final String lang;
  final bool added;
  final VoidCallback onAdd;

  /// Set on the job's recommended server: why it was picked.
  final String? why;

  Color _gradeColor(String g) => switch (g) {
    'A' => HudTheme.ok,
    'B' => McpTint.cyan,
    'C' => HudTheme.amber,
    _ => Colors.white54,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final e = entry;
    final brand = mcpBrandOfConfig(e.draft());
    final grade = e.glamaGrade;
    final rank = e.glamaRank;
    final runs = e.isRemote
        ? e.url!
        : [e.command, ...e.args].where((s) => s.isNotEmpty).join(' ');
    return SettingsCard(
      key: ValueKey('mcp.library.entry.${e.id}'),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              McpServerAvatar(brand: brand, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rank == null ? e.title : '#$rank  ${e.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      e.repo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: t.mcpCatalogSource,
                onPressed: () => launchUrl(
                  Uri.parse(e.repoUrl),
                  mode: LaunchMode.externalApplication,
                ),
                icon: Icon(AppIcons.externalLink, size: 15),
                color: Colors.white70,
              ),
            ],
          ),
          if (why case final reason?) ...[
            const SizedBox(height: 8),
            Container(
              key: ValueKey('mcp.library.pick.${e.id}'),
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
              decoration: BoxDecoration(
                color: HudTheme.ok.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HudTheme.ok.withValues(alpha: 0.3)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(AppIcons.checkCircle, size: 14, color: HudTheme.ok),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${t.mcpLibraryRecommended} · ',
                            style: TextStyle(
                              color: HudTheme.ok,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          TextSpan(text: reason),
                        ],
                      ),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            e.descriptionFor(lang),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: SettingsText.helper.copyWith(fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _Badge(
                text: t.mcpLibraryStars(_short(e.stars)),
                icon: AppIcons.star,
                color: HudTheme.amber,
              ),
              _Badge(
                text: mcpLibraryCategoryLabel(context, e.category),
                icon: AppIcons.layoutGrid,
                color: HudTheme.violetSoft,
              ),
              _Badge(
                text: e.kind == 'remote' ? t.mcpKindRemote : e.kind,
                icon: e.isRemote ? AppIcons.globe : AppIcons.aptPackage,
                color: e.isRemote ? McpTint.cyan : McpTint.green,
              ),
              _Badge(
                text: e.license,
                icon: AppIcons.shieldCheck,
                color: Colors.white70,
              ),
              if (e.official)
                _Badge(
                  text: t.mcpLibraryOfficial,
                  icon: AppIcons.checkCircle,
                  color: McpTint.blue,
                ),
              if (e.needsKey)
                _Badge(
                  text: t.mcpCatalogNeedsKey,
                  icon: AppIcons.key,
                  color: HudTheme.amber,
                ),
              if (grade != null)
                Tooltip(
                  message: t.mcpLibraryGlamaTip,
                  child: InkWell(
                    key: ValueKey('mcp.library.glama.${e.id}'),
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => launchUrl(
                      Uri.parse(e.glamaUrl),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: _Badge(
                      text: 'Glama $grade',
                      icon: AppIcons.sparkles,
                      color: _gradeColor(grade),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _Command(text: runs),
          if (e.install case final what?) ...[
            const SizedBox(height: 6),
            Text(
              t.mcpLibraryInstall(what),
              style: SettingsText.helper.copyWith(fontSize: 11.5),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (added) ...[
                Icon(AppIcons.checkCircle, size: 15, color: HudTheme.ok),
                const SizedBox(width: 6),
                Text(
                  t.mcpGalleryAdded,
                  style: TextStyle(color: HudTheme.ok, fontSize: 12),
                ),
                const Spacer(),
              ],
              FilledButton.icon(
                key: ValueKey('mcp.library.add.${e.id}'),
                onPressed: onAdd,
                icon: Icon(AppIcons.add, size: 15),
                label: Text(
                  e.templateId != null
                      ? t.mcpLibraryOpenTemplate
                      : t.mcpCatalogAdd,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The command or the address, in monospace, copied with a click.
class _Command extends StatelessWidget {
  const _Command({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(8),
    onTap: () => Clipboard.setData(ClipboardData(text: text)),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 11.5,
                fontFamily: 'monospace',
              ),
            ),
          ),
          const SizedBox(width: 6),
          Icon(AppIcons.copy, size: 13, color: Colors.white54),
        ],
      ),
    ),
  );
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.icon, required this.color});

  final String text;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withValues(alpha: 0.3)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 11, color: color),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}
