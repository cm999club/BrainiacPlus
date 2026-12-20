import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/graph_groups.dart';
import '../../graph/graph_query.dart';
import '../../graph/graph_view_settings.dart';
import '../../theme/app_icons.dart';
import '../../theme/graph_node_style.dart';
import 'graph_query_field.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The panel's «Gruppi» (spec F3 §2.5, §6.4): colour groups as in
/// Obsidian, the first that takes a node paints it. Each group is two
/// rows, so its query has the whole width: the query, then its colour and
/// ⋯ (Colore, Su, Giù, Elimina). Below them «+ Gruppo» (at most
/// [GraphGroup.maxCount]) and «Preset ▾», which replaces the groups and
/// asks first when there are some.
///
/// A query applies on Enter, on leaving its field or [applyPause] after
/// the last key; one in error says why under the field and changes
/// nothing, so the group keeps painting with its last valid query (a query
/// in error is never saved). Editing a preset's group drops the preset's
/// name: the legend then shows the query.
class GraphGroupsSection extends StatefulWidget {
  const GraphGroupsSection({
    super.key,
    required this.groups,
    required this.fields,
    required this.onChanged,
    this.presets = const [],
    this.suggestions = const [],
  });

  static const applyPause = Duration(milliseconds: 300);

  final List<GraphGroup> groups;

  /// The fields the graph's queries know.
  final Set<String> fields;

  /// The new list of groups (never with a query in error).
  final ValueChanged<List<GraphGroup>> onChanged;

  final List<GraphGroupPreset> presets;
  final List<QuerySuggestion> suggestions;

  @override
  State<GraphGroupsSection> createState() => _GraphGroupsSectionState();
}

enum _GroupAction { colour, up, down, delete }

class _GraphGroupsSectionState extends State<GraphGroupsSection> {
  final List<TextEditingController> _queries = [];
  Timer? _pause;

  /// The group whose field has an edit not applied yet, or −1.
  int _pending = -1;

  /// A group just added: its field takes the focus.
  int _focusOn = -1;

  @override
  void initState() {
    super.initState();
    _sync(null);
  }

  @override
  void didUpdateWidget(GraphGroupsSection old) {
    super.didUpdateWidget(old);
    _sync(old.groups);
  }

  @override
  void dispose() {
    _pause?.cancel();
    for (final c in _queries) {
      c.dispose();
    }
    super.dispose();
  }

  /// One controller per group. A field shows its group's query when the
  /// query changed from outside since [old] (a preset, a row moved or
  /// removed, an edit applied), or is new; otherwise its text is the
  /// user's: an edit still pending, or a query in error that applied
  /// nothing, stays through any other rebuild, as «Filtra» does.
  void _sync(List<GraphGroup>? old) {
    final groups = widget.groups;
    while (_queries.length < groups.length) {
      _queries.add(TextEditingController());
    }
    if (_queries.length > groups.length) {
      final gone = _queries.sublist(groups.length);
      _queries.removeRange(groups.length, _queries.length);
      // I campi che li usano escono dall'albero solo in questo frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final c in gone) {
          c.dispose();
        }
      });
    }
    for (var i = 0; i < groups.length; i++) {
      final changed =
          old == null || i >= old.length || old[i].query != groups[i].query;
      if (changed && i != _pending && _queries[i].text != groups[i].query) {
        _queries[i].text = groups[i].query;
      }
    }
  }

  /// The groups with the pending edit in, if it is valid; the edit is no
  /// longer pending.
  List<GraphGroup> _withPending() {
    _pause?.cancel();
    _pause = null;
    final groups = [...widget.groups];
    final i = _pending;
    _pending = -1;
    if (i < 0 || i >= groups.length) return groups;
    final text = _queries[i].text.trim();
    final group = groups[i];
    if (text != group.query &&
        GraphQuery.parse(text, fields: widget.fields).isValid) {
      groups[i] = group.copyWith(query: text, name: () => null);
    }
    return groups;
  }

  void _emit(List<GraphGroup> next) {
    if (!listEquals(next, widget.groups)) widget.onChanged(next);
  }

  void _onEdit(int i) {
    if (_pending != i) _apply();
    _pending = i;
    _pause?.cancel();
    _pause = Timer(GraphGroupsSection.applyPause, _apply);
  }

  void _apply() {
    if (!mounted) return;
    _emit(_withPending());
  }

  void _act(int i, _GroupAction action) {
    final groups = _withPending();
    switch (action) {
      case _GroupAction.colour:
        // L'edit in sospeso va applicato prima: il dialogo è asincrono.
        _emit(groups);
        unawaited(_pickColour(i, groups[i].argb));
        return;
      case _GroupAction.up:
        if (i == 0) return;
        groups.insert(i - 1, groups.removeAt(i));
      case _GroupAction.down:
        if (i == groups.length - 1) return;
        groups.insert(i + 1, groups.removeAt(i));
      case _GroupAction.delete:
        groups.removeAt(i);
    }
    _emit(groups);
  }

  Future<void> _pickColour(int i, int current) async {
    final argb = await showGroupColourDialog(context, current);
    if (argb == null || !mounted) return;
    final next = [...widget.groups];
    if (i >= next.length) return;
    next[i] = next[i].copyWith(argb: argb);
    _emit(next);
  }

  void _add() {
    final groups = _withPending();
    if (groups.length >= GraphGroup.maxCount) return;
    final used = {for (final g in groups) g.argb};
    final colours = GraphNodeStyle.groupColors;
    final colour = colours.firstWhere(
      (c) => !used.contains(c.toARGB32()),
      orElse: () => colours[groups.length % colours.length],
    );
    _focusOn = groups.length;
    _emit([...groups, GraphGroup(query: '', argb: colour.toARGB32())]);
  }

  Future<void> _choose(GraphGroupPreset preset) async {
    final groups = _withPending();
    if (groups.isNotEmpty && !await _confirmReplace(preset)) return;
    if (!mounted) return;
    _emit([...preset.groups]);
  }

  Future<bool> _confirmReplace(GraphGroupPreset preset) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: HudTheme.panel,
        title: Text(
          context.l10n.grReplaceGroups,
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: Text(
          context.l10n.grReplaceGroupsBody(preset.name),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.8),
            fontSize: 13,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: Text(context.l10n.grCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: HudTheme.accent),
            child: Text(context.l10n.grReplace),
          ),
        ],
      ),
    );
    return yes ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
    final focusOn = _focusOn;
    _focusOn = -1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (groups.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              context.l10n.grNoGroups,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 11,
              ),
            ),
          ),
        for (var i = 0; i < groups.length; i++) _row(i, groups, i == focusOn),
        Row(
          children: [
            Tooltip(
              message: groups.length >= GraphGroup.maxCount
                  ? 'Al massimo ${GraphGroup.maxCount} gruppi'
                  : context.l10n.grAddGroup,
              child: TextButton.icon(
                onPressed: groups.length >= GraphGroup.maxCount ? null : _add,
                icon: const Icon(AppIcons.add, size: 14),
                label: Text(context.l10n.grGroup),
                style: TextButton.styleFrom(
                  foregroundColor: HudTheme.accent,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
            const Spacer(),
            if (widget.presets.isNotEmpty)
              PopupMenuButton<GraphGroupPreset>(
                tooltip: context.l10n.grPresets,
                color: HudTheme.panel,
                onSelected: _choose,
                itemBuilder: (context) => [
                  for (final p in widget.presets)
                    PopupMenuItem(
                      value: p,
                      child: Text(
                        p.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                      ),
                    ),
                ],
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.l10n.grPreset,
                        style: TextStyle(
                          color: HudTheme.accent,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(width: 4),
                      Icon(
                        AppIcons.chevronDown,
                        size: 14,
                        color: HudTheme.accent,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// Group [i]: its query across the width; under it its colour, its name
  /// and ⋯.
  Widget _row(int i, List<GraphGroup> groups, bool focus) {
    final group = groups[i];
    final colour = Color(group.argb);
    final name = group.name;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GraphQueryField(
            fieldKey: ValueKey('graph.group.$i'),
            controller: _queries[i],
            fields: widget.fields,
            suggestions: widget.suggestions,
            hintText: context.l10n.grGroupQuery,
            // 10,5 px: la query più lunga dei preset (37 caratteri) entra
            // intera nei 268 px utili del pannello.
            fontSize: 10.5,
            autofocus: focus,
            onChanged: (_) => _onEdit(i),
            onSubmitted: () {
              _pending = i;
              _apply();
            },
            onFocusLost: () {
              if (_pending == i) _apply();
            },
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _ColourDot(
                key: ValueKey('graph.group.$i.color'),
                colour: colour,
                enabled: group.enabled,
                onTap: () => _act(i, _GroupAction.colour),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    if (name != null && name.isNotEmpty) name,
                    if (!group.enabled) 'spento',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 11,
                  ),
                ),
              ),
              if (!GraphNodeStyle.readsOnMap(colour))
                Tooltip(
                  message: context.l10n.grLowContrast,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(
                      AppIcons.warning,
                      size: 14,
                      color: HudTheme.amber,
                    ),
                  ),
                ),
              PopupMenuButton<_GroupAction>(
                tooltip: context.l10n.grGroupActions,
                color: HudTheme.panel,
                icon: const Icon(
                  AppIcons.moreHorizontal,
                  size: 16,
                  color: HudTheme.accent,
                ),
                padding: EdgeInsets.zero,
                // 32 px invece dei 48 di Material: la riga del colore resta
                // bassa e i gruppi stanno in più nel pannello.
                style: IconButton.styleFrom(
                  minimumSize: const Size(32, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                constraints: const BoxConstraints(minWidth: 140),
                onSelected: (action) => _act(i, action),
                itemBuilder: (context) => [
                  _item(
                    _GroupAction.colour,
                    AppIcons.palette,
                    context.l10n.grColour,
                  ),
                  _item(_GroupAction.up, AppIcons.arrowUp, 'Su', i > 0),
                  _item(
                    _GroupAction.down,
                    AppIcons.arrowDown,
                    context.l10n.grDown,
                    i < groups.length - 1,
                  ),
                  _item(
                    _GroupAction.delete,
                    AppIcons.delete,
                    context.l10n.grDelete,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  PopupMenuItem<_GroupAction> _item(
    _GroupAction action,
    IconData icon,
    String label, [
    bool enabled = true,
  ]) {
    final colour = enabled
        ? Colors.white
        : Colors.white.withValues(alpha: 0.55);
    return PopupMenuItem(
      value: action,
      enabled: enabled,
      height: 38,
      child: Row(
        children: [
          Icon(icon, size: 15, color: colour),
          const SizedBox(width: 10),
          Text(label, style: TextStyle(color: colour, fontSize: 13)),
        ],
      ),
    );
  }
}

/// A group's colour, a button that opens the colour picker; hollow while
/// the group is off.
class _ColourDot extends StatelessWidget {
  const _ColourDot({
    super.key,
    required this.colour,
    required this.enabled,
    required this.onTap,
  });

  final Color colour;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // L'azione sul nodo stesso: excludeSemantics toglie quella dell'InkWell.
    return Semantics(
      button: true,
      label: context.l10n.grGroupColourIs(colourName(colour)),
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: enabled ? colour : Colors.transparent,
              border: Border.all(color: colour, width: 2),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Italian name of one of [GraphNodeStyle.groupColors], or its
/// `#RRGGBB`.
String colourName(Color colour) {
  final i = GraphNodeStyle.groupColors.indexWhere(
    (c) => c.toARGB32() == colour.toARGB32(),
  );
  return i < 0
      ? GraphGroup.formatColor(colour.toARGB32())
      : GraphNodeStyle.groupColorNames[i];
}

/// «Colore del gruppo»: one of the six colours or a `#RRGGBB`, warning
/// under 3:1 on the map. The chosen opaque ARGB, or null when cancelled.
Future<int?> showGroupColourDialog(BuildContext context, int current) =>
    showDialog<int>(
      context: context,
      builder: (context) => _ColourDialog(current: current),
    );

class _ColourDialog extends StatefulWidget {
  const _ColourDialog({required this.current});

  final int current;

  @override
  State<_ColourDialog> createState() => _ColourDialogState();
}

class _ColourDialogState extends State<_ColourDialog> {
  late int? _argb = widget.current | 0xFF000000;
  late final _hex = TextEditingController(
    text: GraphGroup.formatColor(widget.current),
  );

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _pick(Color colour) {
    setState(() => _argb = colour.toARGB32());
    _hex.text = GraphGroup.formatColor(colour.toARGB32());
  }

  @override
  Widget build(BuildContext context) {
    final argb = _argb;
    return AlertDialog(
      backgroundColor: HudTheme.panel,
      title: Text(
        context.l10n.grGroupColour,
        style: TextStyle(color: Colors.white, fontSize: 16),
      ),
      content: SizedBox(
        width: 260,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (var k = 0; k < GraphNodeStyle.groupColors.length; k++)
                  _swatch(
                    GraphNodeStyle.groupColors[k],
                    GraphNodeStyle.groupColorNames[k],
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('graph.group.hex'),
              controller: _hex,
              onChanged: (text) =>
                  setState(() => _argb = GraphGroup.parseColor(text.trim())),
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'monospace',
                fontSize: 13,
              ),
              decoration: InputDecoration(
                isDense: true,
                labelText: '#RRGGBB',
                labelStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7),
                  fontSize: 12,
                ),
                errorText: argb == null ? context.l10n.grColourHint : null,
              ),
            ),
            if (argb != null && !GraphNodeStyle.readsOnMap(Color(argb)))
              Padding(
                padding: EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Icon(AppIcons.warning, size: 14, color: HudTheme.amber),
                    SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        context.l10n.grLowContrast,
                        style: TextStyle(color: HudTheme.amber, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: Colors.white),
          child: Text(context.l10n.grCancel),
        ),
        FilledButton(
          onPressed: argb == null
              ? null
              : () => Navigator.of(context).pop(argb),
          style: FilledButton.styleFrom(backgroundColor: HudTheme.accent),
          child: Text(context.l10n.grApply),
        ),
      ],
    );
  }

  Widget _swatch(Color colour, String name) {
    final selected = _argb == colour.toARGB32();
    return Tooltip(
      message: name,
      child: Semantics(
        button: true,
        selected: selected,
        label: name,
        onTap: () => _pick(colour),
        excludeSemantics: true,
        child: InkWell(
          onTap: () => _pick(colour),
          customBorder: const CircleBorder(),
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colour,
              border: Border.all(
                color: selected ? Colors.white : Colors.transparent,
                width: 2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
