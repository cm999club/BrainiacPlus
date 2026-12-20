import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/git_history/ai_context.dart';
import 'package:brainiac_plus/core/git_history/history_notes.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/dashboard/history/history_explainer.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';

class _Llm extends OllamaService {
  _Llm(this.chunks, {this.fail = false});
  final List<String> chunks;
  final bool fail;
  List<ChatMessage>? asked;
  ModelParams? params;

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    asked = messages;
    this.params = params;
    for (final c in chunks) {
      yield c;
    }
    if (fail) throw StateError('modello giù');
  }
}

const _params = ModelParams(use: ModelUse.historyExplainer);

void main() {
  test('summarize asks for two lines and a risk, through the gate', () async {
    final llm = _Llm(['Aggiunge x.\n', 'Rischio: basso']);
    final gate = InferenceGate();
    final ex = HistoryExplainer(llm: llm, params: () => _params, gate: gate);
    final out = await ex.summarize('Commit: feat: x').join();
    expect(out, 'Aggiunge x.\nRischio: basso');
    expect(llm.asked!.first.content, contains('Rischio: basso|medio|alto'));
    expect(llm.asked!.last.content, 'Commit: feat: x');
    expect(llm.params, _params);
    expect(gate.busy, isFalse);
  });

  test('the gate is left even when the stream fails', () async {
    final gate = InferenceGate();
    final ex = HistoryExplainer(
      llm: _Llm(['a'], fail: true),
      params: () => _params,
      gate: gate,
    );
    await expectLater(ex.answer('ctx', 'perché?').join(), throwsStateError);
    expect(gate.busy, isFalse);
  });

  test('explainBlock and answer carry the block and the question', () async {
    final llm = _Llm(['ok']);
    final ex = HistoryExplainer(
      llm: llm,
      params: () => _params,
      gate: InferenceGate(),
    );
    await ex.explainBlock('ctx', '+nuova riga').join();
    expect(llm.asked!.last.content, contains('+nuova riga'));
    await ex.answer('ctx', 'Può rompere qualcosa?').join();
    expect(llm.asked!.last.content, contains('Può rompere qualcosa?'));
  });

  test('block and question are clipped within the context ceiling', () async {
    final llm = _Llm(['ok']);
    final ex = HistoryExplainer(
      llm: llm,
      params: () => _params,
      gate: InferenceGate(),
    );
    final ctx = 'c' * (kAiContextChars - kAiAskReserve);
    await ex.explainBlock(ctx, '+riga\n' * 5000).join();
    expect(llm.asked!.last.content.length, lessThanOrEqualTo(kAiContextChars));
    expect(llm.asked!.last.content, startsWith(ctx));
    await ex.answer(ctx, 'perché? ' * 5000).join();
    expect(llm.asked!.last.content.length, lessThanOrEqualTo(kAiContextChars));
    expect(llm.asked!.last.content, contains('Domanda: perché?'));
  });

  test('commitMessage passes the style and the options', () async {
    final llm = _Llm(['feat: x']);
    final ex = HistoryExplainer(
      llm: llm,
      params: () => _params,
      gate: InferenceGate(),
    );
    await ex
        .commitMessage(
          'ctx',
          style: commitStyleHint(const []),
          shorter: true,
          italian: true,
        )
        .join();
    final system = llm.asked!.first.content;
    expect(system, contains('semantic commit message'));
    expect(system, contains('più breve'));
    expect(system, contains('in italiano'));
  });

  test('canAutoSummarize only with a free gate', () {
    final gate = InferenceGate();
    expect(canAutoSummarize(gate), isTrue);
    gate.enter();
    expect(canAutoSummarize(gate), isFalse);
    gate.leave();
  });

  group('ExplainNotifier', () {
    test('streams, then done', () async {
      final n = ExplainNotifier();
      await n.run((_) => Stream.fromIterable(['a', 'b']));
      expect(n.state.text, 'ab');
      expect(n.state.status, ExplainStatus.done);
      expect(n.state.risk, Risk.unknown);
    });

    test('stop keeps the text and marks stopped', () async {
      final n = ExplainNotifier();
      final ctrl = StreamController<String>();
      final run = n.run((_) => ctrl.stream);
      ctrl.add('mezza ');
      await Future<void>.delayed(Duration.zero);
      await n.stop();
      expect(n.state.status, ExplainStatus.stopped);
      expect(n.state.text, 'mezza ');
      await ctrl.close();
      await run;
      expect(n.state.status, ExplainStatus.stopped);
    });

    test('a failure is said', () async {
      final n = ExplainNotifier();
      await n.run((_) => Stream.error(StateError('x')));
      expect(n.state.status, ExplainStatus.failed);
      expect(n.state.error, contains('Il modello non ha risposto'));
    });

    test('risk is read from the text', () async {
      final n = ExplainNotifier();
      await n.run((_) => Stream.value('x\nRischio: alto'));
      expect(n.state.risk, Risk.high);
    });
  });

  test('notes round-trip by sha', () async {
    final dir = Directory.systemTemp.createTempSync('notes');
    addTearDown(() => dir.deleteSync(recursive: true));
    const notes = HistoryNotes();
    expect(await notes.read(dir.path), isEmpty);
    await notes.put(dir.path, 'abc', 'Fa x.', Risk.medium);
    final back = await notes.read(dir.path);
    expect(back['abc']!.summary, 'Fa x.');
    expect(back['abc']!.risk, Risk.medium);
  });
}
