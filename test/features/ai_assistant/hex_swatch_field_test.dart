import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/hex_swatch_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

void main() {
  /// A field whose value the test owns, the way the panel owns it.
  Future<void> pump(
    WidgetTester t, {
    String? initialHex = '#6366F1',
    bool nullable = false,
    required List<BrandColor?> changes,
    List<bool>? validity,
    Future<String?> Function()? clipboard,
    Widget Function(Widget field)? around,
  }) async {
    var value = initialHex == null ? null : BrandColor(initialHex);
    final wrap = around ?? (w) => w;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: wrap(
            Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 260,
                child: StatefulBuilder(
                  builder: (context, setState) => HexSwatchField(
                    label: 'Primario',
                    value: value,
                    nullable: nullable,
                    readClipboard: clipboard,
                    onValidChanged: validity?.add,
                    onChanged: (c) {
                      changes.add(c);
                      setState(() => value = c);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder input() => find.byKey(const Key('hex-input'));
  final chip = find.byKey(const Key('hex-chip'));
  String text(WidgetTester t) => t.widget<TextField>(input()).controller!.text;
  Color? swatch(WidgetTester t) {
    final box = t.widget<Container>(find.byKey(const Key('hex-swatch')));
    return (box.decoration as BoxDecoration?)?.color;
  }

  testWidgets('at the right edge the picker stays in the window', (t) async {
    t.view.physicalSize = const Size(390, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await pump(
      t,
      changes: [],
      around: (w) =>
          Padding(padding: const EdgeInsets.only(left: 270), child: w),
    );
    await t.tap(chip);
    await t.pumpAndSettle();
    final box = t.getRect(find.byType(TapRegion).last);
    expect(box.right, lessThanOrEqualTo(390));
    expect(box.left, greaterThanOrEqualTo(0));
  });

  testWidgets('shows the colour as a swatch and as its hex', (t) async {
    await pump(t, changes: []);
    expect(text(t), '#6366F1');
    expect(swatch(t), BrandColor('#6366F1').color);
    expect(find.text('Primario'), findsOneWidget);
  });

  testWidgets('typing #6366f1 normalises it to #6366F1 and moves the swatch', (
    t,
  ) async {
    final changes = <BrandColor?>[];
    await pump(t, initialHex: '#000000', changes: changes);
    expect(swatch(t), BrandColor('#000000').color);

    await t.enterText(input(), '#6366f1');
    await t.pump();

    expect(text(t), '#6366F1');
    expect(changes, [BrandColor('#6366F1')]);
    expect(swatch(t), BrandColor('#6366F1').color);
    expect(find.text('Colore non valido'), findsNothing);
  });

  testWidgets('the # may be left out', (t) async {
    final changes = <BrandColor?>[];
    await pump(t, changes: changes);
    await t.enterText(input(), 'ff8800');
    await t.pump();
    expect(text(t), '#FF8800');
    expect(changes, [BrandColor('#FF8800')]);
  });

  testWidgets('an invalid hex says so, changes nothing and tells the owner', (
    t,
  ) async {
    final changes = <BrandColor?>[];
    final validity = <bool>[];
    await pump(t, changes: changes, validity: validity);

    await t.enterText(input(), '#6366');
    await t.pump();
    expect(find.text('Colore non valido'), findsOneWidget);
    expect(changes, isEmpty);
    expect(swatch(t), BrandColor('#6366F1').color, reason: 'last good colour');
    expect(validity, [false]);

    // Still invalid: said once.
    await t.enterText(input(), '#63666');
    await t.pump();
    expect(validity, [false]);

    await t.enterText(input(), '#00ff00');
    await t.pump();
    expect(find.text('Colore non valido'), findsNothing);
    expect(changes, [BrandColor('#00FF00')]);
    expect(validity, [false, true]);
  });

  testWidgets('a required colour cannot be empty', (t) async {
    final changes = <BrandColor?>[];
    await pump(t, changes: changes);
    await t.enterText(input(), '');
    await t.pump();
    expect(find.text('Colore non valido'), findsOneWidget);
    expect(changes, isEmpty);
  });

  testWidgets('an optional colour may be emptied: that is «none»', (t) async {
    final changes = <BrandColor?>[];
    await pump(t, nullable: true, changes: changes);
    await t.enterText(input(), '');
    await t.pump();
    expect(find.text('Colore non valido'), findsNothing);
    expect(changes, [null]);
  });

  testWidgets('the owner can change the value from outside', (t) async {
    var value = BrandColor('#6366F1');
    late StateSetter set;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return HexSwatchField(
                label: 'Primario',
                value: value,
                onChanged: (_) {},
              );
            },
          ),
        ),
      ),
    );
    set(() => value = BrandColor('#112233'));
    await t.pump();
    expect(text(t), '#112233');
    expect(swatch(t), BrandColor('#112233').color);
  });

  group('the popover', () {
    testWidgets('opens on the chip with three sliders', (t) async {
      await pump(t, changes: []);
      expect(find.byType(Slider), findsNothing);
      await t.tap(find.byKey(const Key('hex-chip')));
      await t.pump();
      expect(find.byType(Slider), findsNWidgets(3));
      expect(find.text('Tonalità'), findsOneWidget);
      expect(find.text('Saturazione'), findsOneWidget);
      expect(find.text('Luminosità'), findsOneWidget);
    });

    testWidgets('a slider changes the colour as it moves', (t) async {
      final changes = <BrandColor?>[];
      await pump(t, initialHex: '#FF0000', changes: changes);
      await t.tap(find.byKey(const Key('hex-chip')));
      await t.pump();

      // Hue 0 → 120: red to green.
      t.widget<Slider>(find.byType(Slider).first).onChanged!(120);
      await t.pump();
      expect(changes.last, BrandColor('#00FF00'));
      expect(text(t), '#00FF00');
    });

    testWidgets('closes on a tap outside, and the chip toggles it', (t) async {
      await pump(t, changes: []);
      await t.tap(find.byKey(const Key('hex-chip')));
      await t.pump();
      expect(find.byType(Slider), findsNWidgets(3));

      await t.tap(find.byKey(const Key('hex-chip')));
      await t.pump();
      expect(find.byType(Slider), findsNothing);

      await t.tap(find.byKey(const Key('hex-chip')));
      await t.pump();
      await t.tapAt(const Offset(700, 500));
      await t.pump();
      expect(find.byType(Slider), findsNothing);
    });

    testWidgets('«Incolla» takes the colour on the clipboard', (t) async {
      final changes = <BrandColor?>[];
      await pump(t, changes: changes, clipboard: () async => ' #0a0b0c\n');
      await t.tap(find.byKey(const Key('hex-chip')));
      await t.pump();
      await t.tap(find.text('Incolla'));
      await t.pump();
      expect(changes, [BrandColor('#0A0B0C')]);
      expect(text(t), '#0A0B0C');
    });

    testWidgets('«Incolla» with something else says «Colore non valido»', (
      t,
    ) async {
      final changes = <BrandColor?>[];
      await pump(t, changes: changes, clipboard: () async => 'ciao');
      await t.tap(find.byKey(const Key('hex-chip')));
      await t.pump();
      await t.tap(find.text('Incolla'));
      await t.pump();
      expect(changes, isEmpty);
      expect(find.text('Colore non valido'), findsOneWidget);
    });

    testWidgets('an empty clipboard says the same', (t) async {
      await pump(t, changes: [], clipboard: () async => null);
      await t.tap(find.byKey(const Key('hex-chip')));
      await t.pump();
      await t.tap(find.text('Incolla'));
      await t.pump();
      expect(find.text('Colore non valido'), findsOneWidget);
    });

    testWidgets(
      'an optional colour offers «Nessuno»; a required one does not',
      (t) async {
        final changes = <BrandColor?>[];
        await pump(t, nullable: true, changes: changes);
        await t.tap(find.byKey(const Key('hex-chip')));
        await t.pump();
        await t.tap(find.widgetWithText(TextButton, 'Nessuno'));
        await t.pump();
        expect(changes, [null]);
        expect(text(t), '');
      },
    );

    testWidgets('a required colour has no «Nessuno»', (t) async {
      await pump(t, changes: []);
      await t.tap(find.byKey(const Key('hex-chip')));
      await t.pump();
      expect(find.widgetWithText(TextButton, 'Nessuno'), findsNothing);
    });

    testWidgets('Esc closes it and leaves the colour where the sliders put '
        'it', (t) async {
      final changes = <BrandColor?>[];
      await pump(t, initialHex: '#FF0000', changes: changes);
      await t.tap(chip);
      await t.pump();
      t.widget<Slider>(find.byType(Slider).first).onChanged!(120);
      await t.pump();
      expect(changes, [BrandColor('#00FF00')]);

      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(find.byType(Slider), findsNothing);
      expect(changes, [BrandColor('#00FF00')], reason: 'Esc changes nothing');
      expect(text(t), '#00FF00');
      expect(swatch(t), BrandColor('#00FF00').color);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'hex-chip',
        reason: 'the focus goes back to the chip that opened it',
      );
    });

    testWidgets('Esc from the hex field closes it too, and with it closed '
        'Esc is left to the page', (t) async {
      var pageEsc = 0;
      await pump(
        t,
        changes: [],
        around: (field) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () => pageEsc++,
          },
          child: field,
        ),
      );
      await t.tap(input());
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(pageEsc, 1, reason: 'no popover: Esc is the page\'s');

      await t.tap(chip);
      await t.pump();
      // Back in the field: one tap region with the popover, which stays.
      await t.tap(input());
      await t.pump();
      expect(find.byType(Slider), findsNWidgets(3));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(find.byType(Slider), findsNothing);
      expect(pageEsc, 1, reason: 'Esc closed the popover and nothing else');
      expect(text(t), '#6366F1');
    });
  });

  group('labels', () {
    testWidgets('the chip says which colour it is and what it holds', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      await pump(t, changes: []);
      expect(
        t.getSemantics(chip),
        isSemantics(
          label: 'Primario: #6366F1',
          tooltip: 'Scegli il colore',
          isButton: true,
          hasTapAction: true,
        ),
      );
      expect(findTooltip('Scegli il colore'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('an empty optional colour says «nessuno»', (t) async {
      final semantics = t.ensureSemantics();
      await pump(t, initialHex: null, nullable: true, changes: []);
      expect(
        t.getSemantics(chip),
        isSemantics(label: 'Primario: nessuno', isButton: true),
      );
      semantics.dispose();
    });

    testWidgets('the popover names the colour, and each slider its channel', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      await pump(t, changes: []);
      await t.tap(chip);
      await t.pump();
      expect(find.bySemanticsLabel('Colore Primario'), findsOneWidget);
      for (final (i, channel) in [
        (0, 'Tonalità'),
        (1, 'Saturazione'),
        (2, 'Luminosità'),
      ]) {
        expect(
          t.getSemantics(find.byType(Slider).at(i)),
          isSemantics(label: channel, isSlider: true),
          reason: channel,
        );
      }
      semantics.dispose();
    });
  });
}
