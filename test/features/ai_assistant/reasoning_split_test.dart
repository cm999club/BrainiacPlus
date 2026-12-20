import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('splitReasoning', () {
    test('extracts a closed <think> block and cleans the answer', () {
      final r = splitReasoning(
        '<think>let me plan this out\nstep by step</think>Here is the answer.',
      );
      expect(r.reasoning, 'let me plan this out\nstep by step');
      expect(r.answer, 'Here is the answer.');
    });

    test('handles an unclosed <think> (truncated stream)', () {
      final r = splitReasoning('Intro.<think>still thinking about it');
      expect(r.reasoning, 'still thinking about it');
      expect(r.answer, 'Intro.');
    });

    test('no think block: answer is the whole text, reasoning null', () {
      final r = splitReasoning('Just a plain answer.');
      expect(r.reasoning, isNull);
      expect(r.answer, 'Just a plain answer.');
    });

    test('empty think block yields null reasoning', () {
      final r = splitReasoning('<think>   </think>Answer only.');
      expect(r.reasoning, isNull);
      expect(r.answer, 'Answer only.');
    });

    test('is case-insensitive to the tag', () {
      final r = splitReasoning('<THINK>hmm</THINK>done');
      expect(r.reasoning, 'hmm');
      expect(r.answer, 'done');
    });

    test('carries reasoning onto the assistant message', () {
      final split = splitReasoning('<think>weigh options</think>Pick A.');
      final msg = assistantMessage(split.answer, reasoning: split.reasoning);
      expect(msg.reasoning, 'weigh options');
      expect(msg.content, 'Pick A.');
      // Round-trips through persistence.
      final restored = AiMessage.fromJson(msg.toJson());
      expect(restored.reasoning, 'weigh options');
    });
  });
}
