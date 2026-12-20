import 'package:brainiac_plus/core/platform/panel_windows.dart';
import 'package:brainiac_plus/features/dashboard/screens/panel_window.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('una finestra senza pannello lo dice invece di restare bianca', (
    tester,
  ) async {
    await tester.pumpWidget(PanelWindowApp.fromArgument('{}'));
    await tester.pump();

    expect(find.textContaining('non sa cosa mostrare'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('il formato vecchio apre ancora l\'editor di documenti', (
    tester,
  ) async {
    await tester.pumpWidget(
      PanelWindowApp.fromArgument('{"path":"/tmp/mai-esistito.txt"}'),
    );
    await tester.pump();

    // Non «finestra sconosciuta»: la compatibilità è il punto.
    expect(find.textContaining('non sa cosa mostrare'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('il monitor si apre come pannello a sé', (tester) async {
    await tester.pumpWidget(
      PanelWindowApp.fromArgument(
        const PanelWindowArgs(DetachablePanel.monitor).encode(),
      ),
    );
    await tester.pump();

    expect(find.text('La macchina'), findsOneWidget);
    expect(find.text('Processore'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chiusa dal sistema, la finestra smonta il suo pannello: un '
      'terminale nascosto non tiene viva la shell', (tester) async {
    await tester.pumpWidget(PanelWindowApp.fromArgument('{}'));
    await tester.pump();
    expect(find.textContaining('non sa cosa mostrare'), findsOneWidget);

    // What the Linux runner sends when the window's X is clicked.
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      PanelWindowApp.panelChannel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('closed')),
      (_) {},
    );
    await tester.pump();

    expect(find.textContaining('non sa cosa mostrare'), findsNothing);
    expect(find.byType(MaterialApp), findsNothing);
  });
}
