import '../../l10n/l10n.dart';
import '../../project_recipes/project_outcome.dart';
import 'outcome_words.dart';

/// The `brief.md` of a creative project, in the app's language: what it is
/// about, the format and the tone chosen, what must be in it, the material
/// and what comes out at the end. The person reads it, and so does the
/// assistant before it starts.
///
/// [materials]: the names of the files that go in `inbox/`.
String composeOutcomeBrief(
  AppLocalizations t,
  ProjectOutcome outcome, {
  String description = '',
  Map<String, String> picked = const {},
  List<String> points = const [],
  List<String> materials = const [],
}) {
  final about = description.trim();
  final delivery = outcome.deliveryIn(t).trim();
  final chosen = [
    for (final c in outcome.choices)
      if (c.option(picked[c.id]) case final o?)
        '- ${c.labelIn(t)}: ${o.labelIn(t, c)}',
  ];
  return [
    '# ${outcome.labelIn(t)}',
    '',
    about.isEmpty ? '[${t.npoBriefEmpty}]' : about,
    if (chosen.isNotEmpty) ...['', ...chosen],
    if (points.isNotEmpty) ...[
      '',
      '## ${t.npoBriefMust}',
      '',
      for (final p in points) '- $p',
    ],
    if (materials.isNotEmpty) ...[
      '',
      '## ${t.npoBriefMaterials}',
      '',
      for (final m in materials) '- `inbox/$m`',
    ],
    if (delivery.isNotEmpty) ...[
      '',
      '## ${t.npoBriefDelivery}',
      '',
      t.npoBriefWhere(delivery),
    ],
  ].join('\n');
}
