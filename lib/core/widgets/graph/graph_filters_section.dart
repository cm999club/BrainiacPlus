import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/graph_query.dart';
import '../../graph/graph_view_settings.dart';
import '../../theme/app_icons.dart';
import 'graph_query_field.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// How many of [filters] differ from the defaults: the header's «N filtri
/// attivi».
int activeFilterCount(GraphFilters filters) {
  const d = GraphFilters();
  return [
    filters.query != d.query,
    filters.orphans != d.orphans,
    filters.tests != d.tests,
    filters.docs != d.docs,
    filters.libraries != d.libraries,
    filters.platforms != d.platforms,
  ].where((differs) => differs).length;
}

/// The panel's «Filtri» (spec F3 §2.5, §6.3): «Filtra» and «Orfani», and
/// on the code graph ([code]) «Test», «Documenti» and «Librerie», and
/// «Piattaforme» where there are [platforms]. They take nodes out of the
/// map, which resettles warm.
///
/// «Filtra» applies on Enter, when the field loses the focus or [applyPause]
/// after the last key, so typing a path never restarts the layout at each
/// character. A query in error says why under the field and changes
/// nothing: the last valid filter stays.
class GraphFiltersSection extends StatefulWidget {
  const GraphFiltersSection({
    super.key,
    required this.filters,
    required this.fields,
    required this.onChanged,
    this.suggestions = const [],
    this.code = false,
    this.platforms = false,
  });

  static const applyPause = Duration(milliseconds: 500);

  final GraphFilters filters;

  /// The fields the graph's queries know.
  final Set<String> fields;

  final List<QuerySuggestion> suggestions;

  /// A project's code: the test files, the documents and the libraries
  /// have a switch each (off by default).
  final bool code;

  /// A Flutter project's code with platform folders: they have a switch
  /// too, «Piattaforme» (off by default).
  final bool platforms;

  /// New filters to apply (never with a query in error).
  final ValueChanged<GraphFilters> onChanged;

  @override
  State<GraphFiltersSection> createState() => _GraphFiltersSectionState();
}

class _GraphFiltersSectionState extends State<GraphFiltersSection> {
  late final _query = TextEditingController(text: widget.filters.query);
  Timer? _pause;

  @override
  void didUpdateWidget(GraphFiltersSection old) {
    super.didUpdateWidget(old);
    // Cambiato da fuori («Azzera», ⏷): il campo lo mostra.
    final next = widget.filters.query;
    if (next != old.filters.query && _query.text.trim() != next) {
      _pause?.cancel();
      _query.text = next;
    }
  }

  @override
  void dispose() {
    _pause?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    _pause?.cancel();
    _pause = Timer(GraphFiltersSection.applyPause, _apply);
  }

  void _apply() {
    _pause?.cancel();
    _pause = null;
    if (!mounted) return;
    final text = _query.text.trim();
    if (text == widget.filters.query) return;
    if (!GraphQuery.parse(text, fields: widget.fields).isValid) return;
    widget.onChanged(widget.filters.copyWith(query: text));
  }

  @override
  Widget build(BuildContext context) {
    final filters = widget.filters;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            context.l10n.grFilter,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 12,
            ),
          ),
        ),
        GraphQueryField(
          fieldKey: const ValueKey('graph.filter'),
          controller: _query,
          fields: widget.fields,
          suggestions: widget.suggestions,
          hintText: context.l10n.grFilterHint,
          icon: AppIcons.funnel,
          onChanged: _onChanged,
          onSubmitted: _apply,
          onFocusLost: _apply,
        ),
        const SizedBox(height: 6),
        GraphSwitchRow(
          switchKey: const ValueKey('graph.filter.orphans'),
          label: context.l10n.grOrphans,
          hint: context.l10n.grOrphansHint,
          value: filters.orphans,
          onChanged: (on) => widget.onChanged(filters.copyWith(orphans: on)),
        ),
        if (widget.code) ...[
          GraphSwitchRow(
            switchKey: const ValueKey('graph.filter.tests'),
            label: context.l10n.grTests,
            hint: context.l10n.grTestsHint,
            value: filters.tests,
            onChanged: (on) => widget.onChanged(filters.copyWith(tests: on)),
          ),
          GraphSwitchRow(
            switchKey: const ValueKey('graph.filter.docs'),
            label: context.l10n.grDocs,
            hint: context.l10n.grDocsHint,
            value: filters.docs,
            onChanged: (on) => widget.onChanged(filters.copyWith(docs: on)),
          ),
          GraphSwitchRow(
            switchKey: const ValueKey('graph.filter.libraries'),
            label: context.l10n.grLibraries,
            hint: context.l10n.grLibrariesHint,
            value: filters.libraries,
            onChanged: (on) =>
                widget.onChanged(filters.copyWith(libraries: on)),
          ),
          if (widget.platforms)
            GraphSwitchRow(
              switchKey: const ValueKey('graph.filter.platforms'),
              label: context.l10n.grPlatforms,
              hint: 'android/, ios/, linux/, … di Flutter',
              value: filters.platforms,
              onChanged: (on) =>
                  widget.onChanged(filters.copyWith(platforms: on)),
            ),
        ],
      ],
    );
  }
}

/// A label, a short hint and a switch, the whole row a toggle for screen
/// readers: the panel's on/off settings («Orfani», «Frecce», …).
class GraphSwitchRow extends StatelessWidget {
  const GraphSwitchRow({
    super.key,
    required this.switchKey,
    required this.label,
    required this.hint,
    required this.value,
    required this.onChanged,
    this.disabledReason,
  });

  final Key switchKey;
  final String label;
  final String hint;
  final bool value;
  final ValueChanged<bool> onChanged;

  /// Why the switch does nothing here (e.g. «Frecce» on a graph without
  /// directions): it shows off, dimmed, and says why in its tooltip.
  final String? disabledReason;

  @override
  Widget build(BuildContext context) {
    final reason = disabledReason;
    final row = MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: Colors.white.withValues(
                      alpha: reason == null ? 1 : 0.55,
                    ),
                    fontSize: 13,
                  ),
                ),
                Text(
                  hint,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            key: switchKey,
            value: reason == null && value,
            onChanged: reason == null ? onChanged : null,
            activeThumbColor: Colors.white,
            activeTrackColor: HudTheme.accent,
            inactiveThumbColor: Colors.white.withValues(alpha: 0.8),
            inactiveTrackColor: HudTheme.background,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
    return reason == null ? row : Tooltip(message: reason, child: row);
  }
}

/// «N filtri attivi · Azzera», in a header, while the filters differ from
/// the defaults (spec F3 §2.7). [compact] (a narrow window) shows only the
/// number; screen readers still hear the whole phrase.
class GraphFiltersChip extends StatelessWidget {
  const GraphFiltersChip({
    super.key,
    required this.count,
    required this.onReset,
    this.compact = false,
  });

  final int count;
  final VoidCallback onReset;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final phrase = context.l10n.grActiveFilters(count);
    const ink = TextStyle(
      color: Colors.white,
      fontFamily: 'monospace',
      fontSize: 11,
    );
    return Container(
      padding: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(
        color: HudTheme.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(AppIcons.funnel, size: 12, color: HudTheme.accent),
          const SizedBox(width: 6),
          Semantics(
            label: phrase,
            excludeSemantics: true,
            child: compact
                ? Tooltip(
                    message: phrase,
                    child: Text('$count', style: ink),
                  )
                : Text(phrase, style: ink),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '·',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 11,
              ),
            ),
          ),
          Semantics(
            button: true,
            label: context.l10n.grResetFiltersThe,
            // L'azione sul nodo stesso: excludeSemantics toglie quella
            // dell'InkWell.
            onTap: onReset,
            excludeSemantics: true,
            child: InkWell(
              onTap: onReset,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: EdgeInsets.fromLTRB(0, 4, 10, 4),
                child: Text(
                  context.l10n.grReset,
                  style: TextStyle(
                    color: HudTheme.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the map shows when the filters take every node out.
class GraphNoNodesState extends StatelessWidget {
  const GraphNoNodesState({super.key, required this.onReset, this.reason});

  final VoidCallback onReset;

  /// Why nothing is left, when the screen knows («Nessuna esecuzione ha
  /// ancora scritto in questo progetto» for a filter on the runs); under
  /// the title.
  final String? reason;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            AppIcons.funnel,
            size: 40,
            color: HudTheme.accent.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 12),
          Text(
            context.l10n.grNoNodes,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (reason case final reason?) ...[
            const SizedBox(height: 6),
            Text(
              reason,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.75),
                fontSize: 12,
              ),
            ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onReset,
            icon: const Icon(AppIcons.replay, size: 14),
            label: Text(context.l10n.grResetFilters),
            style: OutlinedButton.styleFrom(
              foregroundColor: HudTheme.accent,
              side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.6)),
            ),
          ),
        ],
      ),
    );
  }
}
