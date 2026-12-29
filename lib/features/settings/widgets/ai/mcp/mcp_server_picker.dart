import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/glass/glass_kit.dart';
import '../../../../../core/widgets/heading_semantics.dart';
import 'mcp_server_avatar.dart';
import 'mcp_server_templates.dart';

/// The add form's list: the person's own server first, then the ready-made
/// ones by what they are for, narrowed by a search.
class McpServerPicker extends StatefulWidget {
  const McpServerPicker({
    super.key,
    required this.selected,
    required this.ownSelected,
    required this.existingNames,
    required this.onTemplate,
    required this.onOwn,
  });

  /// The chosen template, lit in the list; null for none.
  final McpServerTemplate? selected;

  /// Whether «Il tuo server» is the chosen one.
  final bool ownSelected;

  /// Names of the configured servers: theirs carry a tick.
  final Set<String> existingNames;
  final ValueChanged<McpServerTemplate> onTemplate;
  final VoidCallback onOwn;

  @override
  State<McpServerPicker> createState() => _McpServerPickerState();
}

class _McpServerPickerState extends State<McpServerPicker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _admits(McpServerTemplate tpl, AppLocalizations t) {
    final words = _search.text.toLowerCase().split(RegExp(r'\s+'));
    final text = [
      tpl.labelOf(t),
      tpl.shortOf(t),
      tpl.group.labelOf(t),
      tpl.name,
      tpl.command,
      ...tpl.args,
    ].join(' ').toLowerCase();
    return words.every(text.contains);
  }

  /// The chosen tile: on screen from the start, however far down it is.
  final _chosen = GlobalKey();

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    if (widget.selected == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _chosen.currentContext;
      if (at != null) Scrollable.ensureVisible(at, alignment: 0.4);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final shown = [
      for (final tpl in McpServerTemplate.all)
        if (_admits(tpl, t)) tpl,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: GlassSearch(
            controller: _search,
            hint: t.mcpPickSearch,
            clearLabel: t.mcpSearchClear,
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassTile(
                  key: const ValueKey('mcp.form.own'),
                  leading: const _OwnFace(),
                  title: t.mcpPickOwn,
                  subtitle: t.mcpPickOwnSub,
                  selected: widget.ownSelected,
                  onTap: widget.onOwn,
                ),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                    child: Text(
                      t.mcpPickNone,
                      style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
                    ),
                  ),
                for (final group in McpTemplateGroup.values)
                  if (shown.any((tpl) => tpl.group == group)) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                      child: HeadingSemantics(
                        level: 3,
                        child: Text(
                          group.labelOf(t),
                          style: TextStyle(
                            color: GlassInk.soft,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    for (final tpl in shown)
                      if (tpl.group == group)
                        KeyedSubtree(
                          key: identical(tpl, widget.selected) ? _chosen : null,
                          child: _tile(t, tpl),
                        ),
                  ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _tile(AppLocalizations t, McpServerTemplate tpl) => GlassTile(
    key: ValueKey('mcp.template.${tpl.id}'),
    leading: McpServerAvatar(brand: tpl.brand, size: 34),
    title: tpl.labelOf(t),
    subtitle: tpl.shortOf(t),
    tone: tpl.brand.tint,
    selected: identical(tpl, widget.selected),
    onTap: () => widget.onTemplate(tpl),
    trailing: widget.existingNames.contains(tpl.name)
        ? Tooltip(
            message: t.mcpGalleryAdded,
            child: const Icon(
              AppIcons.checkCircle,
              size: 17,
              color: GlassInk.done,
            ),
          )
        : null,
  );
}

class _OwnFace extends StatelessWidget {
  const _OwnFace();

  @override
  Widget build(BuildContext context) => Container(
    width: 34,
    height: 34,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(10),
      color: KitTone.going.withValues(alpha: 0.28),
      border: Border.all(color: GlassInk.going.withValues(alpha: 0.6)),
    ),
    child: const Icon(AppIcons.paste, size: 17, color: Colors.white),
  );
}
