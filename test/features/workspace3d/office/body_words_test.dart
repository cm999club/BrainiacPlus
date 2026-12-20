import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_words.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('il corpo in una frase, con le parole delle scelte chiuse', () {
    const body = BodySpec(
      archetype: BodyArchetype.robot,
      head: BodyHead.visor,
      primary: HudToken.indigo,
      secondary: HudToken.violet,
      accent: HudToken.accent,
      accessories: {BodyAccessory.antenna, BodyAccessory.headphones},
      stature: 0.9,
    );
    expect(
      bodyWords(body, DeskStyle.console),
      'Robot, testa a visiera, indaco e viola con accento corallo, cuffie e '
      'antenna, alto 90 %, scrivania console',
    );
    expect(
      bodyWords(const BodySpec(), DeskStyle.classic),
      contains('senza accessori'),
    );
  });

  test('ogni scelta ha il suo nome, diverso dagli altri', () {
    for (final names in [
      BodyArchetype.values.map(archetypeName),
      BodyHead.values.map(headName),
      BodyAccessory.values.map(accessoryName),
      DeskStyle.values.map(deskName),
      HudToken.values.map(hudTokenName),
    ]) {
      final list = names.toList();
      expect(list.toSet(), hasLength(list.length));
      expect(list, everyElement(isNotEmpty));
    }
  });
}
