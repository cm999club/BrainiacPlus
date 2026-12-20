import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../../ai_assistant/mcp/mcp_catalog.dart';
import '../../../ai_assistant/mcp/mcp_server_config.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/mcp_servers_controller.dart';
import '../../widgets/ai/mcp/mcp_server_avatar.dart';
import '../../widgets/ai/mcp/mcp_server_brand.dart';
import '../../widgets/ai/mcp/mcp_server_dialog.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_input.dart';
import '../../widgets/settings_text.dart';
import '../../widgets/settings_warning.dart';
import 'settings_subpage.dart';

/// The registry's client; the tests give a fake one.
final mcpCatalogClientProvider = Provider<McpCatalogClient>(
  (ref) => McpCatalogClient(),
);

/// «Catalogo MCP»: the servers of the official MCP Registry, searched and
/// added from here (the user's choice of 2026-12-08: «tutta la libreria di
/// MCP»). Nothing is read before the person searches; each server opens
/// the add form already written, untrusted, its version pinned.
class McpCatalogPage extends StatelessWidget {
  const McpCatalogPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const McpCatalogPage()));

  @override
  Widget build(BuildContext context) => SettingsSubpage(
    title: context.l10n.mcpCatalogTitle,
    subtitle: context.l10n.mcpCatalogSub,
    maxContentWidth: Breakpoints.maxContent,
    children: const [McpCatalogBody()],
  );
}

class McpCatalogBody extends ConsumerStatefulWidget {
  const McpCatalogBody({super.key});

  /// What the chips under the search propose.
  static const suggestions = [
    'github',
    'notion',
    'playwright',
    'postgres',
    'slack',
    'figma',
    'linear',
    'sentry',
    'filesystem',
    'search',
  ];

  @override
  ConsumerState<McpCatalogBody> createState() => _McpCatalogBodyState();
}

class _McpCatalogBodyState extends ConsumerState<McpCatalogBody> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<McpCatalogEntry> _entries = const [];
  String? _next;
  String? _searched;
  bool _loading = false;
  bool _failed = false;
  bool _onlyAddable = true;

  /// The search in flight: an older answer that lands later is dropped.
  int _generation = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _typed(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () => _search(text));
  }

  Future<void> _search(String query, {bool more = false}) async {
    final q = query.trim();
    if (q.isEmpty && !more) {
      setState(() {
        _entries = const [];
        _next = null;
        _searched = null;
        _failed = false;
      });
      return;
    }
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _failed = false;
    });
    final page = await ref
        .read(mcpCatalogClientProvider)
        .search(q, cursor: more ? _next : null);
    if (!mounted || gen != _generation) return;
    setState(() {
      _loading = false;
      if (page == null) {
        _failed = true;
        return;
      }
      _searched = q;
      _entries = more ? [..._entries, ...page.entries] : page.entries;
      _next = page.next;
    });
  }

  void _suggest(String word) {
    _query.text = word;
    _debounce?.cancel();
    _search(word);
  }

  Future<void> _add(McpCatalogEntry e, {required bool remote}) async {
    final editor = McpServersEditor(ref.read);
    final taken = {for (final s in editor.servers) s.name};
    final draft = mcpCatalogDraft(e, taken: taken, preferRemote: remote);
    if (draft == null) return;
    final created = await showDialog<McpServerConfig>(
      context: context,
      builder: (_) => McpServerDialog(
        existingNames: taken,
        draft: draft.config,
        required: draft.required,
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
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    final shown = _onlyAddable
        ? _entries.where((e) => e.addable).toList()
        : _entries;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          emphasis: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('mcp.catalog.search'),
                controller: _query,
                autofocus: true,
                onChanged: _typed,
                onSubmitted: (v) {
                  _debounce?.cancel();
                  _search(v);
                },
                style: settingsInputText,
                decoration: settingsInputDecoration(
                  hint: t.mcpCatalogSearchHint,
                ).copyWith(prefixIcon: Icon(AppIcons.search, size: 16)),
              ),
              const SizedBox(height: 12),
              GlassChipTheme(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final word in McpCatalogBody.suggestions)
                      ActionChip(
                        key: ValueKey('mcp.catalog.suggest.$word'),
                        avatar: McpServerAvatar(
                          brand: mcpBrandOf(
                            name: word,
                            command: word,
                            args: const [],
                          ),
                          size: 18,
                        ),
                        label: Text(word),
                        onPressed: () => _suggest(word),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              SettingsWarning(t.mcpCatalogWarn, boxed: true),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      t.mcpCatalogOnlyAddable,
                      style: SettingsText.helper,
                    ),
                  ),
                  Switch(
                    key: const ValueKey('mcp.catalog.onlyAddable'),
                    value: _onlyAddable,
                    onChanged: (v) => setState(() => _onlyAddable = v),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_failed)
          _Message(icon: AppIcons.offline, text: t.mcpCatalogOffline)
        else if (_searched == null && !_loading)
          _Message(icon: AppIcons.sparkles, text: t.mcpCatalogStart)
        else if (shown.isEmpty && !_loading)
          _Message(icon: AppIcons.search, text: t.mcpCatalogNone)
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 980 ? 2 : 1;
              const gap = 12.0;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final e in shown)
                    SizedBox(
                      width: width,
                      child: _EntryCard(
                        entry: e,
                        added: _isAdded(e, servers),
                        onAdd: (remote) => _add(e, remote: remote),
                      ),
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 14),
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (_next != null && _searched != null && !_failed)
          Center(
            child: TextButton.icon(
              key: const ValueKey('mcp.catalog.more'),
              onPressed: () => _search(_searched!, more: true),
              icon: Icon(AppIcons.chevronDown, size: 16),
              label: Text(t.mcpCatalogMore),
            ),
          ),
      ],
    );
  }

  /// Whether a configured server already runs [e]: its package or its
  /// address.
  static bool _isAdded(McpCatalogEntry e, List<McpServerConfig> servers) {
    final ids = {for (final p in e.packages) p.identifier};
    final urls = {for (final r in e.remotes) r.url};
    return servers.any(
      (s) =>
          (s.url != null && urls.contains(s.url)) ||
          s.args.any(
            (a) => ids.any(
              (id) => a == id || a.startsWith('$id@') || a.startsWith('$id=='),
            ),
          ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => SettingsCard(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    child: Column(
      children: [
        Icon(icon, size: 22, color: HudTheme.violetSoft),
        const SizedBox(height: 10),
        Text(text, textAlign: TextAlign.center, style: SettingsText.helper),
      ],
    ),
  );
}

/// One server of the catalogue: icon, name, who published it, what it
/// does, how it runs, and «Aggiungi».
class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.entry,
    required this.added,
    required this.onAdd,
  });

  final McpCatalogEntry entry;
  final bool added;
  final ValueChanged<bool> onAdd;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final e = entry;
    final package = e.package;
    final remote = e.remote;
    final draft = mcpCatalogDraft(e, taken: const {});
    final brand = draft == null
        ? mcpBrandOf(name: e.displayName, command: e.name, args: const [])
        : mcpBrandOfConfig(draft.config);
    final needsKey =
        (package?.env.any((v) => v.required && v.secret) ?? false) ||
        (remote?.headers.any((h) => h.required) ?? false);
    final link = e.repository ?? e.website;
    final linkUri = link == null ? null : Uri.tryParse(link);
    return SettingsCard(
      key: ValueKey('mcp.catalog.entry.${e.name}'),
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
                      e.displayName,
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
                      e.name,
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
              if (linkUri case final uri? when uri.scheme == 'https')
                IconButton(
                  tooltip: t.mcpCatalogSource,
                  onPressed: () =>
                      launchUrl(uri, mode: LaunchMode.externalApplication),
                  icon: Icon(AppIcons.externalLink, size: 15),
                  color: Colors.white70,
                ),
            ],
          ),
          if (e.description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              e.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: SettingsText.helper.copyWith(fontSize: 12, height: 1.4),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (package != null)
                _Badge(
                  text: switch (package.kind) {
                    McpPackageKind.npm => 'npm',
                    McpPackageKind.pypi => 'PyPI',
                    McpPackageKind.other => package.registryType,
                  },
                  icon: AppIcons.aptPackage,
                  color: McpTint.green,
                ),
              if (remote != null)
                _Badge(
                  text: t.mcpKindRemote,
                  icon: AppIcons.globe,
                  color: McpTint.cyan,
                ),
              _Badge(
                text: 'v${e.version}',
                icon: AppIcons.hash,
                color: Colors.white70,
              ),
              if (needsKey)
                _Badge(
                  text: t.mcpCatalogNeedsKey,
                  icon: AppIcons.key,
                  color: HudTheme.amber,
                ),
              if (!e.addable)
                _Badge(
                  text: t.mcpCatalogNotSupported,
                  icon: AppIcons.info,
                  color: Colors.white54,
                ),
            ],
          ),
          const SizedBox(height: 10),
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
              if (package != null && remote != null)
                TextButton.icon(
                  key: ValueKey('mcp.catalog.addRemote.${e.name}'),
                  onPressed: () => onAdd(true),
                  icon: Icon(AppIcons.globe, size: 15),
                  label: Text(t.mcpCatalogAddRemote),
                ),
              if (e.addable) ...[
                const SizedBox(width: 6),
                FilledButton.icon(
                  key: ValueKey('mcp.catalog.add.${e.name}'),
                  onPressed: () => onAdd(package == null),
                  icon: Icon(AppIcons.add, size: 15),
                  label: Text(t.mcpCatalogAdd),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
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
