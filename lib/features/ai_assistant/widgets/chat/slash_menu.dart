import 'package:material_ui/material_ui.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../services/skill_catalog.dart';

/// Most rows the `/` menu shows.
const int kSlashMenuRows = 8;

/// The entries the `/` menu offers for [query]: names starting with it
/// first, then names containing it (case-insensitive), catalogue order
/// within each, at most [kSlashMenuRows].
List<SkillEntry> slashMatches(List<SkillEntry> entries, String query) {
  final q = query.trim().toLowerCase();
  final prefix = <SkillEntry>[];
  final inside = <SkillEntry>[];
  for (final e in entries) {
    final name = e.name.toLowerCase();
    if (name.startsWith(q)) {
      prefix.add(e);
    } else if (name.contains(q)) {
      inside.add(e);
    }
  }
  return [...prefix, ...inside].take(kSlashMenuRows).toList();
}

/// The list under a `/` typed in the composer: one row per matching skill,
/// `/name` and its description. Keys (↑/↓, Enter, Esc) stay with the
/// composer, which owns the field; [highlighted] is its cursor.
class SlashMenu extends StatelessWidget {
  final List<SkillEntry> entries;
  final String query;
  final ValueChanged<SkillEntry> onPick;
  final int highlighted;

  const SlashMenu({
    super.key,
    required this.entries,
    required this.query,
    required this.onPick,
    this.highlighted = 0,
  });

  @override
  Widget build(BuildContext context) {
    final rows = slashMatches(entries, query);
    return Container(
      constraints: const BoxConstraints(maxHeight: 420),
      decoration: BoxDecoration(
        color: HudTheme.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 24),
        ],
      ),
      child: rows.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Nessuna skill',
                style: TextStyle(color: Colors.white60, fontSize: 13),
              ),
            )
          : ListView(
              padding: const EdgeInsets.symmetric(vertical: 6),
              shrinkWrap: true,
              children: [
                for (final (i, e) in rows.indexed)
                  _row(e, i == highlighted % rows.length),
              ],
            ),
    );
  }

  Widget _row(SkillEntry e, bool on) => Semantics(
    button: true,
    selected: on,
    child: InkWell(
      onTap: () => onPick(e),
      child: Container(
        color: on ? Colors.white.withValues(alpha: 0.08) : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '/${e.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            if (e.description.isNotEmpty)
              Text(
                e.userOnly
                    ? '${e.description} · solo su richiesta'
                    : e.description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 11),
              ),
          ],
        ),
      ),
    ),
  );
}
