import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_core.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _presence = JarvisPresence(
  mood: JarvisMood.idle,
  line: 'In ascolto',
  queued: 0,
  running: 2,
);

Future<void> pump(WidgetTester tester, {required bool reduceMotion}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: JarvisCore(presence: _presence, reduceMotion: reduceMotion),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('col risparmio acceso il Core smette di ridisegnarsi', (
    tester,
  ) async {
    // La prova è che non ci sono più frame in coda: senza risparmio il clock
    // gira in loop e ogni pump ne chiede un altro.
    await pump(tester, reduceMotion: true);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('senza risparmio il Core respira', (tester) async {
    await pump(tester, reduceMotion: false);
    expect(tester.binding.hasScheduledFrame, isTrue);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('lo stato resta leggibile anche da fermo', (tester) async {
    // Quello che si perde è l'atmosfera, non l'informazione: il numero di
    // agenti e il suo colore non si muovono comunque.
    await pump(tester, reduceMotion: true);

    expect(find.text('BRAINIAC'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('AGENTI'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('si accende e si spegne a runtime, non solo all\'avvio', (
    tester,
  ) async {
    await pump(tester, reduceMotion: false);
    expect(tester.binding.hasScheduledFrame, isTrue);

    await pump(tester, reduceMotion: true);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await pump(tester, reduceMotion: false);
    expect(tester.binding.hasScheduledFrame, isTrue);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced-motion di sistema vale quanto l\'interruttore', (
    tester,
  ) async {
    // Requisito di accessibilità dello stile HUD, non un extra.
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: Center(child: JarvisCore(presence: _presence)),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
