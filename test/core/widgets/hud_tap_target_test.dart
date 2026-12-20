import 'package:brainiac_plus/core/widgets/hud_tap_target.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tab_reach.dart';

// F4-ADV-UXP-02/03: the run chips and headers were a GestureDetector under
// a Semantics that only said «button»: no tap for a screen reader, never
// reached with Tab. HudTapTarget is the one way they are built now.

/// A host with no Material ancestor (no Scaffold, no Material): the
/// chat's chips live there too.
Widget _host(Widget child) => MaterialApp(home: Center(child: child));

const _key = ValueKey('target');

void main() {
  testWidgets('without a Material: a tap, Enter and Space all run it', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        HudTapTarget(
          key: _key,
          label: 'fallita · ieri',
          hint: 'Elenca le esecuzioni',
          onTap: () => taps++,
          child: const SizedBox(width: 80, height: 20),
        ),
      ),
    );
    await tester.tap(find.byKey(_key));
    expect(taps, 1);
    expect(await tabTo(tester, find.byKey(_key)), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(taps, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(taps, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one node: its label and hint, a focusable button that taps', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        HudTapTarget(
          key: _key,
          label: 'fallita · ieri',
          hint: 'Elenca le esecuzioni',
          onTap: () => taps++,
          child: const Text('fallita · ieri e altro testo'),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.byKey(_key)),
      matchesSemantics(
        label: 'fallita · ieri',
        hint: 'Elenca le esecuzioni',
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('fallita · ieri'));
    expect(taps, 1);
  });

  testWidgets('with the keyboard focus on it, a border says so', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        HudTapTarget(
          key: _key,
          label: 'x',
          onTap: () {},
          child: const SizedBox(width: 40, height: 20),
        ),
      ),
    );
    Border? border() {
      final box = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byKey(_key),
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.position == DecorationPosition.foreground,
          ),
        ),
      );
      return (box.decoration as BoxDecoration).border as Border?;
    }

    expect(border(), isNull);
    expect(await tabTo(tester, find.byKey(_key)), isTrue);
    await tester.pump();
    // Violet: never the colour of a run's tone, nor the coral accent that
    // reads as one.
    expect(border()?.top.color, HudTheme.violetSoft);
    expect(find.byType(Material), findsNothing);
  });

  testWidgets('without onTap: a label only, no button, not in the Tab order', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const HudTapTarget(
          key: _key,
          label: 'fallita · ieri',
          hint: 'Elenca le esecuzioni',
          onTap: null,
          child: SizedBox(width: 80, height: 20),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.byKey(_key)),
      matchesSemantics(label: 'fallita · ieri'),
    );
    expect(await tabTo(tester, find.byKey(_key), max: 5), isFalse);
  });
}
