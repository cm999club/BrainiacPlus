import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_state.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_rating_colors.dart'
    show inUseLabelColor;
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('engine state', () {
    test('the controller\'s activity comes first, then the probe', () {
      expect(
        engineStateOf(
          LocalAiBackend.ds4,
          up: true,
          activity: EngineActivity.restarting,
        ),
        EngineState.restarting,
      );
      expect(engineStateOf(LocalAiBackend.ds4, up: true), EngineState.on);
      expect(engineStateOf(LocalAiBackend.ds4, up: false), EngineState.off);
      expect(engineStateOf(LocalAiBackend.ds4, up: null), EngineState.checking);
      expect(
        engineStateOf(LocalAiBackend.custom, up: null, probed: false),
        EngineState.unprobed,
      );
    });

    test('the words, said in a sentence', () {
      expect(
        {for (final s in EngineState.values) s: engineStateWord(s)},
        {
          EngineState.checking: 'controllo in corso',
          EngineState.on: 'acceso',
          EngineState.off: 'spento',
          EngineState.starting: 'in avvio',
          EngineState.stopping: 'in arresto',
          EngineState.restarting: 'in riavvio',
          EngineState.unprobed: 'non controllato',
        },
      );
    });

    testWidgets('the pills say the words of the engine cards', (t) async {
      const words = {
        EngineState.checking: 'Controllo…',
        EngineState.on: 'Acceso',
        EngineState.off: 'Spento',
        EngineState.starting: 'Avvio…',
        EngineState.stopping: 'Arresto…',
        EngineState.restarting: 'Riavvio…',
      };
      for (final MapEntry(:key, :value) in words.entries) {
        await t.pumpWidget(
          MaterialApp(home: Scaffold(body: engineStatePill(key))),
        );
        expect(find.text(value), findsOneWidget, reason: '$key');
      }
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: engineStatePill(EngineState.unprobed)),
        ),
      );
      expect(find.byType(StatusPill), findsNothing);
    });

    testWidgets('a pill\'s tone: on is ok, off idle, the rest busy', (t) async {
      const tones = {
        EngineState.checking: StatusTone.busy,
        EngineState.on: StatusTone.ok,
        EngineState.off: StatusTone.idle,
        EngineState.starting: StatusTone.busy,
        EngineState.stopping: StatusTone.busy,
        EngineState.restarting: StatusTone.busy,
      };
      for (final MapEntry(:key, :value) in tones.entries) {
        await t.pumpWidget(
          MaterialApp(home: Scaffold(body: engineStatePill(key))),
        );
        expect(
          t.widget<StatusPill>(find.byType(StatusPill)).tone,
          value,
          reason: '$key',
        );
      }
    });

    testWidgets('«In uso»: coral behind, the in-use ink in front', (t) async {
      await t.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: EngineInUseTag())),
        ),
      );
      final text = t.widget<Text>(find.text('In uso'));
      expect(text.style?.color, inUseLabelColor);
      expect(text.style?.fontSize, 10.5);
      expect(text.style?.fontWeight, FontWeight.w600);
    });
  });
}
