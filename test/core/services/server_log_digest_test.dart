import 'package:brainiac_plus/core/services/server_log_digest.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lines from this machine's qwen-server.log, 2026-10-12.
const _qwenDone = '''
818.41.812.551 I slot print_timing: id  2 | task 34941 | n_gen =  16189, tg =  44.48 t/s, tg_3s =  56.79 t/s
818.44.873.293 I slot print_timing: id  2 | task 34941 | n_gen =  16362, tg =  44.58 t/s, tg_3s =  56.52 t/s
818.45.380.257 I slot print_timing: id  2 | task 34941 | prompt eval time =     143.01 ms /     4 tokens (   35.75 ms per token,    27.97 tokens per second)
818.45.380.259 I slot print_timing: id  2 | task 34941 |        eval time =  367523.90 ms / 16384 tokens (   22.43 ms per token,    44.58 tokens per second)
818.45.380.260 I slot print_timing: id  2 | task 34941 |       total time =  367666.91 ms / 16388 tokens
818.45.380.263 I slot print_timing: id  2 | task 34941 | draft acceptance = 0.60091 (10537 accepted / 17535 generated), mean len =  2.80
818.45.380.651 I slot      release: id  2 | task 34941 | stop processing: n_tokens = 30223, truncated = 0
''';

/// The totals the profiles stop a reply at: what a request is «al tetto»
/// against.
final _caps = replyTotals(ModelProfiles.defaults);

void main() {
  group('llama-server', () {
    test('a finished answer: tokens, time, speed, draft acceptance', () {
      final d = ServerLogDigest.parse(_qwenDone);
      expect(d.generating, isNull);
      expect(
        d.lastAnswer,
        'Ultima risposta: 16.384 token in 6 min 8 s · 44,6 tok/s · '
        'bozza accettata 60%',
      );
    });

    test('still generating: progress after the last finished answer', () {
      final d = ServerLogDigest.parse(
        '$_qwenDone'
        '818.50.1 I slot print_timing: id  2 | task 34950 | n_gen =  1200, '
        'tg =  48.10 t/s, tg_3s =  52.95 t/s\n',
      );
      expect(d.generating, 'Sta generando: 1.200 token finora, ora 53 tok/s');
      expect(d.lastAnswer, startsWith('Ultima risposta: 16.384 token'));
    });

    test('progress ticks are told apart from events', () {
      final lines = _qwenDone.trim().split('\n');
      expect(ServerLogDigest.isProgress(lines[0]), isTrue);
      expect(ServerLogDigest.isProgress(lines[3]), isFalse);
      expect(ServerLogDigest.isProgress(lines.last), isFalse);
    });

    test('a short answer reads in seconds', () {
      final d = ServerLogDigest.parse(
        'x | eval time =  2350.00 ms /   120 tokens (  19.58 ms per token,'
        '    51.06 tokens per second)\n',
      );
      expect(d.lastAnswer, 'Ultima risposta: 120 token in 2,4 s · 51 tok/s');
    });
  });

  group('ds4-server', () {
    test('listening, then stopped', () {
      const up =
          '1009 01:24:43 ds4-server: listening on http://127.0.0.1:8000\n';
      expect(
        ServerLogDigest.parse(up).state,
        'In ascolto su http://127.0.0.1:8000 dal 09/10 alle 01:24',
      );
      expect(
        ServerLogDigest.parse(
          '${up}1009 13:25:05 ds4-server: shutdown requested, draining '
          'requests\n',
        ).state,
        'Fermato il 09/10 alle 13:25',
      );
    });
  });

  test('an empty or unknown log says nothing', () {
    final d = ServerLogDigest.parse('');
    expect(d.isEmpty, isTrue);
    expect(ServerLogDigest.parse('qualcosa\naltro\n').isEmpty, isTrue);
  });

  group('requests, from this machine\'s log', () {
    const log = """
812.37.713.121 I slot launch_slot_: id  2 | task 34941 | processing task, is_child = 0
818.45.380.257 I slot print_timing: id  2 | task 34941 | prompt eval time =     143.01 ms /     4 tokens (   35.75 ms per token,    27.97 tokens per second)
818.45.380.259 I slot print_timing: id  2 | task 34941 |        eval time =  367523.90 ms / 16384 tokens (   22.43 ms per token,    44.58 tokens per second)
818.45.380.263 I slot print_timing: id  2 | task 34941 | draft acceptance = 0.60091 (10537 accepted / 17535 generated), mean len =  2.80
818.45.380.651 I slot      release: id  2 | task 34941 | stop processing: n_tokens = 30223, truncated = 0
818.50.000.000 I slot launch_slot_: id  2 | task 34950 | processing task, is_child = 0
818.58.954.324 I slot print_timing: id  2 | task 34950 | prompt eval time =    2776.38 ms /  2357 tokens (    1.18 ms per token,   848.95 tokens per second)
818.58.954.327 I slot print_timing: id  2 | task 34950 |        eval time =    7523.70 ms /   401 tokens (   18.81 ms per token,    53.17 tokens per second)
818.58.954.608 I slot      release: id  2 | task 34950 | stop processing: n_tokens = 6608, truncated = 0
""";

    test('one per finished task, newest first, with what matters', () {
      final d = ServerLogDigest.parse(
        log,
        lastWrite: DateTime(2026, 10, 12, 9, 4, 30),
      );
      expect(d.requests, hasLength(2));
      final last = d.requests.first;
      expect(last.task, 34950);
      expect(last.generated, 401);
      expect(last.promptTokens, 2357);
      expect(last.contextTokens, 6608);
      expect(last.hitCap(_caps), isFalse);
      // The last line was written at lastWrite: each request is dated
      // back from there by its own uptime stamp.
      expect(last.at, DateTime(2026, 10, 12, 9, 4, 30));
      final first = d.requests.last;
      expect(first.hitCap(_caps), isTrue);
      expect(first.at, DateTime(2026, 10, 12, 9, 4, 16, 426));
      expect(
        first.summary(_caps),
        '16.384 token in 6 min 8 s · 44,6 tok/s · prompt 4 token · '
        'contesto 30.223 · al tetto',
      );
    });

    test('the caps are the profiles\' totals: the agent\'s 16 384 is one of '
        'them', () {
      expect(
        _caps,
        contains(
          resolveModelParams(
            ModelProfiles.defaults,
            ModelUse.agentStep,
          ).maxTokens,
        ),
      );
      expect(_caps, replyTotals(ModelProfiles.defaults));
    });

    test('log digest flags a reply that hit any profile total', () {
      // The research\'s note length, the architect\'s: not only the agent\'s.
      for (final total in [16384, 600, 400, 3000, 4096, 3072]) {
        expect(ServerLogDigest.hitCap(total, _caps), isTrue, reason: '$total');
      }
      for (final other in [0, 1, 399, 401, 16383, 16385, 65536]) {
        expect(ServerLogDigest.hitCap(other, _caps), isFalse, reason: '$other');
      }
    });

    test('the caps come from outside: a changed profile moves what is '
        '«al tetto»', () {
      final profiles = ModelProfiles.fromJson({
        'v': 1,
        'profiles': {
          'agent': {
            'calls': {
              'agentStep': {'answerTokens': 20000},
            },
          },
        },
      });
      final caps = replyTotals(profiles);
      expect(ServerLogDigest.hitCap(28192, caps), isTrue);
      // 16 384 is still the background profile's, so it is a cap still; a
      // reply of 9 000 is not.
      expect(ServerLogDigest.hitCap(16384, caps), isTrue);
      expect(ServerLogDigest.hitCap(9000, caps), isFalse);
      expect(ServerLogDigest.hitCap(16384, const {}), isFalse);
    });

    test('a request not at a cap has no «al tetto» in its summary', () {
      final d = ServerLogDigest.parse(log);
      expect(d.requests.first.summary(_caps), isNot(contains('al tetto')));
      expect(d.requests.first.summary(const {}), isNot(contains('al tetto')));
      expect(d.requests.last.summary(const {}), isNot(contains('al tetto')));
    });

    test('prompt reading is progress too, and says how far it got', () {
      const reading =
          '806.11.179.004 I slot print_timing: id  2 | task 28937 | prompt '
          'processing, n_tokens =   4278, progress = 0.76, t =   3.66 s / '
          '1169.36 tokens per second\n';
      expect(ServerLogDigest.isProgress(reading.trim()), isTrue);
      expect(
        ServerLogDigest.parse(reading).generating,
        'Sta leggendo il prompt: 76% di 5.629 token, 1.169 tok/s',
      );
    });
  });

  group('explain', () {
    test('known failures get an Italian reason and what to do', () {
      expect(
        ServerLogDigest.explain('ggml_cuda: out of memory allocating 2 GiB'),
        contains('GPU'),
      );
      expect(
        ServerLogDigest.explain(
          'W srv alloc: - prompt state size 8744.318 MiB exceeds cache size '
          'limit 8192.000 MiB, skipping',
        ),
        contains('cache dei prompt'),
      );
      expect(
        ServerLogDigest.explain('error: bind: Address already in use'),
        contains('porta'),
      );
      expect(ServerLogDigest.explain('slot release: all fine'), isNull);
    });

    // Il pannello del log sta nella pagina «Registro del motore», aperta
    // anche da Sistema: le card dei motori non sono «qui sopra», e
    // «scheda» ora è una scheda delle impostazioni.
    test('la memoria finita dice dove liberare la GPU, per nome', () {
      for (final line in [
        'ggml_cuda: out of memory allocating 2 GiB',
        'ROCm model arena alloc failed for stream_span: out of memory',
      ]) {
        final hint = ServerLogDigest.explain(line)!;
        expect(hint, contains(kSettingsEngine), reason: line);
        // The buttons as they read: «Togli», not «Scarica», takes a model
        // out of Ollama.
        expect(hint, contains('«Ferma …»'), reason: line);
        expect(hint, contains('«Togli … da Ollama»'), reason: line);
        expect(hint, isNot(contains('Scarica')), reason: line);
        expect(hint, isNot(contains('qui sopra')), reason: line);
        expect(hint, isNot(contains('schede')), reason: line);
      }
    });
  });
}
