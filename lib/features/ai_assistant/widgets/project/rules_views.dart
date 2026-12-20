import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../services/project_rules_model.dart';
import '../../services/project_rules_service.dart';

/// How the Regole panel shows the rules: as a list to switch on and off, as
/// the Markdown file, or as the agent reads them.
enum RulesView { list, markdown, agent }

/// The rules as a list, grouped by their `##` headings. Every change is
/// written back into the Markdown text with [onChanged]: the text stays the
/// one source of truth, so saving, proposals and «unsaved» work as before.
class RulesListView extends StatefulWidget {
  final String text;
  final ValueChanged<String> onChanged;
  final VoidCallback onOpenPacks;

  /// The field of a rule being typed: the panel owns it, so a rule typed and
  /// not yet added counts as unsaved and «Salva» adds it.
  final TextEditingController addController;

  /// The group a new rule goes into changed (null: no heading).
  final ValueChanged<String?>? onAddGroup;

  const RulesListView({
    super.key,
    required this.text,
    required this.onChanged,
    required this.onOpenPacks,
    required this.addController,
    this.onAddGroup,
  });

  @override
  State<RulesListView> createState() => _RulesListViewState();
}

class _RulesListViewState extends State<RulesListView> {
  TextEditingController get _add => widget.addController;
  final _addFocus = FocusNode(debugLabel: 'rules.add');

  /// The group a new rule goes into; null = the rules with no heading.
  String? _addGroup;

  /// The rule open in the inline editor.
  int? _editing;

  @override
  void dispose() {
    _addFocus.dispose();
    super.dispose();
  }

  void _apply(void Function(RulesDoc doc) change) {
    final doc = RulesDoc.parse(widget.text);
    change(doc);
    widget.onChanged(doc.serialize());
  }

  void _addRule() {
    final text = _add.text.trim();
    if (text.isEmpty) return;
    _apply((d) => d.add(RuleItem(text), group: _addGroup));
    _add.clear();
    _addFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final doc = RulesDoc.parse(widget.text);
    final rules = doc.rules;
    final groups = doc.groups;
    final titles = doc.groupTitles;
    if (_addGroup != null && !titles.contains(_addGroup)) {
      _addGroup = null;
      widget.onAddGroup?.call(null);
    }

    final children = <Widget>[];
    if (rules.isEmpty) {
      children.add(_EmptyRules(onOpenPacks: widget.onOpenPacks));
    } else {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
          child: Text(
            t.rlCount(doc.enabledCount, rules.length - doc.enabledCount),
            key: const ValueKey('rules.count'),
            style: TextStyle(
              fontSize: 11.5,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ),
        ),
      );
      for (final g in groups) {
        if (g.rules.isEmpty && g.title == null) continue;
        children.add(_GroupTitle(g.title ?? t.rlUngrouped));
        for (final i in g.rules) {
          children.add(
            _editing == i
                ? _RuleEditor(
                    key: ValueKey('rules.editor.$i'),
                    item: rules[i],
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
                    item: rules[i],
                    onToggle: () => _apply(
                      (d) => d.update(
                        i,
                        rules[i].copyWith(enabled: !rules[i].enabled),
                      ),
                    ),
                    onEdit: () => setState(() => _editing = i),
                    onDelete: () {
                      setState(() => _editing = null);
                      _apply((d) => d.remove(i));
                    },
                  ),
          );
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            key: const ValueKey('rules.list'),
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            children: children,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('rules.add.field'),
                  controller: _add,
                  focusNode: _addFocus,
                  onSubmitted: (_) => _addRule(),
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: t.rlAddHint,
                    prefixIcon: const Icon(AppIcons.add, size: 16),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              if (titles.isNotEmpty) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message: t.rlGroup,
                  child: DropdownButton<String?>(
                    key: const ValueKey('rules.add.group'),
                    value: _addGroup,
                    isDense: true,
                    underline: const SizedBox.shrink(),
                    dropdownColor: HudTheme.panel,
                    style: const TextStyle(fontSize: 12.5, color: Colors.white),
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(t.rlUngrouped),
                      ),
                      for (final title in titles)
                        DropdownMenuItem<String?>(
                          value: title,
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      setState(() => _addGroup = v);
                      widget.onAddGroup?.call(v);
                    },
                  ),
                ),
              ],
              const SizedBox(width: 8),
              TextButton(
                key: const ValueKey('rules.add.button'),
                onPressed: _addRule,
                child: Text(t.rlAdd),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GroupTitle extends StatelessWidget {
  final String title;
  const _GroupTitle(this.title);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
    child: Text(
      title.toUpperCase(),
      style: TextStyle(
        fontSize: 10.5,
        letterSpacing: 1.6,
        fontWeight: FontWeight.w700,
        color: Colors.white.withValues(alpha: 0.55),
      ),
    ),
  );
}

/// A small pill: strength or where the rule applies.
class _Pill extends StatelessWidget {
  final String label;
  final Color color;
  const _Pill(this.label, this.color);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 10.5,
        color: color,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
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
  final VoidCallback onToggle, onEdit, onDelete;

  const _RuleRow({
    super.key,
    required this.index,
    required this.item,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final on = item.enabled;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: on ? 0.05 : 0.02),
        borderRadius: BorderRadius.circular(10),
        border: Border(
          left: BorderSide(
            width: 3,
            color: item.isMust && on
                ? HudTheme.accent
                : Colors.white.withValues(alpha: 0.12),
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            key: ValueKey('rules.toggle.$index'),
            iconSize: 20,
            visualDensity: VisualDensity.compact,
            color: on ? HudTheme.ok : Colors.white38,
            icon: Icon(on ? AppIcons.toggleOn : AppIcons.toggleOff),
            onPressed: onToggle,
          ),
          Expanded(
            child: InkWell(
              onTap: onEdit,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.text,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        color: Colors.white.withValues(alpha: on ? 0.92 : 0.45),
                        decoration: on ? null : TextDecoration.lineThrough,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        if (!on) _Pill(t.rlOff, Colors.white54),
                        _Pill(
                          item.isMust ? t.rlMust : t.rlPreference,
                          item.isMust ? HudTheme.accent : HudTheme.violetSoft,
                        ),
                        _Pill(_scopeWords(context, item), Colors.white60),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            key: ValueKey('rules.edit.$index'),
            tooltip: t.rlEdit,
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            icon: const Icon(AppIcons.edit),
            onPressed: onEdit,
          ),
          IconButton(
            key: ValueKey('rules.delete.$index'),
            tooltip: t.rlDelete,
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            icon: const Icon(AppIcons.delete),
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
    final label = TextStyle(
      fontSize: 11,
      color: Colors.white.withValues(alpha: 0.6),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: HudTheme.violet.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HudTheme.violetSoft.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('rules.editor.text'),
            controller: _text,
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            style: const TextStyle(fontSize: 13),
            onSubmitted: (_) => _done(),
            decoration: const InputDecoration(isDense: true),
          ),
          const SizedBox(height: 10),
          Text(t.rlStrength, style: label),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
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
            spacing: 6,
            runSpacing: 4,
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
    return Padding(
      key: const ValueKey('rules.empty'),
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Column(
        children: [
          Icon(AppIcons.rules, size: 30, color: HudTheme.violetSoft),
          const SizedBox(height: 10),
          Text(
            t.rlEmptyTitle,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            t.rlEmptyBody,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.65),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            key: const ValueKey('rules.empty.packs'),
            onPressed: onOpenPacks,
            icon: const Icon(AppIcons.library, size: 16),
            label: Text(t.rlPacksTitle),
          ),
        ],
      ),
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
    final color = over
        ? HudTheme.danger
        : (share > 0.8 ? HudTheme.amber : HudTheme.ok);
    return Column(
      key: const ValueKey('rules.agent'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact)
                Text(
                  t.rlAgentTitle,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  key: const ValueKey('rules.budget'),
                  value: share,
                  minHeight: 6,
                  color: color,
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    t.rlBudget(used, max),
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.white.withValues(alpha: 0.6),
                    ),
                  ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      over ? t.rlBudgetOver : t.rlBudgetOk,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: color),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: compiled.isEmpty
                ? Center(
                    child: Text(
                      t.rlAgentEmpty,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white54),
                    ),
                  )
                : SingleChildScrollView(
                    child: SelectableText(
                      compiled,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        height: 1.45,
                        color: Colors.white.withValues(alpha: 0.82),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
