import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_voice_line.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, JarvisPresence presence) {
  return tester.pumpWidget(
    ProviderScope(
      overrides: [jarvisPresenceProvider.overrideWithValue(presence)],
      child: const MaterialApp(home: Scaffold(body: JarvisVoiceLine())),
    ),
  );
}

void main() {
  testWidgets('speaks the presence line', (tester) async {
    await _pump(
      tester,
      const JarvisPresence(
        mood: JarvisMood.thinking,
        line: 'Sto lavorando: 1 agente attivo',
        queued: 0,
        running: 1,
      ),
    );
    expect(find.text('Sto lavorando: 1 agente attivo'), findsOneWidget);
  });

  testWidgets('alert mood renders without overflow in a tight width', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          jarvisPresenceProvider.overrideWithValue(
            const JarvisPresence(
              mood: JarvisMood.alert,
              line: 'Motore di riserva attivo: sto rispondendo da Ollama',
              queued: 0,
              running: 0,
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SizedBox(width: 180, child: JarvisVoiceLine())),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Motore di riserva'), findsOneWidget);
  });
}
