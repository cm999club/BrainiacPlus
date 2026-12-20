import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_refresh_button.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/find_tooltip.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  testWidgets('a small Lucide refresh that says «Ricontrolla»', (tester) async {
    var taps = 0;
    await _pump(tester, SettingsRefreshButton(onPressed: () => taps++));

    expect(findTooltip('Ricontrolla'), findsOneWidget);
    expect(tester.widget<Icon>(find.byIcon(AppIcons.refresh)).size, 16);
    // Piccola accanto allo stato, ma ancora un bersaglio da 32 px.
    final size = tester.getSize(find.byType(SettingsRefreshButton));
    expect(size.width, greaterThanOrEqualTo(32));
    expect(size.height, greaterThanOrEqualTo(32));
    expect(size.height, lessThan(48));

    await tester.tap(find.byType(SettingsRefreshButton));
    expect(taps, 1);
  });

  // La densità compatta toglie 8 px: con la base a 32 su Linux il
  // bersaglio era 24×24, e il test sopra passava solo con il default di
  // Android, dove il tap target imbottito lo porta comunque a 40.
  // Override resettato nel finally, non con addTearDown: quello gira dopo
  // il controllo delle variabili di debug del binding.
  testWidgets('on Linux it is still a 32 px target', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await _pump(tester, SettingsRefreshButton(onPressed: () {}));

      final size = tester.getSize(find.byType(IconButton));
      expect(size.width, greaterThanOrEqualTo(32));
      expect(size.height, greaterThanOrEqualTo(32));
      expect(size.height, lessThan(48));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('the tooltip can name what it re-reads', (tester) async {
    await _pump(
      tester,
      SettingsRefreshButton(onPressed: () {}, tooltip: 'Rileggi adesso'),
    );

    expect(findTooltip('Rileggi adesso'), findsOneWidget);
  });

  testWidgets('while a check runs it cannot be pressed again', (tester) async {
    await _pump(tester, const SettingsRefreshButton(onPressed: null));

    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );
  });
}
