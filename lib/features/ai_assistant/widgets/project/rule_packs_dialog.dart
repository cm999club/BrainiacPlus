import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/services/project_kind.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart'
    show RoomAction, RoomActionTone, RoomDialog, RoomDialogSize, showRoomDialog;
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/rule_packs.dart';
import '../../services/project_rules_model.dart';

/// The rules a person picked in the pack gallery, each with its group.
typedef PickedRules = List<({String group, RuleItem item})>;

/// «Pacchetti pronti»: a gallery of [kRulePacks]. A pack shows its rules
/// before anything is added; the ones the project has already are marked and
/// not added again. Answers the picked rules, or null.
Future<PickedRules?> showRulePacksDialog(
  BuildContext context, {
  required String rulesText,
  ProjectKind kind = ProjectKind.unknown,
}) => showRoomDialog<PickedRules>(
  context,
  builder: (_) => RulePacksDialog(rulesText: rulesText, kind: kind),
);

class RulePacksDialog extends StatefulWidget {
  final String rulesText;
  final ProjectKind kind;

  const RulePacksDialog({
    super.key,
    required this.rulesText,
    this.kind = ProjectKind.unknown,
  });

  @override
  State<RulePacksDialog> createState() => _RulePacksDialogState();
}

class _RulePacksDialogState extends State<RulePacksDialog> {
  late final RulesDoc _doc = RulesDoc.parse(widget.rulesText);
  late bool _recommendedOnly = _recommended.isNotEmpty;
  RulePack? _selected;

  /// Per pack, the rules (by index) left unticked.
  final Map<String, Set<int>> _unticked = {};

  List<RulePack> get _recommended => [
    for (final p in kRulePacks)
      if (p.recommendedFor(widget.kind)) p,
  ];

  bool _present(PackRule r) => _doc.rules.any((h) => h.sameTextAs(r.text));

  PickedRules _picked(RulePack p) {
    final off = _unticked[p.id] ?? const {};
    return [
      for (var i = 0; i < p.rules.length; i++)
        if (!off.contains(i) && !_present(p.rules[i]))
          (group: p.rules[i].group, item: p.rules[i].item),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final width = MediaQuery.sizeOf(context).width - 32;
    final wide = width >= 820;
    final shown = _recommendedOnly ? _recommended : kRulePacks;
    final selected = _selected;
    final picked = selected == null ? const <Never>[] : _picked(selected);

    final gallery = ListView(
      key: const ValueKey('packs.list'),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      children: [
        for (final c in RulePackCategory.values)
          if (shown.any((p) => p.category == c)) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
              child: Text(
                t.rlPackCategory(c.name).toUpperCase(),
                style: TextStyle(
                  fontSize: 10.5,
                  letterSpacing: 2,
                  fontWeight: FontWeight.w700,
                  color: Colors.white.withValues(alpha: 0.6),
                ),
              ),
            ),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final p in shown.where((p) => p.category == c))
                  _PackTile(
                    pack: p,
                    selected: p.id == selected?.id,
                    recommended: p.recommendedFor(widget.kind),
                    added: p.presentIn(_doc) == p.rules.length,
                    onTap: () => setState(() => _selected = p),
                  ),
              ],
            ),
          ],
      ],
    );

    final detail = _PackDetail(
      pack: selected,
      isPresent: _present,
      unticked: selected == null
          ? const {}
          : (_unticked[selected.id] ?? const {}),
      onToggle: (i) => setState(() {
        final off = _unticked.putIfAbsent(selected!.id, () => {});
        off.contains(i) ? off.remove(i) : off.add(i);
      }),
    );

    return RoomDialog(
      title: t.rlPacksTitle,
      subtitle: t.rlPacksSubtitle,
      icon: AppIcons.library,
      iconColor: HudTheme.violetSoft,
      size: RoomDialogSize.gallery,
      maxHeight: 720,
      tight: true,
      closeKey: const ValueKey('packs.close'),
      top: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
        child: Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
              key: const ValueKey('packs.filter.recommended'),
              label: Text(t.rlRecommendedOnly),
              selected: _recommendedOnly,
              onSelected: _recommended.isEmpty
                  ? null
                  : (_) => setState(() => _recommendedOnly = true),
            ),
            ChoiceChip(
              key: const ValueKey('packs.filter.all'),
              label: Text('${t.rlAllPacks} · ${kRulePacks.length}'),
              selected: !_recommendedOnly,
              onSelected: (_) => setState(() => _recommendedOnly = false),
            ),
          ],
        ),
      ),
      body: const [],
      panel: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: gallery),
                SizedBox(width: 400, child: detail),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: gallery),
                if (selected != null) Expanded(child: detail),
              ],
            ),
      cancel: RoomAction(
        key: const ValueKey('packs.cancel'),
        label: t.rlCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('packs.add'),
        label: t.rlPackAddN(picked.length),
        icon: AppIcons.add,
        tone: RoomActionTone.primary,
        why: selected == null ? t.rlPackPick : null,
        onPressed: picked.isEmpty
            ? null
            : () => Navigator.of(context).pop<PickedRules>(picked),
      ),
    );
  }
}

class _PackTile extends StatelessWidget {
  final RulePack pack;
  final bool selected, recommended, added;
  final VoidCallback onTap;

  const _PackTile({
    required this.pack,
    required this.selected,
    required this.recommended,
    required this.added,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final color = Color(pack.color);
    return InkWell(
      key: ValueKey('packs.tile.${pack.id}'),
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: 200,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: selected ? 0.10 : 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? HudTheme.accentGlow
                : Colors.white.withValues(alpha: 0.08),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                pack.mark,
                style: TextStyle(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pack.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    pack.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.3,
                      color: Colors.white.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    added
                        ? t.rlPackAdded
                        : recommended
                        ? '${t.rlPackRecommended} · ${t.rlPackRules(pack.rules.length)}'
                        : t.rlPackRules(pack.rules.length),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: added
                          ? HudTheme.ok
                          : recommended
                          ? HudTheme.accentGlow
                          : Colors.white54,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PackDetail extends StatelessWidget {
  final RulePack? pack;
  final bool Function(PackRule) isPresent;
  final Set<int> unticked;
  final ValueChanged<int> onToggle;

  const _PackDetail({
    required this.pack,
    required this.isPresent,
    required this.unticked,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final p = pack;
    return Container(
      key: const ValueKey('packs.detail'),
      margin: const EdgeInsets.fromLTRB(0, 4, 20, 20),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: p == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  t.rlPackPick,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                Text(
                  p.name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  p.summary,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.65),
                  ),
                ),
                const SizedBox(height: 10),
                for (var i = 0; i < p.rules.length; i++)
                  _PackRuleRow(
                    key: ValueKey('packs.rule.${p.id}.$i'),
                    rule: p.rules[i],
                    present: isPresent(p.rules[i]),
                    ticked: !unticked.contains(i),
                    onTap: () => onToggle(i),
                  ),
              ],
            ),
    );
  }
}

class _PackRuleRow extends StatelessWidget {
  final PackRule rule;
  final bool present, ticked;
  final VoidCallback onTap;

  const _PackRuleRow({
    super.key,
    required this.rule,
    required this.present,
    required this.ticked,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return InkWell(
      onTap: present ? null : onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              present
                  ? AppIcons.checkCircle
                  : (ticked ? AppIcons.check : AppIcons.circle),
              size: 16,
              color: present
                  ? Colors.white38
                  : (ticked ? HudTheme.ok : Colors.white38),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    rule.text,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: Colors.white.withValues(
                        alpha: present ? 0.45 : 0.9,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      rule.group,
                      rule.must ? t.rlMust : t.rlPreference,
                      if (present) t.rlPackAlready,
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: rule.must && !present
                          ? HudTheme.accent
                          : Colors.white54,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
