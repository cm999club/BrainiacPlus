import 'package:brainiac_plus/core/model_params/backend_caps.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/profile_figures.dart';
import 'package:flutter_test/flutter_test.dart';

const _n = ' ';

/// Qwen at 50 tok/s, DS4 at 2,4, nobody measured Ollama.
double? _speed(LocalAiBackend e) => switch (e) {
  LocalAiBackend.llamacpp => 50.0,
  LocalAiBackend.ds4 => 2.4,
  _ => null,
};

ModelProfiles _with(
  ModelProfileId id,
  ModelProfile Function(ModelProfile) change,
) => ModelProfiles.defaults.withProfile(
  id,
  change(ModelProfiles.defaults.profileFor(id)),
);

ProfileSummaryLine _summary(
  ModelProfiles profiles,
  ModelProfileId id,
  LocalAiBackend engine,
) => summarizeProfile(
  profiles: profiles,
  id: id,
  engine: engine,
  dialect: dialectFor(engine, profiles.customDialect),
  tokPerSec: _speed(engine),
);

List<ParamWarning> _warnings(
  ModelProfiles profiles,
  ModelProfileId id, {
  LocalAiBackend primary = LocalAiBackend.llamacpp,
  bool ollamaInRoute = false,
}) => profileWarnings(
  profiles: profiles,
  id: id,
  primary: primary,
  primaryDialect: dialectFor(primary, profiles.customDialect),
  ollamaInRoute: ollamaInRoute,
  tokPerSec: _speed,
);

Set<String> _ids(List<ParamWarning> w) => {for (final x in w) x.id};

void main() {
  group('what a call can keep the GPU for', () {
    ModelParams chat() =>
        resolveModelParams(ModelProfiles.defaults, ModelUse.chatReply);

    test('min of tokens ÷ speed and the time limit', () {
      expect(
        callEstimate(chat(), LocalAiBackend.llamacpp, 50),
        const Duration(milliseconds: 327680),
      );
      expect(
        callEstimate(
          chat().copyWith(timeLimit: const Duration(minutes: 2)),
          LocalAiBackend.llamacpp,
          50,
        ),
        const Duration(minutes: 2),
      );
    });

    test('no limit is the context of the engine; no speed is no estimate', () {
      final unlimited = chat().copyWith(answerTokens: TokenLimit.unlimited);
      expect(
        callEstimate(unlimited, LocalAiBackend.llamacpp, 50),
        const Duration(milliseconds: 1310720),
      );
      expect(callEstimate(unlimited, LocalAiBackend.ollama, null), isNull);
      expect(callEstimate(chat(), LocalAiBackend.ollama, null), isNull);
    });
  });

  group('the summary line', () {
    test('Chat on Qwen: reasoning, total, minutes, no time limit', () {
      final s = _summary(
        ModelProfiles.defaults,
        ModelProfileId.chat,
        LocalAiBackend.llamacpp,
      );
      expect(s.reasoning, 'ragiona (fino a 8${_n}192)');
      expect(s.length, 'fino a 16${_n}384 token ≈${_n}5${_n}min');
      expect(s.limit, 'nessun tempo massimo');
      expect(s.longWait, isFalse);
    });

    test('the space to reason is a ceiling only where the engine has one', () {
      String reasoning(LocalAiBackend engine) => _summary(
        ModelProfiles.defaults,
        ModelProfileId.chat,
        engine,
      ).reasoning;
      expect(reasoning(LocalAiBackend.llamacpp), 'ragiona (fino a 8${_n}192)');
      // DS4 and Ollama can not close the reasoning at a number: it only adds
      // to the total, so the summary does not promise a ceiling.
      expect(reasoning(LocalAiBackend.ds4), 'ragiona');
      expect(reasoning(LocalAiBackend.ollama), 'ragiona');
    });

    test('a custom server follows the dialect it speaks', () {
      ModelProfiles speaking(CustomDialect d) => ModelProfiles(
        profiles: ModelProfiles.defaults.profiles,
        engines: ModelProfiles.defaults.engines,
        customDialect: d,
      );
      String reasoning(CustomDialect d) => _summary(
        speaking(d),
        ModelProfileId.chat,
        LocalAiBackend.custom,
      ).reasoning;
      expect(reasoning(CustomDialect.llamacpp), 'ragiona (fino a 8${_n}192)');
      expect(reasoning(CustomDialect.openai), 'ragiona');
      expect(reasoning(CustomDialect.ollama), 'ragiona');
    });

    test('the exceptions of a row are told with or without the ceiling', () {
      final profiles = _with(
        ModelProfileId.chat,
        (p) => p.withCall(
          ModelUse.chatReply,
          p.calls[ModelUse.chatReply]!.copyWith(thinking: ThinkingMode.off),
        ),
      );
      expect(
        _summary(profiles, ModelProfileId.chat, LocalAiBackend.ds4).reasoning,
        'ragiona (spento nella risposta)',
      );
    });

    test('Agente on DS4 is a long wait', () {
      final s = _summary(
        ModelProfiles.defaults,
        ModelProfileId.agent,
        LocalAiBackend.ds4,
      );
      expect(s.length, 'fino a 16${_n}384 token ≈${_n}1${_n}h${_n}54${_n}min');
      expect(s.longWait, isTrue);
    });

    test('a wait the time limit capped says the limit, not a rounder '
        'figure above it', () {
      // Strumenti rapidi on DS4: 4 096 tokens would be ~28 min, the limit of
      // 90 s stops it first. «≈ 2 min» next to «tempo massimo 90 s» read as
      // two different times.
      final s = _summary(
        ModelProfiles.defaults,
        ModelProfileId.quick,
        LocalAiBackend.ds4,
      );
      expect(s.limit, 'tempo massimo 90${_n}s');
      expect(s.length, endsWith('≈${_n}90${_n}s'));
    });

    test('half an hour is not yet a long wait', () {
      final profiles = _with(
        ModelProfileId.chat,
        (p) => p.copyWith(timeLimit: const Duration(minutes: 30)),
      );
      final s = _summary(profiles, ModelProfileId.chat, LocalAiBackend.ds4);
      expect(s.length, endsWith('≈${_n}30${_n}min'));
      expect(s.longWait, isFalse);
      expect(s.limit, 'tempo massimo 30${_n}min');
    });

    test(
      'Ricerca: reasoning off, the lengths of its three calls, the ceiling',
      () {
        final s = _summary(
          ModelProfiles.defaults,
          ModelProfileId.research,
          LocalAiBackend.llamacpp,
        );
        expect(s.reasoning, 'ragionamento spento');
        expect(s.length, startsWith('600 / 400 / 3${_n}000 token'));
        expect(s.limit, 'ricerca entro 15${_n}min');
      },
    );

    test(
      'Ricerca with the text on: the space is added once, as in the spec',
      () {
        final profiles = _with(
          ModelProfileId.research,
          (p) => p.withCall(
            ModelUse.researchCompose,
            p.calls[ModelUse.researchCompose]!.copyWith(
              thinking: ThinkingMode.on,
            ),
          ),
        );
        final s = _summary(
          profiles,
          ModelProfileId.research,
          LocalAiBackend.llamacpp,
        );
        expect(s.reasoning, 'ragionamento spento (acceso nel testo proposto)');
        expect(s.length, startsWith('600 / 400 / 3${_n}000 + 4${_n}096 token'));
      },
    );

    test(
      'the research says its ceiling and a time limit when there is one',
      () {
        final profiles = _with(
          ModelProfileId.research,
          (p) => p.copyWith(
            timeLimit: const Duration(minutes: 5),
            researchCeiling: const Duration(minutes: 30),
          ),
        );
        final s = _summary(
          profiles,
          ModelProfileId.research,
          LocalAiBackend.llamacpp,
        );
        expect(s.limit, 'tempo massimo 5${_n}min · ricerca entro 30${_n}min');
      },
    );

    test('a profile of several calls with the same total says it once', () {
      final s = _summary(
        ModelProfiles.defaults,
        ModelProfileId.background,
        LocalAiBackend.llamacpp,
      );
      expect(s.length, startsWith('fino a 16${_n}384 token'));
    });

    test('Strumenti rapidi lists its three totals', () {
      final s = _summary(
        ModelProfiles.defaults,
        ModelProfileId.quick,
        LocalAiBackend.llamacpp,
      );
      expect(s.length, startsWith('4${_n}096 / 3${_n}072 / 1${_n}024 token'));
      expect(s.limit, 'tempo massimo 90${_n}s');
    });

    test('a reasoning profile with one call off lists totals, not '
        'answers + space', () {
      // «answers + space» is for a profile whose own thinking is off and
      // whose text reasons (the research). A profile that reasons, with one
      // call switched off, would read as if that call got the space too.
      final profiles = _with(
        ModelProfileId.background,
        (p) => p.withCall(
          ModelUse.teamPlanner,
          p.calls[ModelUse.teamPlanner]!.copyWith(thinking: ThinkingMode.off),
        ),
      );
      final s = _summary(
        profiles,
        ModelProfileId.background,
        LocalAiBackend.llamacpp,
      );
      expect(s.length, startsWith('16${_n}384 / 8${_n}192 token'));
      expect(s.length, isNot(contains('+')));
    });

    test(
      'no limit: the context where the server has one, nothing where not',
      () {
        final profiles = _with(ModelProfileId.chat, (p) => p.withoutLimits());
        expect(
          _summary(
            profiles,
            ModelProfileId.chat,
            LocalAiBackend.llamacpp,
          ).length,
          'fino al contesto (~65${_n}000) ≈${_n}22${_n}min',
        );
        final ds4 = _summary(profiles, ModelProfileId.chat, LocalAiBackend.ds4);
        expect(
          ds4.length,
          'fino al contesto (~100${_n}000) ≈${_n}11${_n}h${_n}34${_n}min',
        );
        expect(ds4.longWait, isTrue);
        expect(
          _summary(profiles, ModelProfileId.chat, LocalAiBackend.ollama).length,
          'nessun tetto: si ferma col tempo massimo o se si ripete',
        );
      },
    );

    test('reasoning: the engine\'s own, spent, or unbounded', () {
      String say(ModelProfile Function(ModelProfile) change) => _summary(
        _with(ModelProfileId.chat, change),
        ModelProfileId.chat,
        LocalAiBackend.llamacpp,
      ).reasoning;
      expect(
        say((p) => p.copyWith(thinking: ThinkingMode.engineDefault)),
        'ragionamento predefinito del motore',
      );
      expect(
        say((p) => p.copyWith(thinking: ThinkingMode.off)),
        'ragionamento spento',
      );
      expect(
        say((p) => p.copyWith(thinkingTokens: TokenLimit.unlimited)),
        'ragiona (senza tetto)',
      );
      expect(
        say(
          (p) => p.withCall(
            ModelUse.chatReply,
            p.calls[ModelUse.chatReply]!.copyWith(thinking: ThinkingMode.off),
          ),
        ),
        'ragiona (fino a 8${_n}192; spento nella risposta)',
      );
    });
  });

  group('the total under a call', () {
    ModelParams of(ModelProfiles p, ModelUse use) => resolveModelParams(p, use);

    test('says the cap and the minutes on the two engines that have a speed', () {
      expect(
        totalLine(of(ModelProfiles.defaults, ModelUse.chatReply), _speed),
        'Tetto totale 16${_n}384 token · ≈${_n}5${_n}min su Qwen · ≈${_n}1${_n}h${_n}54${_n}min su DS4',
      );
    });

    test('no limit: the context, and what Ollama does', () {
      final profiles = _with(ModelProfileId.chat, (p) => p.withoutLimits());
      final line = totalLine(of(profiles, ModelUse.chatReply), _speed);
      expect(
        line,
        startsWith('Nessun limite: si ferma al contesto del motore'),
      );
      expect(line, contains('≈${_n}22${_n}min su Qwen'));
      expect(line, contains('≈${_n}11${_n}h${_n}34${_n}min su DS4'));
      expect(line, contains('Ollama'));
    });

    test('a time limit that is not a whole minute is said as it is, never '
        'rounded up past itself', () {
      final profiles = _with(
        ModelProfileId.chat,
        (p) => p.copyWith(timeLimit: const Duration(seconds: 90)),
      );
      final line = totalLine(of(profiles, ModelUse.chatReply), _speed);
      expect(line, contains('≈${_n}90${_n}s su Qwen'));
      expect(line, contains('≈${_n}90${_n}s su DS4'));
      expect(line, isNot(contains('≈${_n}2${_n}min')));
    });

    test('a time limit bounds each engine\'s minutes', () {
      final profiles = _with(
        ModelProfileId.chat,
        (p) => p.copyWith(timeLimit: const Duration(minutes: 2)),
      );
      final line = totalLine(of(profiles, ModelUse.chatReply), _speed);
      expect(line, contains('≈${_n}2${_n}min su Qwen'));
      expect(line, contains('≈${_n}2${_n}min su DS4'));
    });
  });

  group('W4: a length above the context', () {
    ModelParams chat(TokenLimit answer) => resolveModelParams(
      _with(
        ModelProfileId.chat,
        (p) => p.withCall(
          ModelUse.chatReply,
          p.calls[ModelUse.chatReply]!.copyWith(answerTokens: answer),
        ),
      ),
      ModelUse.chatReply,
    );

    test('says the context of the engine that answers', () {
      final w = lengthWarning(
        chat(const TokenLimit.limited(70000)),
        LocalAiBackend.llamacpp,
      );
      expect(w, isNotNull);
      expect(w!.id, 'W4');
      expect(w.text, contains('Qwen'));
      expect(w.text, contains('65${_n}536'));
      expect(w.text, contains('vale il contesto'));
    });

    test('nothing at or under the context, or where there is none to say', () {
      expect(
        lengthWarning(
          chat(const TokenLimit.limited(10000)),
          LocalAiBackend.llamacpp,
        ),
        isNull,
      );
      expect(
        lengthWarning(
          chat(const TokenLimit.limited(250000)),
          LocalAiBackend.ollama,
        ),
        isNull,
      );
      expect(
        lengthWarning(chat(TokenLimit.unlimited), LocalAiBackend.llamacpp),
        isNull,
      );
    });
  });

  group('W1: the reasoning with nothing to close it', () {
    ModelProfiles research(int space, int answer) => _with(
      ModelProfileId.research,
      (p) => p
          .copyWith(
            thinking: ThinkingMode.on,
            thinkingTokens: TokenLimit.limited(space),
          )
          .withCall(
            ModelUse.researchNote,
            p.calls[ModelUse.researchNote]!.copyWith(
              answerTokens: TokenLimit.limited(answer),
            ),
          ),
    );

    test('on DS4 with a small total it can take everything', () {
      final w = _warnings(
        research(256, 400),
        ModelProfileId.research,
        primary: LocalAiBackend.ds4,
      );
      expect(_ids(w), contains('W1'));
      final w1 = w.singleWhere((x) => x.id == 'W1').text;
      expect(w1, startsWith('Su DS4 il ragionamento può prendersi tutto'));
      expect(w1, contains('Note'));
    });

    test('Ollama has no ceiling either; Qwen has one', () {
      expect(
        _ids(
          _warnings(
            research(256, 400),
            ModelProfileId.research,
            primary: LocalAiBackend.ollama,
          ),
        ),
        contains('W1'),
      );
      expect(
        _ids(_warnings(research(256, 400), ModelProfileId.research)),
        isNot(contains('W1')),
      );
    });

    test('with room, or with the reasoning off, there is nothing to say', () {
      expect(
        _ids(
          _warnings(
            research(4096, 400),
            ModelProfileId.research,
            primary: LocalAiBackend.ds4,
          ),
        ),
        isNot(contains('W1')),
      );
      expect(
        _ids(
          _warnings(
            ModelProfiles.defaults,
            ModelProfileId.research,
            primary: LocalAiBackend.ds4,
          ),
        ),
        isNot(contains('W1')),
      );
    });
  });

  group('W2 and W3: no limit', () {
    ModelProfiles chat({
      Duration? timeLimit,
      bool stopOnRepetition = true,
      bool unlimited = true,
    }) => _with(ModelProfileId.chat, (p) {
      final q = unlimited ? p.withoutLimits() : p;
      return q.copyWith(
        timeLimit: timeLimit,
        stopOnRepetition: stopOnRepetition,
      );
    });

    test('W2: Ollama does not stop by itself', () {
      final w = _warnings(
        chat(),
        ModelProfileId.chat,
        primary: LocalAiBackend.ollama,
        ollamaInRoute: true,
      );
      expect(_ids(w), {'W2'});
      expect(w.single.text, contains('Ollama non si ferma da solo'));
      expect(w.single.text, contains('Fermati se si ripete'));
    });

    test('W2 also when Ollama is only the reserve', () {
      expect(
        _ids(_warnings(chat(), ModelProfileId.chat, ollamaInRoute: true)),
        {'W2'},
      );
    });

    test('W2 goes with a time limit, or with a limit', () {
      expect(
        _ids(
          _warnings(
            chat(timeLimit: const Duration(minutes: 30)),
            ModelProfileId.chat,
            ollamaInRoute: true,
          ),
        ),
        isEmpty,
      );
      expect(
        _ids(
          _warnings(
            chat(unlimited: false),
            ModelProfileId.chat,
            ollamaInRoute: true,
          ),
        ),
        isEmpty,
      );
      // And without Ollama in the route there is nothing to say.
      expect(_ids(_warnings(chat(), ModelProfileId.chat)), isEmpty);
    });

    test('W3: no limit, no time limit and no guard, on any engine', () {
      final w = _warnings(
        chat(stopOnRepetition: false),
        ModelProfileId.chat,
        primary: LocalAiBackend.ds4,
      );
      expect(_ids(w), {'W3'});
      expect(w.single.text, contains('un modello in loop tiene la GPU'));
      expect(w.single.text, contains('Ferma'));
    });

    test('W3 goes with any of the three protections', () {
      expect(
        _ids(
          _warnings(
            chat(
              stopOnRepetition: false,
              timeLimit: const Duration(minutes: 5),
            ),
            ModelProfileId.chat,
          ),
        ),
        isEmpty,
      );
      expect(
        _ids(
          _warnings(
            chat(stopOnRepetition: false, unlimited: false),
            ModelProfileId.chat,
          ),
        ),
        isEmpty,
      );
    });

    test('a profile left as it is has no warning on any engine', () {
      for (final id in ModelProfileId.values) {
        for (final engine in LocalAiBackend.values) {
          expect(
            _ids(
              _warnings(
                ModelProfiles.defaults,
                id,
                primary: engine,
                ollamaInRoute: engine == LocalAiBackend.ollama,
              ),
            ),
            isEmpty,
            reason: '${id.name} on ${engine.name}',
          );
        }
      }
    });
  });

  group('W7: the research against its ceiling', () {
    ModelProfiles research({
      ThinkingMode thinking = ThinkingMode.on,
      Duration? ceiling,
      Duration? timeLimit,
    }) => _with(
      ModelProfileId.research,
      (p) => p.copyWith(
        thinking: thinking,
        researchCeiling: ceiling,
        timeLimit: timeLimit,
      ),
    );

    test('with the reasoning on DS4 it says both engines', () {
      final w = _warnings(
        research(),
        ModelProfileId.research,
        primary: LocalAiBackend.ds4,
      );
      expect(_ids(w), contains('W7'));
      final text = w.singleWhere((x) => x.id == 'W7').text;
      expect(text, startsWith('La ricerca intera resta entro 15 minuti'));
      expect(text, contains('≈${_n}13${_n}min su Qwen'));
      expect(text, contains('≈${_n}4${_n}h${_n}29${_n}min su DS4'));
      expect(text, contains('Alza il tetto o lascia il ragionamento spento'));
    });

    test('Qwen alone fits in fifteen minutes; with ten it does not', () {
      expect(
        _ids(_warnings(research(), ModelProfileId.research)),
        isNot(contains('W7')),
      );
      final text = _warnings(
        research(ceiling: const Duration(minutes: 10)),
        ModelProfileId.research,
      ).singleWhere((x) => x.id == 'W7').text;
      expect(text, startsWith('La ricerca intera resta entro 10 minuti'));
    });

    test('with the reasoning off there is no estimate to be afraid of', () {
      expect(
        _ids(
          _warnings(
            research(thinking: ThinkingMode.off),
            ModelProfileId.research,
            primary: LocalAiBackend.ds4,
          ),
        ),
        isNot(contains('W7')),
      );
    });

    test('a time limit per call times eight above the ceiling', () {
      final text = _warnings(
        research(
          thinking: ThinkingMode.off,
          timeLimit: const Duration(minutes: 5),
        ),
        ModelProfileId.research,
      ).singleWhere((x) => x.id == 'W7').text;
      expect(text, contains('5${_n}min'));
      expect(text, contains('40${_n}min'));
      expect(text, contains('15${_n}min'));
    });

    test('only the research has a ceiling', () {
      expect(
        _ids(
          _warnings(
            _with(ModelProfileId.agent, (p) => p),
            ModelProfileId.agent,
            primary: LocalAiBackend.ds4,
          ),
        ),
        isNot(contains('W7')),
      );
    });
  });

  group('W5: keep-alive «Sempre» holds Ollama\'s memory', () {
    test('Sempre says Qwen and DS4 do not start while Ollama holds it', () {
      final w = keepAliveWarning(const EngineTuning(keepAlive: '-1'));
      expect(w, isNotNull);
      expect(w!.id, 'W5');
      expect(w.text, contains('Qwen e DS4 non partono'));
      expect(w.text, contains('Ollama tiene la memoria'));
    });

    test('any other choice, or none, is no warning', () {
      for (final keep in [null, '0', '5m', '30m', '1h']) {
        expect(keepAliveWarning(EngineTuning(keepAlive: keep)), isNull);
      }
    });
  });

  group('W6: the agent\'s input against the context', () {
    test('three characters to a token past the context is a first step that '
        'will not fit', () {
      // 65 536 tokens × 3 = 196 608 characters.
      final w = contextBudgetWarning(
        contextChars: 200000,
        contextTokens: 65536,
      );
      expect(w, isNotNull);
      expect(w!.id, 'W6');
      expect(w.text, contains('Il primo passo supererà il contesto'));
      expect(w.text, contains('lo ritaglia a 6${_n}000 caratteri'));
    });

    test('Qwen\'s own 120 000 characters fit its 65 536 tokens', () {
      expect(
        contextBudgetWarning(contextChars: 120000, contextTokens: 65536),
        isNull,
      );
      // The line itself: 3 × context is still fine, one more is not.
      expect(
        contextBudgetWarning(contextChars: 196608, contextTokens: 65536),
        isNull,
      );
      expect(
        contextBudgetWarning(contextChars: 196609, contextTokens: 65536),
        isNotNull,
      );
    });

    test('DS4\'s 24 000 characters fit its 100 000 tokens', () {
      expect(
        contextBudgetWarning(contextChars: 24000, contextTokens: 100000),
        isNull,
      );
    });

    test(
      'Ollama does not refuse: its window slides, and the start is lost',
      () {
        final w = contextBudgetWarning(
          contextChars: 24000,
          contextTokens: 4096,
          refuses: false,
        );
        expect(w, isNotNull);
        expect(w!.id, 'W6');
        expect(w.text, contains('Il primo passo supererà il contesto'));
        expect(w.text, contains('Ollama non lo rifiuta'));
        expect(w.text, contains('perde l\'inizio'));
        expect(w.text, isNot(contains('ritaglia')));
      },
    );

    test('an engine whose context is not known has nothing to compare', () {
      expect(
        contextBudgetWarning(contextChars: 400000, contextTokens: null),
        isNull,
      );
      expect(
        contextBudgetWarning(contextChars: 400000, contextTokens: 0),
        isNull,
      );
    });
  });
}
