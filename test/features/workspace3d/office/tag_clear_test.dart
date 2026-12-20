// Una targhetta dell'ufficio non copre mai le parole del Core (PRONTO,
// AGENTI): una postazione davanti al Core la spingeva sopra «PRONTO».
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_core.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/office_overlay.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const centre = Offset(500, 350);

  Rect tagAt(({Offset at, bool below}) t) => t.below
      ? Rect.fromLTRB(
          t.at.dx - kTagHalfWidth,
          t.at.dy,
          t.at.dx + kTagHalfWidth,
          t.at.dy + kTagHeight,
        )
      : Rect.fromLTRB(
          t.at.dx - kTagHalfWidth,
          t.at.dy - kTagHeight,
          t.at.dx + kTagHalfWidth,
          t.at.dy,
        );

  test('le parole del Core: piene da 240, più piccole sotto, niente sotto '
      'readoutMinSize', () {
    final full = coreReadoutRect(centre, 300)!;
    expect(full.center, centre);
    expect(full.width, 120);
    final small = coreReadoutRect(centre, 200)!;
    expect(small.width, lessThan(full.width));
    expect(
      coreReadoutRect(centre, JarvisCore.readoutMinSize - 1),
      isNull,
      reason: 'la sfera non mostra le parole',
    );
  });

  test('una targhetta lontana dal Core resta dov\'è', () {
    final readout = coreReadoutRect(centre, 300);
    const at = Offset(900, 200);
    expect(tagClearOf(at, readout), (at: at, below: false));
    expect(tagClearOf(at, null), (at: at, below: false));
  });

  test('davanti al Core (sotto il centro) scende sotto le parole; dietro '
      '(sopra il centro) sale sopra; mai sovrapposta', () {
    final readout = coreReadoutRect(centre, 300)!;
    for (final dy in [-20.0, -5.0, 0.0, 5.0, 20.0, 40.0]) {
      final at = centre + Offset(10, dy);
      final placed = tagClearOf(at, readout);
      expect(tagAt(placed).overlaps(readout), isFalse, reason: 'dy $dy');
      expect(placed.below, dy >= 0, reason: 'dy $dy');
      expect(placed.at.dx, at.dx);
    }
  });
}
