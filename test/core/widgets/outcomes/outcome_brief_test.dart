import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_brief.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final reel = outcomeById('reel')!;

  test('everything chosen is in it, in the order it is read', () {
    expect(
      composeOutcomeBrief(
        italianL10n,
        reel,
        description: ' Come faccio il pane in casa ',
        picked: {...reel.defaults, 'format': '4x5', 'tone': 'fun'},
        points: const ['Sottotitoli', 'Un gancio'],
        materials: const ['forno.jpg'],
      ),
      '# Reel o storia\n'
      '\n'
      'Come faccio il pane in casa\n'
      '\n'
      '- Formato: 4:5\n'
      '- Durata: 30 s\n'
      '- Tono: Divertente\n'
      '\n'
      '## ${italianL10n.npoBriefMust}\n'
      '\n'
      '- Sottotitoli\n'
      '- Un gancio\n'
      '\n'
      '## ${italianL10n.npoBriefMaterials}\n'
      '\n'
      '- `inbox/forno.jpg`\n'
      '\n'
      '## ${italianL10n.npoBriefDelivery}\n'
      '\n'
      '${italianL10n.npoBriefWhere('Un MP4 verticale, 1080×1920.')}',
    );
  });

  test('nothing written: a line to fill, and no empty heading', () {
    final brief = composeOutcomeBrief(italianL10n, outcomeById('free')!);
    expect(brief, contains('[${italianL10n.npoBriefEmpty}]'));
    expect(brief, isNot(contains(italianL10n.npoBriefMust)));
    expect(brief, isNot(contains(italianL10n.npoBriefMaterials)));
  });

  test('an option this version does not know is left out', () {
    expect(
      composeOutcomeBrief(italianL10n, reel, picked: const {'format': '21x9'}),
      isNot(contains('Formato')),
    );
  });
}
