import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../services/project_rules_model.dart';
import 'panel_chrome.dart';
import '../../services/project_rules_service.dart';

/// How the Regole panel shows the rules: as a list to switch on and off, as
/// the Markdown file, or as the agent reads them.
enum RulesView { list, markdown, agent }

/// The rules as a list, grouped by their `##` headings. Every change is
/// written back into the Markdown text with [onChanged]: the text stays the
/// one source of truth, so saving, proposals and «unsaved» work as before.
///
/// As tall as its rules: the panel scrolls.
class RulesListView extends StatefulWidget {
  final String text;
  final ValueChanged<String> onChanged;
  final VoidCallback onOpenPacks;

  /// A rule was taken away: [before] is the text that brings it back.
  final void Function(RuleItem rule, String before)? onRemoved;

  /// «+» on a group: the next rule goes there.
  final ValueChanged<String?>? onAddTo;

  const RulesListView({
    super.key,
    required this.text,
    required this.onChanged,
    required this.onOpenPacks,
    this.onRemoved,
    this.onAddTo,
  });

  @override
  State<RulesListView> createState() => _RulesListViewState();
}

class _RulesListViewState extends State<RulesListView> {
  /// The rule open in the inline editor.
  int? _editing;

  final _search = TextEditingController();

  /// Below this the whole list is seen at a glance.
  static const _worthSearching = 8;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _apply(void Function(RulesDoc doc) change) {
    final doc = RulesDoc.parse(widget.text);
    change(doc);
    widget.onChanged(doc.serialize());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final doc = RulesDoc.parse(widget.text);
    final rules = doc.rules;
    if (rules.isEmpty) return _EmptyRules(onOpenPacks: widget.onOpenPacks);
    final asked = rules.length < _worthSearching
        ? ''
        : _search.text.trim().toLowerCase();
    bool shown(int i) => rules[i].text.toLowerCase().contains(asked);
    final groups = [
      for (final g in doc.groups)
        (
          title: g.title,
          rules: [
            for (final i in g.rules)
              if (shown(i)) i,
          ],
        ),
    ];

    return Column(
      key: const ValueKey('rules.list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rules.length >= _worthSearching)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GlassSearch(
              controller: _search,
              hint: t.rlSearch,
              clearLabel: t.panelClearSearch,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text(
            t.rlCount(doc.enabledCount, rules.length - doc.enabledCount),
            key: const ValueKey('rules.count'),
            style: TextStyle(fontSize: 12.5, color: GlassInk.soft),
          ),
        ),
        if (asked.isNotEmpty && groups.every((g) => g.rules.isEmpty))
          Text(t.panelNoMatch),
        for (final g in groups)
          if (g.rules.isNotEmpty || (g.title != null && asked.isEmpty))
            GlassSection(
              title: g.title ?? t.rlUngrouped,
              icon: AppIcons.rules,
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
              actions: [
                if (widget.onAddTo != null)
                  IconButton(
                    tooltip: t.rlAddTo(g.title ?? t.rlUngrouped),
                    onPressed: () => widget.onAddTo!(g.title),
                    icon: const Icon(AppIcons.add, size: 18),
                  ),
              ],
              child: Column(
                children: [for (final i in g.rules) _rule(rules[i], i)],
              ),
            ),
      ],
    );
  }

  Widget _rule(RuleItem rule, int i) => _editing == i
      ? _RuleEditor(
          key: ValueKey('rules.editor.$i'),
          item: rule,
          onDone: (item) {
            setState(() => _editing = null);
            if (item.text.trim().isEmpty) return;
            _apply((d) => d.update(i, item));
          },
          onCancel: () => setState(() => _editing = null),
        )
      : _RuleRow(
          key: ValueKey('rules.row.$i'),
          index: i,
          item: rule,
          onToggle: () =>
              _apply((d) => d.update(i, rule.copyWith(enabled: !rule.enabled))),
          onFlip: () => _apply(
            (d) => d.update(
              i,
              rule.copyWith(
                strength: rule.isMust
                    ? RuleStrength.preference
                    : RuleStrength.must,
              ),
            ),
          ),
          onEdit: () => setState(() => _editing = i),
          onDelete: () {
            final before = widget.text;
            setState(() => _editing = null);
            _apply((d) => d.remove(i));
            widget.onRemoved?.call(rule, before);
          },
        );
}

/// Where a new rule is typed, under the list: the panel owns the field, so a
/// rule typed and not yet added counts as unsaved and «Salva» adds it.
class RulesAddBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;

  /// The `##` headings a rule can go under, and the chosen one (null: none).
  final List<String> groups;
  final String? group;
  final ValueChanged<String?> onGroup;
  final VoidCallback onAdd;

  const RulesAddBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.groups,
    required this.group,
    required this.onGroup,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return PanelAddField(
      controller: controller,
      focusNode: focusNode,
      hint: t.rlAddHint,
      addLabel: t.rlAdd,
      onAdd: onAdd,
      fieldKey: const ValueKey('rules.add.field'),
      addKey: const ValueKey('rules.add.button'),
      choice: groups.isEmpty
          ? null
          : PopupMenuButton<String>(
              key: const ValueKey('rules.add.group'),
              tooltip: t.rlGroup,
              initialValue: group ?? '',
              onSelected: (g) => onGroup(g.isEmpty ? null : g),
              itemBuilder: (_) => [
                PopupMenuItem(value: '', child: Text(t.rlUngrouped)),
                for (final g in groups) PopupMenuItem(value: g, child: Text(g)),
              ],
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: GlassPill(
                  group ?? t.rlUngrouped,
                  icon: AppIcons.chevronDown,
                ),
              ),
            ),
    );
  }
}

String _scopeWords(BuildContext context, RuleItem item) {
  if (item.scopes.isEmpty) return context.l10n.rlEverywhere;
  return [
    for (final s in RuleScope.values)
      if (item.scopes.contains(s)) context.l10n.rlScope(s.name),
  ].join(' · ');
}

class _RuleRow extends StatelessWidget {
  final int index;
  final RuleItem item;
  final VoidCallback onToggle, onFlip, onEdit, onDelete;

  const _RuleRow({
    super.key,
    required this.index,
    required this.item,
    required this.onToggle,
    required this.onFlip,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final on = item.enabled;
    return GlassTile(
      onTap: onEdit,
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      leading: Switch(
        key: ValueKey('rules.toggle.$index'),
        value: on,
        onChanged: (_) => onToggle(),
      ),
      titleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.text,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: on ? Colors.white : GlassInk.soft,
              decoration: on ? null : TextDecoration.lineThrough,
            ),
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (!on) GlassPill(t.rlOff),
              Tooltip(
                message: t.rlFlip,
                child: InkWell(
                  key: ValueKey('rules.strength.$index'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: onFlip,
                  child: GlassPill(
                    item.isMust ? t.rlMust : t.rlPreference,
                    icon: item.isMust ? AppIcons.lock : AppIcons.thumbsUp,
                    color: item.isMust ? GlassInk.warn : GlassInk.going,
                  ),
                ),
              ),
              GlassPill(_scopeWords(context, item)),
            ],
          ),
        ],
      ),
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('rules.edit.$index'),
            tooltip: t.rlEdit,
            icon: const Icon(AppIcons.edit, size: 16),
            onPressed: onEdit,
          ),
          IconButton(
            key: ValueKey('rules.delete.$index'),
            tooltip: t.rlDelete,
            icon: const Icon(AppIcons.delete, size: 16),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

class _RuleEditor extends StatefulWidget {
  final RuleItem item;
  final ValueChanged<RuleItem> onDone;
  final VoidCallback onCancel;

  const _RuleEditor({
    super.key,
    required this.item,
    required this.onDone,
    required this.onCancel,
  });

  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final _text = TextEditingController(text: widget.item.text);
  late RuleStrength _strength = widget.item.strength;
  late final Set<RuleScope> _scopes = {...widget.item.scopes};

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => widget.onDone(
    widget.item.copyWith(
      text: _text.text.trim(),
      strength: _strength,
      scopes: {..._scopes},
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final label = TextStyle(fontSize: 12, color: GlassInk.soft);
    return GlassTile(
      selected: true,
      padding: const EdgeInsets.all(14),
      titleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('rules.editor.text'),
            controller: _text,
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            style: const TextStyle(fontSize: 13.5),
            onSubmitted: (_) => _done(),
          ),
          const SizedBox(height: 10),
          Text(t.rlStrength, style: label),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              for (final s in RuleStrength.values)
                ChoiceChip(
                  key: ValueKey('rules.editor.strength.${s.name}'),
                  label: Text(
                    s == RuleStrength.must ? t.rlMust : t.rlPreference,
                  ),
                  selected: _strength == s,
                  onSelected: (_) => setState(() => _strength = s),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(t.rlWhere, style: label),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('rules.editor.scope.all'),
                label: Text(t.rlEverywhere),
                selected: _scopes.isEmpty,
                onSelected: (_) => setState(_scopes.clear),
              ),
              for (final s in RuleScope.values)
                FilterChip(
                  key: ValueKey('rules.editor.scope.${s.name}'),
                  label: Text(t.rlScope(s.name)),
                  selected: _scopes.contains(s),
                  onSelected: (v) => setState(() {
                    v ? _scopes.add(s) : _scopes.remove(s);
                    // All four is the same as everywhere.
                    if (_scopes.length == RuleScope.values.length) {
                      _scopes.clear();
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: const ValueKey('rules.editor.cancel'),
                onPressed: widget.onCancel,
                child: Text(t.rlCancel),
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: const ValueKey('rules.editor.done'),
                onPressed: _done,
                child: Text(t.rlDone),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EmptyRules extends StatelessWidget {
  final VoidCallback onOpenPacks;
  const _EmptyRules({required this.onOpenPacks});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return GlassEmpty(
      key: const ValueKey('rules.empty'),
      icon: AppIcons.rules,
      title: t.rlEmptyTitle,
      text: t.rlEmptyBody,
      actions: [
        GlassButton(
          key: const ValueKey('rules.empty.packs'),
          label: t.rlPacksTitle,
          icon: AppIcons.library,
          onPressed: onOpenPacks,
        ),
      ],
    );
  }
}

/// The rules as the agent receives them ([compileRulesForAgent]), with how
/// much of the [ProjectRulesService.maxInjectedChars] budget they take.
class RulesAgentView extends StatelessWidget {
  final String text;
  final bool compact;

  const RulesAgentView({super.key, required this.text, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final compiled = compileRulesForAgent(text).trim();
    const max = ProjectRulesService.maxInjectedChars;
    final used = compiled.length;
    final over = used > max;
    final share = (used / max).clamp(0.0, 1.0);
    return GlassSection(
      key: const ValueKey('rules.agent'),
      title: t.rlAgentTitle,
      icon: AppIcons.brain,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassMeter(
            key: const ValueKey('rules.budget'),
            value: share,
            tone: over ? GlassInk.danger : (share > 0.8 ? GlassInk.warn : null),
            label: t.rlBudget(used, max),
            trailing: compact ? null : (over ? t.rlBudgetOver : t.rlBudgetOk),
          ),
          const SizedBox(height: 14),
          if (compiled.isEmpty)
            Text(t.rlAgentEmpty)
          else
            SelectableText(
              compiled,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                height: 1.5,
              ),
            ),
        ],
      ),
    );
  }
}
