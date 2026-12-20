import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/features/ai_assistant/services/reply_stop_notice.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:flutter_test/flutter_test.dart';

/// The four words the chat has for a reply that ended before the model was
/// done (spec 2026-10-20-model-params, «Le parole per le fermate che ora
/// decide l'utente»): the profile decides the cap, the time and the guard,
/// so the text names them instead of a constant.
void main() {
  ModelParams params({
    TokenLimit answer = const TokenLimit.limited(8192),
    TokenLimit space = const TokenLimit.limited(8192),
    Duration? timeLimit,
  }) => ModelParams(
    use: ModelUse.chatReply,
    thinking: ThinkingMode.on,
    answerTokens: answer,
    thinkingTokens: space,
    timeLimit: timeLimit,
  );

  String? notice(String? reason, ModelParams p) =>
      replyStopNotice(finishReason: reason, params: p);

  group('a reply that ended by itself says nothing', () {
    test('stop, no reason, and a reason this build does not know', () {
      expect(notice('stop', params()), isNull);
      expect(notice(null, params()), isNull);
      expect(notice('content_filter', params()), isNull);
    });
  });

  group('length', () {
    test('with a limited total names the resolved total and the profile, '
        'and where to raise it', () {
      expect(
        notice('length', params()),
        '*Risposta troncata: ha raggiunto il limite di 16 384 token del '
        'profilo Chat. Scrivi «continua» per il resto, o alza la lunghezza '
        'in $kSettingsModelParams.*',
      );
    });

    test('the total is the answer plus the room to reason, or the answer '
        'alone with thinking off', () {
      expect(
        notice('length', params(answer: const TokenLimit.limited(1000))),
        contains('limite di 9 192 token'),
      );
      final off = ModelParams(
        use: ModelUse.chatReply,
        thinking: ThinkingMode.off,
        answerTokens: const TokenLimit.limited(1000),
        thinkingTokens: const TokenLimit.limited(8192),
      );
      expect(notice('length', off), contains('limite di 1 000 token'));
    });

    test('with no limit says the engine\'s context filled, not a number', () {
      final text = notice('length', params(answer: TokenLimit.unlimited));
      expect(
        text,
        '*Risposta troncata: ha riempito il contesto del motore. Scrivi '
        '«continua» per il resto.*',
      );
      expect(text, isNot(contains('token')));
    });

    test('no limit on the room to reason is no limit on the total', () {
      expect(
        notice('length', params(space: TokenLimit.unlimited)),
        contains('ha riempito il contesto del motore'),
      );
    });
  });

  group('time_limit', () {
    test('says after how long, and whose limit it was', () {
      expect(
        notice('time_limit', params(timeLimit: const Duration(minutes: 30))),
        '*Risposta fermata dopo 30 min (tempo massimo del profilo Chat). '
        'Scrivi «continua» per il resto.*',
      );
    });

    test('writes a short limit in seconds, an hour in hours', () {
      String after(Duration d) => notice('time_limit', params(timeLimit: d))!;
      expect(after(const Duration(seconds: 90)), contains('dopo 90 s'));
      expect(after(const Duration(minutes: 5)), contains('dopo 5 min'));
      expect(after(const Duration(hours: 1)), contains('dopo 1 h '));
      expect(
        after(const Duration(hours: 1, minutes: 30)),
        contains('dopo 1 h 30 min'),
      );
      expect(
        after(const Duration(minutes: 2, seconds: 30)),
        contains('dopo 2 min 30 s'),
      );
    });

    test('a limit nobody set is still said, without a number', () {
      expect(
        notice('time_limit', params()),
        '*Risposta fermata: ha raggiunto il tempo massimo del profilo Chat. '
        'Scrivi «continua» per il resto.*',
      );
    });
  });

  test('repetition says why, and asks for a retry, not for «continua»', () {
    expect(
      notice('repetition', params()),
      '*Fermata: stava ripetendo lo stesso testo. Riprova, o riformula la '
      'domanda.*',
    );
  });

  test('the profile\'s name is the caller\'s: the agent says its own', () {
    expect(
      replyStopNotice(
        finishReason: 'length',
        params: params(),
        profileName: 'Agente',
      ),
      contains('del profilo Agente'),
    );
  });

  test('which reasons cut a reply short', () {
    for (final r in ['length', 'time_limit', 'repetition']) {
      expect(replyWasCut(r), isTrue, reason: r);
    }
    for (final r in ['stop', null, 'tool_calls']) {
      expect(replyWasCut(r), isFalse, reason: '$r');
    }
  });
}
