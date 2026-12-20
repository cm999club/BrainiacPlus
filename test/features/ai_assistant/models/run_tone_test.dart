import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec §3.4 (D13): one word per run. The same run had three names
// («Fermata» in Agent Runs, «non superata» in the memory, «fallita» in the
// detail) and two colours; now every surface asks runToneOf.

void main() {
  group('the §3.4 table, row by row', () {
    test('passed, with any stop code → passed, «passata»', () {
      for (final code in [null, ...StopCode.values.map((c) => c.name)]) {
        final t = runToneOf(verdict: 'passed', stopCode: code);
        expect(t.tone, RunTone.passed, reason: '$code');
        expect(t.word, 'passata', reason: '$code');
        expect(t.hint, isNull, reason: '$code');
      }
    });

    test('passedWithConditions, with any stop code → attention, «passata '
        'con riserva»', () {
      for (final code in [null, ...StopCode.values.map((c) => c.name)]) {
        final t = runToneOf(verdict: 'passedWithConditions', stopCode: code);
        expect(t.tone, RunTone.attention, reason: '$code');
        expect(t.word, 'passata con riserva', reason: '$code');
        expect(t.hint, isNull, reason: '$code');
      }
    });

    test('blocked, with any stop code → attention, «bloccata»', () {
      for (final code in [null, ...StopCode.values.map((c) => c.name)]) {
        final t = runToneOf(verdict: 'blocked', stopCode: code);
        expect(t.tone, RunTone.attention, reason: '$code');
        expect(t.word, 'bloccata', reason: '$code');
        expect(t.hint, isNull, reason: '$code');
      }
    });

    test('failed by the engine or a closed app → external, still «fallita», '
        'with a hint', () {
      for (final code in [
        StopCode.transportError,
        StopCode.backendUnavailable,
        StopCode.interrupted,
      ]) {
        final t = runToneOf(verdict: 'failed', stopCode: code.name);
        expect(t.tone, RunTone.external, reason: code.name);
        expect(t.word, 'fallita', reason: code.name);
        expect(t.reason, code.label, reason: code.name);
        expect(t.hint, isNotNull, reason: code.name);
        expect(t.hint, contains('a metà'), reason: code.name);
      }
      expect(
        runToneOf(verdict: 'failed', stopCode: 'backendUnavailable').hint,
        'il motore AI non ha risposto: il file può essere a metà',
      );
      // A communication error is also a reasoning that spent every token
      // (the engine answered) or a request it refused: the hint names the
      // call, never the engine's silence.
      expect(
        runToneOf(verdict: 'failed', stopCode: 'transportError').hint,
        'la chiamata al motore AI non è andata a buon fine: il file può '
        'essere a metà',
      );
      expect(
        runToneOf(verdict: 'failed', stopCode: 'interrupted').hint,
        'l\'app si è chiusa durante l\'esecuzione: il file può essere a metà',
      );
    });

    test('failed for any other reason → failed, «fallita», no hint', () {
      const external = {
        StopCode.transportError,
        StopCode.backendUnavailable,
        StopCode.interrupted,
      };
      for (final code in [
        null,
        ...StopCode.values
            .where((c) => !external.contains(c))
            .map((c) => c.name),
      ]) {
        final t = runToneOf(verdict: 'failed', stopCode: code);
        expect(t.tone, RunTone.failed, reason: '$code');
        expect(t.word, 'fallita', reason: '$code');
        expect(t.hint, isNull, reason: '$code');
      }
    });

    test('no verdict → unknown, the outcome\'s word «(prima dei '
        'verdetti)»', () {
      const words = {
        'completed': 'completata',
        'stopped': 'fermata',
        'cancelled': 'annullata',
        'failed': 'fallita',
        'interrupted': 'interrotta',
        null: 'senza esito',
        'something new': 'senza esito',
      };
      for (final MapEntry(key: outcome, value: word) in words.entries) {
        final t = runToneOf(outcome: outcome);
        expect(t.tone, RunTone.unknown, reason: '$outcome');
        expect(t.word, word, reason: '$outcome');
        expect(t.reason, isNull, reason: '$outcome');
        expect(t.hint, isNull, reason: '$outcome');
        expect(t.text, '$word (prima dei verdetti)', reason: '$outcome');
      }
    });

    test('a verdict the app does not know is no verdict', () {
      final t = runToneOf(verdict: 'maybe', outcome: 'completed');
      expect(t.tone, RunTone.unknown);
      expect(t.word, 'completata');
    });
  });

  group('the reason', () {
    test('is always StopCode.label beside the word', () {
      final t = runToneOf(verdict: 'failed', stopCode: 'transportError');
      expect(t.reason, 'errore di comunicazione');
      expect(t.text, 'fallita · errore di comunicazione');
      expect(
        runToneOf(verdict: 'blocked', stopCode: 'cancelled').text,
        'bloccata · annullata',
      );
      expect(
        runToneOf(
          verdict: 'passedWithConditions',
          stopCode: 'qaGateFailed',
        ).text,
        'passata con riserva · controlli di qualità non superati',
      );
    });

    test('done adds no reason', () {
      final t = runToneOf(verdict: 'passed', stopCode: 'done');
      expect(t.reason, isNull);
      expect(t.text, 'passata');
    });

    test('a reason equal to the word is not said twice', () {
      final t = runToneOf(outcome: 'cancelled', stopCode: 'cancelled');
      expect(t.word, 'annullata');
      expect(t.reason, isNull);
    });

    test('an unknown stop code adds nothing', () {
      expect(runToneOf(verdict: 'failed', stopCode: 'nope').reason, isNull);
    });
  });

  test('runToneOfInfo reads the run\'s verdict, stop code and outcome', () {
    const run = AgentRunInfo(
      nodeId: 'task:1',
      prompt: 'x',
      outcome: 'stopped',
      verdict: RunVerdict.failed,
      stopCode: StopCode.transportError,
    );
    expect(
      runToneOfInfo(run),
      runToneOf(verdict: 'failed', stopCode: 'transportError'),
    );
    expect(
      runToneOfInfo(const AgentRunInfo(nodeId: 'task:2', prompt: 'y')),
      runToneOf(),
    );
  });

  test('equal tones are equal, different ones are not', () {
    expect(
      runToneOf(verdict: 'failed', stopCode: 'transportError'),
      runToneOf(verdict: 'failed', stopCode: 'transportError'),
    );
    expect(
      runToneOf(verdict: 'failed', stopCode: 'transportError').hashCode,
      runToneOf(verdict: 'failed', stopCode: 'transportError').hashCode,
    );
    expect(
      runToneOf(verdict: 'failed', stopCode: 'transportError'),
      isNot(runToneOf(verdict: 'failed', stopCode: 'backendUnavailable')),
    );
  });
}
