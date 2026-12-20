import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/answer_stats.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/answer_meta.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/reasoning_panel.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../support/find_model_logo.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('an answer shows its tokens, speed and time under it', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        MessageBubble(
          message: AiMessage(
            id: '1',
            role: 'assistant',
            content: 'Fa 4.',
            timestamp: DateTime(2026, 10, 9),
            stats: const AnswerStats(
              totalMs: 18000,
              firstTokenMs: 1000,
              completionTokens: 1240,
              promptTokens: 300,
              reportedTokensPerSecond: 41,
              model: 'qwen3.8-27b',
            ),
          ),
        ),
      ),
    );

    expect(find.text('1,2k token · 41 tok/s · 18 s'), findsOneWidget);
  });

  testWidgets('an answer saved before the stats existed shows no meta line', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        MessageBubble(
          message: AiMessage(
            id: '1',
            role: 'assistant',
            content: 'Fa 4.',
            timestamp: DateTime(2026, 10, 9),
          ),
        ),
      ),
    );

    expect(find.textContaining('tok/s'), findsNothing);
  });

  group('the tooltip names the source of every number', () {
    String tooltip(WidgetTester tester) =>
        tester.widget<Tooltip>(find.byType(Tooltip)).message!;

    testWidgets('live: the last two seconds, from the app', (tester) async {
      await tester.pumpWidget(
        _host(
          const AnswerMeta(
            stats: AnswerStats(
              totalMs: 4000,
              firstTokenMs: 1000,
              estimatedTokens: 120,
              measuredTokensPerSecond: 41,
              live: true,
            ),
          ),
        ),
      );
      final text = tooltip(tester);
      expect(text, contains('Velocità: 41,0 tok/s (ultimi 2 s, dall\'app)'));
      expect(
        text,
        contains('stimati dal flusso: il server non li ha riportati'),
      );
    });

    testWidgets('done: measured by the server, by the app, or estimated', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const AnswerMeta(
            stats: AnswerStats(
              totalMs: 18000,
              firstTokenMs: 1000,
              completionTokens: 1240,
              reportedTokensPerSecond: 41,
            ),
          ),
        ),
      );
      expect(tooltip(tester), contains('tok/s (misurata dal server)'));
      expect(tooltip(tester), isNot(contains('stimati')));

      await tester.pumpWidget(
        _host(
          const AnswerMeta(
            stats: AnswerStats(
              totalMs: 18000,
              firstTokenMs: 1000,
              estimatedTokens: 700,
              measuredTokensPerSecond: 38.4,
            ),
          ),
        ),
      );
      expect(tooltip(tester), contains('tok/s (misurata dall\'app)'));
      expect(tooltip(tester), isNot(contains('ultimi 2 s')));

      await tester.pumpWidget(
        _host(
          const AnswerMeta(
            stats: AnswerStats(
              totalMs: 18000,
              firstTokenMs: 1000,
              estimatedTokens: 700,
            ),
          ),
        ),
      );
      expect(tooltip(tester), contains('tok/s (stimata dall\'app)'));
    });
  });

  testWidgets('the reasoning says how long it is thinking, then thought', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const ReasoningPanel(
          reasoning: 'penso',
          live: true,
          initiallyExpanded: true,
          thinkingMs: 8000,
        ),
      ),
    );
    expect(find.text('Sta ragionando'), findsOneWidget);
    expect(find.textContaining('8 s'), findsOneWidget);

    await tester.pumpWidget(
      _host(const ReasoningPanel(reasoning: 'penso', thinkingMs: 12000)),
    );
    expect(find.text('Ha ragionato'), findsOneWidget);
    expect(find.textContaining('12 s'), findsOneWidget);
  });

  group('il logo del modello', () {
    const stats = AnswerStats(
      totalMs: 18000,
      firstTokenMs: 1000,
      completionTokens: 1240,
      promptTokens: 300,
      reportedTokensPerSecond: 41,
      model: 'qwen3.8-27b',
    );

    testWidgets('the line starts with the logo of the model that wrote the '
        'answer; its text and tooltip stay as they were', (tester) async {
      await tester.pumpWidget(_host(const AnswerMeta(stats: stats)));
      expect(findModelLogo(ModelMaker.qwen, size: 12), findsOneWidget);
      final line = find.text('1,2k token · 41 tok/s · 18 s');
      expect(line, findsOneWidget);
      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: line, matching: find.byType(Tooltip)).first,
      );
      expect(tooltip.message, contains('Modello: qwen3.8-27b'));
    });

    testWidgets('a model with no known maker, or none, draws no logo', (
      tester,
    ) async {
      for (final model in ['foo-bar', null]) {
        await tester.pumpWidget(
          _host(
            AnswerMeta(
              stats: AnswerStats(
                totalMs: 18000,
                completionTokens: 1240,
                reportedTokensPerSecond: 41,
                model: model,
              ),
            ),
          ),
        );
        expect(find.byType(ModelLogo), findsNothing, reason: '$model');
      }
    });
  });
}
