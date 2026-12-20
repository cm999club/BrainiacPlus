import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_health_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/customize_dashboard_sheet.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_dashboard.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dashboard_fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a switch takes a tile off the board; it waits under «Non '
      'sulla plancia»; Ripristina brings the default back; the Core can be '
      'removed too', (tester) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        ...boardOverrides(registry: registryOf(kBaseTileIds)),
        // Its real metrics poll the machine; the sheet does not need them.
        systemHealthWatchProvider.overrideWith((ref) {}),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: JarvisDashboard())),
      ),
    );
    await tester.pump();

    unawaited(
      showCustomizeDashboardSheet(tester.element(find.byType(JarvisDashboard))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final sheet = find.byType(CustomizeDashboardSheet);
    Finder inSheet(Finder f) => find.descendant(of: sheet, matching: f);
    Finder row(String label) => find.ancestor(
      of: inSheet(find.text(label)),
      matching: find.byType(ListTile),
    );
    Finder switchOf(String label) =>
        find.descendant(of: row(label), matching: find.byType(Switch));
    List<String> boardRows() => [
      for (final e in inSheet(find.byType(ListTile)).evaluate())
        if (tester
            .widget<Switch>(
              find.descendant(
                of: find.byWidget(e.widget),
                matching: find.byType(Switch),
              ),
            )
            .value)
          ((e.widget as ListTile).title! as Text).data!,
    ];
    VoidCallback? ripristina() => tester
        .widget<TextButton>(
          inSheet(find.widgetWithText(TextButton, 'Ripristina')),
        )
        .onPressed;
    List<String> ids() => [
      for (final t in container.read(boardControllerProvider).tiles) t.id,
    ];

    // 1. The default board, in its order, and nothing to restore.
    expect(boardRows(), [
      'Core',
      'Progetti',
      'Autonomia',
      'Riepilogo del giorno',
    ]);
    expect(ripristina(), isNull);

    // 2. Off the board, written at once, waiting below.
    await tester.tap(switchOf('Riepilogo del giorno'));
    expect(container.read(boardControllerProvider).byId('recap'), isNull);
    await tester.pump();
    final saved = (await SharedPreferences.getInstance()).getString(
      BoardController.storageKey,
    );
    expect(saved, isNotNull);
    expect([
      for (final t in (jsonDecode(saved!) as Map)['tiles'] as List)
        (t as Map)['id'],
    ], isNot(contains('recap')));
    expect(inSheet(find.text('Non sulla plancia')), findsOneWidget);
    expect(
      tester.widget<Switch>(switchOf('Riepilogo del giorno')).value,
      isFalse,
    );
    expect(
      tester.getTopLeft(row('Riepilogo del giorno')).dy,
      greaterThan(
        tester.getTopLeft(inSheet(find.text('Non sulla plancia'))).dy,
      ),
    );
    expect(ripristina(), isNotNull);

    // 3. The Core is a widget like the others.
    await tester.tap(switchOf('Core'));
    await tester.pump();
    expect(container.read(boardControllerProvider).byId('core'), isNull);

    // 4. Back to the default board.
    await tester.tap(inSheet(find.text('Ripristina')));
    await tester.pump();
    expect(ids(), ['core', 'projects', 'autonomy', 'recap']);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 3));
  });
}
