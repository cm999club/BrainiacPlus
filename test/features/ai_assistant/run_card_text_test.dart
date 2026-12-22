import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/run_card_text.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime(2026, 10, 21, 10, 0, 0);

/// A call snapshot with every field defaulted to «nothing yet».
InferenceCallSnapshot _call({
  int id = 1,
  InferenceScope? scope,
  String url = 'http://127.0.0.1:8081',
  bool reserve = false,
  bool streaming = true,
  DateTime? startedAt,
  DateTime? firstTokenAt,
  DateTime? lastDeltaAt,
  DateTime? endedAt,
  DateTime? takenAt,
  InferencePhase phase = InferencePhase.reading,
  int outputTokens = 0,
  bool outputExact = false,
  int? promptTokens,
  int? promptReread,
  PromptProgress? promptProgress,
  double? tokensPerSecond,
  double? finalTokensPerSecond,
  bool finalRateFromServer = false,
  Duration? silentFor,
  Duration? thinking,
  String reasoningTail = '',
  List<String> toolNames = const [],
  String? finishReason,
  CallEnd? end,
}) => InferenceCallSnapshot(
  id: id,
  scope: scope,
  backendUrl: url,
  model: 'qwen3.8-27b',
  reserve: reserve,
  streaming: streaming,
  startedAt: startedAt ?? _t0,
  firstTokenAt: firstTokenAt,
  lastDeltaAt: lastDeltaAt,
  endedAt: endedAt,
  takenAt: takenAt ?? _t0.add(const Duration(seconds: 3)),
  phase: phase,
  outputTokens: outputTokens,
  outputExact: outputExact,
  promptTokens: promptTokens,
  promptReread: promptReread,
  promptProgress: promptProgress,
  tokensPerSecond: tokensPerSecond,
  finalTokensPerSecond: finalTokensPerSecond,
  finalRateFromServer: finalRateFromServer,
  silentFor: silentFor,
  thinking: thinking,
  reasoningTail: reasoningTail,
  toolNames: toolNames,
  finishReason: finishReason,
  end: end,
);

AgentActivity _activity({
  AgentPhase phase = AgentPhase.thinking,
  int stepCount = 1,
  DateTime? waitUntil,
  DateTime? lastStepAt,
}) => AgentActivity(
  startedAt: _t0,
  phase: phase,
  stepCount: stepCount,
  waitUntil: waitUntil,
  lastStepAt: lastStepAt,
);

ScopeTotals _totals({
  int calls = 11,
  int promptTokens = 182000,
  int outputTokens = 9400,
  int generationMs = 240000,
  int? promptReread,
  bool exact = false,
  int? lastContextTokens,
}) => ScopeTotals(
  calls: calls,
  promptTokens: promptTokens,
  outputTokens: outputTokens,
  generationMs: generationMs,
  promptReread: promptReread,
  exact: exact,
  lastContextTokens: lastContextTokens,
);

void main() {
  group('runCardNow — the headline', () {
    final closed = _call(
      end: CallEnd.ok,
      endedAt: _t0.add(const Duration(seconds: 5)),
      toolNames: ['generate'],
    );

    test('a generation says what it makes and how far it is', () {
      final now = runCardNow(
        _activity(),
        closed,
        const RunCardGpuWork(
          stage: RunGenerationStage.running,
          video: true,
          at: 12,
          of: 20,
          text: RunTextModel.paused,
        ),
      );
      expect(now.phase.label, 'genera il video');
      expect(now.phase.glyph, RunCardGlyph.image);
      expect(now.detail, contains('in pausa e torna da solo'));
      expect(now.isPath, isFalse);
      expect(now.progress, 0.6);
      expect(now.progressText, '12 di 20');
    });

    test('before the first step nobody counts: no made-up progress', () {
      final now = runCardNow(
        _activity(),
        closed,
        const RunCardGpuWork(stage: RunGenerationStage.running, of: 0, at: 0),
      );
      expect(now.phase.label, "genera l'immagine");
      expect(now.progress, isNull);
      expect(now.progressText, isNull);
    });

    test('the steps around it: the card, the turn, the saving', () {
      String at(RunGenerationStage stage) => runCardNow(
        _activity(),
        closed,
        RunCardGpuWork(stage: stage),
      ).phase.label;
      expect(at(RunGenerationStage.waitingTurn), 'aspetta la scheda video');
      expect(at(RunGenerationStage.queued), 'aspetta la scheda video');
      expect(at(RunGenerationStage.makingRoom), 'libera la scheda video');
      expect(at(RunGenerationStage.saving), 'salva il risultato');
      expect(at(RunGenerationStage.idle), 'genera');
    });

    test('a job of the ComfyUI page: why it waits, then the way back', () {
      final paused = runCardNow(
        _activity(waitUntil: _t0.add(const Duration(seconds: 30))),
        null,
        const RunCardGpuWork(text: RunTextModel.paused),
      );
      expect(paused.phase.label, 'aspetta la scheda video');
      expect(paused.detail, contains('in pausa'));
      final back = runCardNow(
        _activity(),
        null,
        const RunCardGpuWork(text: RunTextModel.resuming),
      );
      expect(back.phase.label, 'riaccende il modello di testo');
      expect(back.detail, isNull);
    });

    test('while the model still writes, its reply is the news', () {
      final now = runCardNow(
        _activity(),
        _call(phase: InferencePhase.writing, firstTokenAt: _t0),
        const RunCardGpuWork(stage: RunGenerationStage.waitingTurn),
      );
      expect(now.phase.label, 'scrive');
    });

    test('the context read has a percent, until the first word', () {
      const half = PromptProgress(total: 1000, processed: 410, cached: 0);
      final reading = runCardNow(
        _activity(),
        _call(promptProgress: half),
        const RunCardGpuWork(),
      );
      expect(reading.progress, closeTo(0.41, 0.001));
      expect(reading.progressText, '41 %');
      final writing = runCardNow(
        _activity(),
        _call(
          phase: InferencePhase.writing,
          firstTokenAt: _t0,
          promptProgress: half,
        ),
        const RunCardGpuWork(),
      );
      expect(writing.progress, isNull);
    });
  });

  test('the clock always shows minutes', () {
    expect(clockText(const Duration(seconds: 8)), '0:08');
    expect(clockText(const Duration(seconds: 273)), '4:33');
    expect(clockText(const Duration(seconds: 3873)), '1:04:33');
    expect(clockText(const Duration(seconds: -2)), '0:00');
    expect(
      stepLabel(_activity(stepCount: 7), null, const Duration(seconds: 8)),
      'passo 8, da 0:08',
    );
  });

  group('runCardPhase — row 1', () {
    test('waiting for the engine wins over everything', () {
      final p = runCardPhase(
        _activity(waitUntil: _t0.add(const Duration(seconds: 30))),
        _call(phase: InferencePhase.writing, firstTokenAt: _t0),
      );
      expect(p.label, 'aspetta il motore');
      expect(p.glyph, RunCardGlyph.hourglass);
      expect(p.tone, RunCardTone.waiting);
    });

    test('an open call: reading, thinking, writing, calling', () {
      final a = _activity();
      expect(
        runCardPhase(a, _call(phase: InferencePhase.reading)).label,
        'legge il contesto',
      );
      expect(
        runCardPhase(a, _call(phase: InferencePhase.reading)).glyph,
        RunCardGlyph.hourglass,
      );
      expect(
        runCardPhase(a, _call(phase: InferencePhase.reading)).tone,
        RunCardTone.reading,
      );
      final thinking = runCardPhase(a, _call(phase: InferencePhase.thinking));
      expect(thinking.label, 'ragiona');
      expect(thinking.glyph, RunCardGlyph.brain);
      expect(thinking.tone, RunCardTone.thinking);
      final writing = runCardPhase(a, _call(phase: InferencePhase.writing));
      expect(writing.label, 'scrive');
      expect(writing.glyph, RunCardGlyph.edit);
      expect(writing.tone, RunCardTone.writing);
      final calling = runCardPhase(
        a,
        _call(
          phase: InferencePhase.calling,
          toolNames: ['read_file', 'write_file'],
        ),
      );
      expect(calling.label, 'scrive un file');
      expect(calling.glyph, RunCardGlyph.edit);
      expect(calling.tone, RunCardTone.tools);
      expect(
        runCardPhase(a, _call(phase: InferencePhase.calling)).label,
        'prepara uno strumento',
      );
    });

    test('a call closed after the last step: the tools of the step run', () {
      final a = _activity(lastStepAt: _t0.add(const Duration(seconds: 1)));
      final ended = _t0.add(const Duration(seconds: 5));
      RunCardPhase closed(List<String> tools) => runCardPhase(
        a,
        _call(end: CallEnd.ok, endedAt: ended, toolNames: tools),
      );
      expect(closed(['run']).label, 'esegue il comando');
      expect(closed(['run']).glyph, RunCardGlyph.terminal);
      expect(closed(['run']).tone, RunCardTone.tools);
      expect(closed(['verify']).label, 'verifica');
      expect(closed(['verify']).glyph, RunCardGlyph.shieldCheck);
      expect(closed(['verify']).tone, RunCardTone.verifying);
      expect(closed(['write_file']).label, 'salva il file');
      expect(closed(['write_file']).glyph, RunCardGlyph.edit);
      expect(closed(['edit_file']).label, 'salva il file');
      expect(closed(['read_file']).label, 'legge il file');
      expect(closed(['read_file']).glyph, RunCardGlyph.fileText);
      expect(closed(['code_map']).label, 'guarda la mappa del codice');
      expect(closed(['code_map']).glyph, RunCardGlyph.activity);
      expect(closed(['ask']).label, 'aspetta la tua risposta');
      expect(closed(['ask']).tone, RunCardTone.waiting);
      expect(closed(['mcp__maps__find']).label, 'usa maps: find');
      expect(closed(const []).label, 'esegue gli strumenti');
      expect(closed(const []).glyph, RunCardGlyph.activity);
      // No step yet: the first call's tools run too.
      expect(
        runCardPhase(
          _activity(stepCount: 0),
          _call(end: CallEnd.ok, endedAt: ended, toolNames: ['run']),
        ).label,
        'esegue il comando',
      );
    });

    test('a call closed before the last step says nothing: the step did', () {
      final a = _activity(
        phase: AgentPhase.writing,
        lastStepAt: _t0.add(const Duration(seconds: 9)),
      );
      final p = runCardPhase(
        a,
        _call(end: CallEnd.ok, endedAt: _t0.add(const Duration(seconds: 5))),
      );
      expect(p.label, 'ha scritto');
    });

    test('without a call, from the agent phase', () {
      expect(runCardPhase(_activity(stepCount: 0), null).label, 'avvio');
      expect(runCardPhase(_activity(), null).label, 'valuta');
      expect(runCardPhase(_activity(), null).glyph, RunCardGlyph.brain);
      final writing = runCardPhase(_activity(phase: AgentPhase.writing), null);
      expect(writing.label, 'ha scritto');
      expect(writing.tone, RunCardTone.writing);
      final running = runCardPhase(_activity(phase: AgentPhase.running), null);
      expect(running.label, 'ha eseguito');
      expect(running.glyph, RunCardGlyph.terminal);
      expect(running.tone, RunCardTone.tools);
      final verifying = runCardPhase(
        _activity(phase: AgentPhase.verifying),
        null,
      );
      expect(verifying.label, 'verifica');
      expect(verifying.tone, RunCardTone.verifying);
      final done = runCardPhase(_activity(phase: AgentPhase.done), null);
      expect(done.label, 'fatto');
      expect(done.glyph, RunCardGlyph.check);
      expect(done.tone, RunCardTone.done);
    });

    test('«passo N» while working, «N passi» once done', () {
      expect(stepLabel(_activity(stepCount: 2)), 'passo 3');
      expect(stepLabel(_activity(stepCount: 0)), 'passo 1');
      expect(
        stepLabel(_activity(phase: AgentPhase.done, stepCount: 7)),
        '7 passi',
      );
      expect(
        stepLabel(_activity(phase: AgentPhase.done, stepCount: 1)),
        '1 passo',
      );
    });
  });

  group('row 3 — the run\'s work', () {
    test('plurals', () {
      expect(filesWrittenLabel(1), '1 scritto');
      expect(filesWrittenLabel(2), '2 scritti');
      expect(filesReadLabel(1), '1 letto');
      expect(filesReadLabel(19), '19 letti');
      expect(commandsLabel(1), '1 comando');
      expect(commandsLabel(3), '3 comandi');
      expect(mapLookupsLabel(3), 'mappa ×3');
      expect(verifyPendingLabel, 'verifica in sospeso');
    });

    test('the run\'s tokens: context → generated, «~» on an estimate', () {
      expect(runTokensLabel(_totals()), 'token 182k → ~9,4k');
      expect(runTokensLabel(_totals(exact: true)), 'token 182k → 9,4k');
      expect(runTokensLabel(_totals(promptTokens: 0, outputTokens: 0)), isNull);
      expect(runTokensLabel(null), isNull);
    });

    test('the cache tooltip with and without promptReread', () {
      expect(
        runTokensTooltip(_totals(promptReread: 41000)),
        'Somma delle 11 chiamate del compito: 182k token di contesto, '
        'riletti 41k (il resto era in cache), ~9,4k generati.',
      );
      expect(
        runTokensTooltip(_totals()),
        'Somma delle 11 chiamate del compito: 182k token di contesto (con la '
        'cache il motore ne rilegge solo una parte), ~9,4k generati.',
      );
      expect(
        runTokensTooltip(_totals(calls: 1, exact: true)),
        startsWith('Una chiamata del compito: 182k token di contesto'),
      );
      expect(
        runTokensTooltip(_totals(calls: 1, exact: true)),
        endsWith('9,4k generati.'),
      );
      expect(
        runTokensTooltip(_totals(calls: 1, exact: true)),
        isNot(contains('~')),
      );
    });
  });

  group('row 2 — the engine now', () {
    test('nothing without a call', () {
      expect(speedMetric(null), isNull);
      expect(callTokensMetric(null), isNull);
    });

    test('reading the context: elapsed, and the T6 percentage', () {
      final m = speedMetric(_call())!;
      expect(m.text, 'legge il contesto 3 s');
      expect(m.warn, isFalse);
      expect(m.tooltip, contains('prima della prima parola'));
      final t6 = speedMetric(
        _call(
          promptProgress: const PromptProgress(
            total: 1000,
            cached: 0,
            processed: 410,
          ),
        ),
      )!;
      expect(t6.text, 'legge il contesto 3 s · 41 %');
    });

    test('a live speed, «~» unless the server counts the tokens', () {
      final live = speedMetric(
        _call(
          phase: InferencePhase.writing,
          firstTokenAt: _t0,
          tokensPerSecond: 41.4,
          outputTokens: 1200,
        ),
      )!;
      expect(live.text, '~41 tok/s');
      expect(live.tooltip, 'Ultimi 2 s, stimata dal flusso');
      final exact = speedMetric(
        _call(
          phase: InferencePhase.writing,
          firstTokenAt: _t0,
          tokensPerSecond: 41.4,
          outputTokens: 1200,
          outputExact: true,
        ),
      )!;
      expect(exact.text, '41 tok/s');
      expect(exact.tooltip, 'Ultimi 2 s, contata dal server');
      expect(
        speedMetric(
          _call(
            phase: InferencePhase.writing,
            firstTokenAt: _t0,
            tokensPerSecond: 2.44,
          ),
        )!.text,
        '~2,4 tok/s',
      );
    });

    test('compact: the call\'s tokens move into the speed tooltip', () {
      final m = speedMetric(
        _call(
          phase: InferencePhase.writing,
          firstTokenAt: _t0,
          tokensPerSecond: 41,
          outputTokens: 1200,
        ),
        compact: true,
      )!;
      expect(m.tooltip, 'Ultimi 2 s, stimata dal flusso · ~1,2k token finora');
    });

    test('compact without a live number: silence and «al lavoro» still name '
        'the tokens; nothing is added without tokens or outside compact', () {
      final silent = speedMetric(
        _call(
          phase: InferencePhase.writing,
          firstTokenAt: _t0,
          silentFor: const Duration(seconds: 4),
          outputTokens: 380,
          outputExact: true,
        ),
        compact: true,
      )!;
      expect(silent.text, 'in silenzio da 4 s');
      expect(silent.tooltip, endsWith(' · 380 token finora'));
      final atWork = speedMetric(
        _call(streaming: false, outputTokens: 5),
        compact: true,
      )!;
      expect(atWork.text, 'al lavoro · 3 s');
      expect(atWork.tooltip, endsWith(' · ~5 token finora'));
      expect(
        speedMetric(_call(streaming: false), compact: true)!.tooltip,
        'Richiesta senza flusso: la velocità si vede alla fine.',
      );
      expect(
        speedMetric(
          _call(
            phase: InferencePhase.writing,
            firstTokenAt: _t0,
            silentFor: const Duration(seconds: 4),
            outputTokens: 380,
          ),
        )!.tooltip,
        isNot(contains('finora')),
      );
    });

    test('warming up: no number yet', () {
      expect(
        speedMetric(_call(phase: InferencePhase.writing, firstTokenAt: _t0)),
        isNull,
      );
    });

    test('silence is amber and says how long', () {
      final m = speedMetric(
        _call(
          phase: InferencePhase.writing,
          firstTokenAt: _t0,
          silentFor: const Duration(seconds: 4),
        ),
      )!;
      expect(m.text, 'in silenzio da 4 s');
      expect(m.warn, isTrue);
      expect(m.tooltip, contains('Ollama'));
    });

    test('a non-streaming call: at work, the speed shows at the end', () {
      final m = speedMetric(_call(streaming: false))!;
      expect(m.text, 'al lavoro · 3 s');
      expect(
        m.tooltip,
        'Richiesta senza flusso: la velocità si vede alla fine.',
      );
    });

    test('between two calls: «ultima», with its source', () {
      final closed = _call(
        end: CallEnd.ok,
        endedAt: _t0.add(const Duration(seconds: 26)),
        finalTokensPerSecond: 47.2,
        finalRateFromServer: true,
        outputTokens: 1200,
        outputExact: true,
      );
      expect(speedMetric(closed)!.text, 'ultima 47 tok/s');
      expect(
        speedMetric(closed)!.tooltip,
        'Ultima chiamata: misurata dal server',
      );
      final app = _call(
        end: CallEnd.ok,
        finalTokensPerSecond: 47.2,
        outputTokens: 1200,
        outputExact: true,
      );
      expect(speedMetric(app)!.text, 'ultima 47 tok/s');
      expect(speedMetric(app)!.tooltip, 'Ultima chiamata: misurata dall\'app');
      final estimated = _call(end: CallEnd.ok, finalTokensPerSecond: 47.2);
      expect(speedMetric(estimated)!.text, 'ultima ~47 tok/s');
      expect(
        speedMetric(estimated)!.tooltip,
        'Ultima chiamata: stimata dall\'app',
      );
      expect(speedMetric(_call(end: CallEnd.error)), isNull);
    });

    test('never «0 tok/s»', () {
      final zero = RegExp(r'\b0([.,]0)? tok/s');
      final calls = [
        _call(),
        _call(phase: InferencePhase.writing, firstTokenAt: _t0),
        _call(
          phase: InferencePhase.writing,
          firstTokenAt: _t0,
          tokensPerSecond: 0.4,
        ),
        _call(end: CallEnd.ok),
        _call(end: CallEnd.ok, finalTokensPerSecond: 0.3),
        _call(end: CallEnd.cancelled, outputTokens: 2),
      ];
      for (final c in calls) {
        final m = speedMetric(c);
        if (m != null) expect(m.text, isNot(matches(zero)));
      }
    });

    test('the call\'s tokens and their tooltip', () {
      final m = callTokensMetric(
        _call(outputTokens: 1240, promptTokens: 38000),
      )!;
      expect(m.text, '~1,2k tok');
      expect(
        m.tooltip,
        'Questa chiamata: ~1,2k token generati, stimati dai pezzi arrivati · '
        '38k di contesto',
      );
      final exact = callTokensMetric(
        _call(outputTokens: 380, outputExact: true),
      )!;
      expect(exact.text, '380 tok');
      expect(
        exact.tooltip,
        'Questa chiamata: 380 token generati, contati dal server',
      );
      expect(callTokensMetric(_call()), isNull);
    });

    test('the context fill: text, colour band, tooltip', () {
      expect(contextText(38412, 65536), '38,4k/65,5k');
      expect(contextText(12000, 65536), '12k/65,5k');
      expect(contextFill(38412, 65536), ContextFill.normal);
      expect(contextFill(52429, 65536), ContextFill.high); // 80 %
      expect(contextFill(62260, 65536), ContextFill.critical); // 95 %
      expect(
        contextTooltip(
          used: 38412,
          window: 65536,
          fromServer: true,
          lastCall: false,
        ),
        '38 412 di 65 536 token (59 %) · finestra dichiarata dal server',
      );
      expect(
        contextTooltip(
          used: 38412,
          window: 65536,
          fromServer: false,
          lastCall: true,
        ),
        '38 412 di 65 536 token (59 %) · finestra dallo script di avvio · '
        'dell\'ultima chiamata',
      );
    });
  });

  group('row 4 — the thought', () {
    test('tailLine keeps the end of the last non-empty line', () {
      expect(tailLine('uno\ndue\n\n', 10), 'due');
      expect(tailLine('', 10), '');
      expect(
        tailLine('prima riga\nquindi il test deve coprire il caso vuoto', 21),
        '…coprire il caso vuoto',
      );
      expect(tailLine('corta', 20), 'corta');
      expect(tailLine('abcdef', 0), '…');
    });

    test('tailLine cuts on characters, never inside a surrogate pair', () {
      // «ab😀cd» is six UTF-16 units: a cut three units from the end would
      // start on the emoji's low surrogate and draw a replacement glyph.
      const text = 'ab\u{1F600}cd';
      expect(tailLine(text, 3), '…\u{1F600}cd');
      expect(tailLine(text, 2), '…cd');
      expect(tailLine(text, 5), text);
      for (final rune in tailLine(text, 3).runes) {
        expect(rune, isNot(inInclusiveRange(0xD800, 0xDFFF)));
      }
    });

    test('the label says live or done, with the time', () {
      expect(
        thoughtLabel(live: true, thinking: const Duration(seconds: 14)),
        'sta ragionando · 14 s',
      );
      expect(
        thoughtLabel(live: false, thinking: const Duration(seconds: 41)),
        'ha ragionato · 41 s',
      );
      expect(thoughtLabel(live: false, thinking: null), 'ha ragionato');
    });
  });

  test('badges', () {
    expect(reserveBadge, 'riserva');
    expect(limitBadge, 'al limite');
    // The cap is the profile's, not a number of the app: the retired
    // 16 384 constant must not survive inside the sentence, nor any other
    // digit (the no-hardcoded-params guard cannot read a string).
    expect(limitTooltip, isNot(contains('16 384')));
    expect(limitTooltip, isNot(matches(RegExp(r'\d'))));
    expect(limitTooltip, contains('profilo'));
  });
}
