import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/providers/inference_telemetry_provider.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/ai_assistant/models/answer_stats.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/inference_chip.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_send_harness.dart';

import '../../support/find_tooltip.dart';

const _qwen = LocalAiPresets.llamacppBaseUrl;
const _model = 'qwen3.8-27b';

/// No reader text may ever say «0 tok/s» (acceptance 2).
final _zeroRate = RegExp(r'\b0([.,]0)? tok/s');

/// The meter on a clock the test drives. [frame] zero publishes at once
/// (the pure tests); the widget tests hand it the tester's clock and keep
/// the 250 ms frame.
class _Meter {
  _Meter({DateTime Function()? now, Duration frame = Duration.zero})
    : _clock = now,
      meter = InferenceActivity(
        now: now ?? () => _now,
        frame: frame,
        tau: const Duration(seconds: 2),
      );

  static DateTime _now = DateTime(2026, 10, 21, 12);
  final DateTime Function()? _clock;
  final InferenceActivity meter;

  /// This chat's controller stands in for the owner.
  final owner = Object();
  final other = Object();
  late final mine = InferenceScope(ScopeKind.chat, owner: owner);
  late final myTask = InferenceScope(ScopeKind.task, owner: owner);
  late final otherChat = InferenceScope(ScopeKind.chat, owner: other);
  final research = InferenceScope(ScopeKind.research);
  final background = InferenceScope(ScopeKind.background);
  final news = InferenceScope(ScopeKind.news);

  void tick(int ms) {
    assert(_clock == null, 'the tester drives this clock');
    _now = _now.add(Duration(milliseconds: ms));
  }

  Future<InferenceCall> begin({
    InferenceScope? scope,
    String url = _qwen,
    String model = _model,
    bool streaming = true,
  }) async {
    InferenceCall open() =>
        meter.begin(url: url, model: model, streaming: streaming);
    if (scope == null) return open();
    return scope.run(() async => open());
  }

  /// [n] pieces of one character [gapMs] apart: at 50 ms that is 20 tok/s
  /// and, from 21 pieces, a second of generation. With [exact] every piece
  /// carries `timings.predicted_n` (T6).
  void pieces(
    InferenceCall call,
    int n, {
    int gapMs = 50,
    Map<String, Object?> Function(int i)? delta,
    bool exact = false,
  }) {
    for (var i = 0; i < n; i++) {
      call.onEvent({
        'choices': [
          {
            'delta': delta?.call(i) ?? const {'content': 'x'},
          },
        ],
        if (exact) 'timings': {'predicted_n': i + 1},
      });
      tick(gapMs);
    }
  }

  InferenceActivitySnapshot get snapshot => meter.value;

  InferenceChipView? view({ChipTelemetry? telemetry, Object? owner}) =>
      inferenceView(snapshot, telemetry, owner ?? this.owner);
}

ChipTelemetry _telemetry({double? average, int? processing, int? deferred}) => (
  averagePredictedTps: average,
  requestsProcessing: processing,
  requestsDeferred: deferred,
);

Map<String, Object?> _thought(int _) => const {'reasoning_content': 'p'};
Map<String, Object?> _tool(int _) => const {
  'tool_calls': [
    {
      'function': {'name': 'write_file', 'arguments': '{'},
    },
  ],
};

/// A telemetry notifier with the state the test chose and no polling.
class _SeedTelemetry extends InferenceTelemetryNotifier {
  _SeedTelemetry(InferenceTelemetry? t)
    : super(
        InferenceTelemetryService(fetcher: (_) async => ''),
        pollInterval: null,
      ) {
    state = t;
  }
}

Color? _colorOf(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style?.color;

void main() {
  setUp(() => _Meter._now = DateTime(2026, 10, 21, 12));

  group('inferenceView — the rows of the table', () {
    test(
      'legge: an open stream before the first token, with its wait',
      () async {
        final m = _Meter();
        await m.begin(scope: m.mine);
        m.tick(3000);
        final v = m.view()!;
        expect(v.text, 'legge il contesto · 3 s');
        expect(v.glyph, ChipGlyph.hourglass);
        expect(v.tone, ChipTone.working);
        expect(v.tooltip, startsWith('Il motore legge la richiesta prima'));
        expect(v.tooltip, contains('Su DS4 può durare minuti.'));
        expect(v.tooltip, isNot(contains('altra chiamata')));
        expect(v.rate, isNull);
      },
    );

    test('legge with T6: the measured share of the prompt', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      call.onEvent({
        'prompt_progress': {'total': 1000, 'cache': 0, 'processed': 410},
        'choices': const [],
      });
      m.tick(3000);
      expect(m.view()!.text, 'legge il contesto · 41 % · 3 s');
    });

    test('legge says when another call is open beside it', () async {
      final m = _Meter();
      await m.begin(scope: m.mine);
      await m.begin(scope: m.research);
      expect(
        m.view()!.tooltip,
        contains(
          'un\'altra chiamata è aperta: il motore le serve insieme '
          'o in fila',
        ),
      );
    });

    test('in coda: reading while llama.cpp defers requests', () async {
      final m = _Meter();
      await m.begin(scope: m.mine);
      m.tick(5000);
      final v = m.view(telemetry: _telemetry(processing: 4, deferred: 1))!;
      expect(v.text, 'in coda · 5 s');
      expect(v.glyph, ChipGlyph.hourglass);
      expect(v.tone, ChipTone.working);
      expect(
        v.tooltip,
        'llama.cpp ha tutte le sue richieste occupate: questa aspetta il '
        'turno.',
      );
    });

    test('al lavoro: a chat() call has no live numbers', () async {
      final m = _Meter();
      await m.begin(scope: m.mine, streaming: false);
      m.tick(4000);
      final v = m.view()!;
      expect(v.text, 'al lavoro · 4 s');
      expect(v.glyph, ChipGlyph.hourglass);
      expect(
        v.tooltip,
        'Richiesta senza flusso: la velocità si vede alla fine.',
      );
    });

    test(
      'riscalda: the first token in, no speed yet — the phase word',
      () async {
        final m = _Meter();
        final call = await m.begin(scope: m.mine);
        m.tick(1000);
        m.pieces(call, 1, delta: _thought, gapMs: 0);
        var v = m.view()!;
        expect(v.text, 'ragiona…');
        expect(v.glyph, ChipGlyph.zap);
        expect(v.tone, ChipTone.working);
        expect(v.tooltip, 'Prima misura fra mezzo secondo.');
        expect(v.rate, isNull);

        m.pieces(call, 1, gapMs: 0);
        expect(m.view()!.text, 'scrive…');

        m.pieces(call, 1, delta: _tool, gapMs: 0);
        v = m.view()!;
        expect(v.text, 'prepara write_file…');
      },
    );

    test('scrive: the live speed with the phase, estimated with «~»', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      m.tick(3000);
      m.pieces(call, 21);
      final v = m.view()!;
      expect(v.text, '~20 tok/s · scrive');
      expect(v.rate, closeTo(20, 0.5));
      expect(v.glyph, ChipGlyph.zap);
      expect(v.tone, ChipTone.working);
      expect(v.tooltip, startsWith('Ultimi 2 s, stimata dal flusso'));
      expect(v.tooltip, contains('~21 token finora'));
      expect(v.tooltip, contains('prima parola dopo 3 s'));
      expect(v.tooltip, contains('Qwen (llama.cpp)'));
      expect(v.tooltip, contains(_model));
      expect(v.tooltip, isNot(contains('riserva')));

      m.pieces(call, 1, delta: _thought);
      expect(m.view()!.text, '~20 tok/s · ragiona');

      m.pieces(call, 1, delta: _tool);
      expect(m.view()!.text, '~20 tok/s · strumento');
    });

    test('scrive on llama-server with T6: counted, no «~»', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      m.pieces(call, 21, exact: true);
      final v = m.view()!;
      expect(v.text, '20 tok/s · scrive');
      expect(v.tooltip, startsWith('Ultimi 2 s, contata dal server'));
      expect(v.tooltip, contains('· 21 token finora'));
    });

    test('scrive on the reserve says so', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      call.servedBy(LocalAiPresets.ollamaBaseUrl, 'qwen3:8b', reserve: true);
      m.pieces(call, 21);
      final v = m.view()!;
      expect(v.text, '~20 tok/s · scrive');
      expect(v.tooltip, endsWith('Ollama · qwen3:8b · riserva'));
    });

    test('silenzio: past the stall threshold, amber, no number', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      m.pieces(call, 21);
      m.tick(2600);
      final v = m.view()!;
      expect(v.text, 'in silenzio da 3 s');
      expect(v.tone, ChipTone.warn);
      expect(v.glyph, ChipGlyph.zap);
      expect(v.rate, isNull);
      expect(
        v.tooltip,
        'Il motore non manda token da 3 s: può preparare una chiamata a '
        'strumento (Ollama la manda tutta insieme) o essersi fermato.',
      );
    });

    test('occupato: no call in the app, the server serves someone else', () {
      final m = _Meter();
      final v = m.view(telemetry: _telemetry(processing: 1))!;
      expect(v.text, 'motore occupato');
      expect(v.tone, ChipTone.quiet);
      expect(v.glyph, ChipGlyph.hourglass);
      expect(
        v.tooltip,
        'llama.cpp serve una richiesta che non viene da questa app.',
      );
    });

    test('occupato comes before ultima', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      m.pieces(call, 21);
      call.end(CallEnd.ok);
      expect(m.view()!.text, startsWith('ultima'));
      expect(
        m.view(telemetry: _telemetry(processing: 1))!.text,
        'motore occupato',
      );
    });

    test('ultima: the last finished call, measured by the server', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      m.tick(1000);
      m.pieces(call, 21);
      call.onEvent({
        'choices': const [],
        'timings': {'predicted_n': 21, 'predicted_per_second': 47.2},
      });
      call.end(CallEnd.ok);
      final v = m.view()!;
      expect(v.text, 'ultima 47 tok/s');
      expect(v.rate, 47.2);
      expect(v.tone, ChipTone.quiet);
      expect(v.glyph, ChipGlyph.zap);
      expect(
        v.tooltip,
        'Ultima risposta: 21 token in 2 s · $_model · misurata dal server',
      );
    });

    test(
      'ultima: measured by the app with a usage, estimated without',
      () async {
        final m = _Meter();
        var call = await m.begin(scope: m.mine);
        m.pieces(call, 21);
        call.onEvent({
          'choices': const [],
          'usage': {'prompt_tokens': 100, 'completion_tokens': 21},
        });
        call.end(CallEnd.ok);
        var v = m.view()!;
        expect(v.text, 'ultima 21 tok/s');
        expect(v.tooltip, endsWith('misurata dall\'app'));

        call = await m.begin(scope: m.mine);
        m.pieces(call, 21);
        call.end(CallEnd.ok);
        v = m.view()!;
        expect(v.text, matches(RegExp(r'^ultima ~\d+ tok/s$')));
        expect(v.tooltip, startsWith('Ultima risposta: ~'));
        expect(v.tooltip, endsWith('stimata dall\'app'));
      },
    );

    test(
      'ultima prints the same double as the line under the answer',
      () async {
        final m = _Meter();
        final call = await m.begin(scope: m.mine);
        final clock = AnswerClock(now: () => _Meter._now);
        m.pieces(call, 21);
        call.end(CallEnd.ok);
        final last = m.snapshot.lastCompleted!;
        final line = clock.snapshot(done: true, call: last).tokensPerSecond;
        expect(m.view()!.rate, line);
        expect(line, last.finalTokensPerSecond);
      },
    );

    test('media: no call in this session, the server\'s average', () {
      final m = _Meter();
      final v = m.view(telemetry: _telemetry(average: 47.83))!;
      expect(v.text, 'media 48 tok/s');
      expect(v.rate, 47.83);
      expect(v.tone, ChipTone.quiet);
      expect(v.glyph, ChipGlyph.zap);
      expect(
        v.tooltip,
        'Media di llama.cpp dall\'avvio del server (/metrics).',
      );
    });

    test('ultima comes before media', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      m.pieces(call, 21);
      call.end(CallEnd.ok);
      expect(
        m.view(telemetry: _telemetry(average: 47.83))!.text,
        startsWith('ultima'),
      );
    });

    test('nascosto: nothing to say', () async {
      final m = _Meter();
      expect(m.view(), isNull);
      expect(m.view(telemetry: _telemetry(processing: 0, deferred: 0)), isNull);
      // A call that never reached a final speed leaves no «ultima».
      final call = await m.begin(scope: m.mine);
      call.end(CallEnd.error);
      expect(m.view(), isNull);
    });

    test('under 0,5 tok/s is not a number: the row is skipped', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      m.pieces(call, 21);
      call.onEvent({
        'choices': const [],
        'timings': {'predicted_n': 21, 'predicted_per_second': 0.04},
      });
      call.end(CallEnd.ok);
      expect(m.snapshot.lastCompleted, isNotNull);
      expect(m.view(), isNull);
      expect(m.view(telemetry: _telemetry(average: 0.2)), isNull);
      expect(
        m.view(telemetry: _telemetry(average: 47.0))!.text,
        'media 47 tok/s',
      );
    });
  });

  group('inferenceView — whose call (D9)', () {
    test('this chat\'s open call first, then the others\' current', () async {
      final m = _Meter();
      final theirs = await m.begin(scope: m.research);
      m.pieces(theirs, 21);
      expect(m.view()!.text, '~20 tok/s · ricerca');
      await m.begin(scope: m.mine);
      m.tick(3000);
      expect(m.view()!.text, 'legge il contesto · 3 s');
    });

    test('a task of this chat is this chat\'s', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.myTask);
      m.pieces(call, 21);
      expect(m.view()!.text, '~20 tok/s · scrive');
    });

    test('the origin takes the place of the phase word', () async {
      final m = _Meter();
      final bg = await m.begin(scope: m.background);
      m.pieces(bg, 21);
      expect(m.view()!.text, '~20 tok/s · in background');
      bg.end(CallEnd.ok);

      final research = await m.begin(scope: m.research);
      m.tick(3000);
      expect(m.view()!.text, 'legge il contesto · ricerca');
      expect(
        m.view(telemetry: _telemetry(deferred: 1))!.text,
        'in coda · ricerca',
      );
      research.onEvent({
        'prompt_progress': {'total': 1000, 'cache': 0, 'processed': 410},
        'choices': const [],
      });
      expect(m.view()!.text, 'legge il contesto · 41 % · ricerca');
      m.pieces(research, 1, gapMs: 0);
      expect(m.view()!.text, 'ricerca…');
      m.pieces(research, 21);
      m.tick(2600);
      expect(m.view()!.text, 'in silenzio da 3 s · ricerca');
      research.end(CallEnd.cancelled);

      final other = await m.begin(scope: m.otherChat, streaming: false);
      expect(m.view()!.text, 'al lavoro · altra chat');
      other.end(CallEnd.ok);

      final none = await m.begin();
      m.pieces(none, 21);
      expect(m.view()!.text, '~20 tok/s · altro');
      none.end(CallEnd.ok);
    });

    test('a news call reads «notizie»', () async {
      final m = _Meter();
      expect(callOrigin(m.news, m.owner), CallOrigin.news);
      expect(originLabel(CallOrigin.news), 'notizie');
      final call = await m.begin(scope: m.news);
      m.pieces(call, 21);
      expect(m.view()!.text, '~20 tok/s · notizie');
    });

    test('ultima of another chat says so', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.otherChat);
      m.pieces(call, 21);
      call.onEvent({
        'choices': const [],
        'timings': {'predicted_n': 21, 'predicted_per_second': 47.2},
      });
      call.end(CallEnd.ok);
      expect(m.view()!.text, 'ultima 47 tok/s · altra chat');
      expect(m.view(owner: m.other)!.text, 'ultima 47 tok/s');
    });
  });

  group('inferenceView — invariants over every state', () {
    /// Every row of the table, with whether its number is of a live call.
    Future<List<({InferenceChipView view, bool live})>> states() async {
      final out = <({InferenceChipView view, bool live})>[];
      void add(InferenceChipView? v, {required bool live}) {
        if (v != null) out.add((view: v, live: live));
      }

      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      m.tick(3000);
      add(m.view(), live: true);
      add(m.view(telemetry: _telemetry(deferred: 1)), live: true);
      m.pieces(call, 1, delta: _thought, gapMs: 0);
      add(m.view(), live: true);
      m.pieces(call, 21);
      add(m.view(), live: true);
      m.tick(2600);
      add(m.view(), live: true);
      m.pieces(call, 21, exact: true);
      add(m.view(), live: true);
      call.onEvent({
        'choices': const [],
        'timings': {'predicted_n': 42, 'predicted_per_second': 47.2},
      });
      call.end(CallEnd.ok);
      add(m.view(), live: false);
      add(m.view(telemetry: _telemetry(processing: 1)), live: false);
      add(m.view(telemetry: _telemetry(average: 47.83)), live: false);

      final slow = await m.begin(scope: m.mine);
      m.pieces(slow, 21, gapMs: 1000);
      add(m.view(), live: true);
      slow.end(CallEnd.ok);
      add(m.view(), live: false);

      final body = await m.begin(scope: m.mine, streaming: false);
      m.tick(4000);
      add(m.view(), live: true);
      body.onResponse({
        'choices': [
          {
            'message': {'content': 'ok'},
          },
        ],
        'usage': {'prompt_tokens': 10, 'completion_tokens': 1},
      });
      body.end(CallEnd.ok);
      add(m.view(), live: false);

      final fresh = _Meter();
      add(fresh.view(telemetry: _telemetry(average: 47.83)), live: false);
      add(fresh.view(telemetry: _telemetry(average: 0.2)), live: false);
      add(fresh.view(telemetry: _telemetry(processing: 2)), live: false);
      return out;
    }

    test('no state reads «0 tok/s»', () async {
      final all = await states();
      expect(all.length, greaterThanOrEqualTo(12));
      for (final s in all) {
        expect(s.view.text, isNot(matches(_zeroRate)), reason: s.view.text);
        expect(
          s.view.tooltip,
          isNot(matches(_zeroRate)),
          reason: s.view.tooltip,
        );
      }
    });

    test('a number that is not of the live call names its source', () async {
      for (final s in await states()) {
        if (s.live || !s.view.text.contains('tok/s')) continue;
        expect(
          s.view.text,
          anyOf(startsWith('ultima '), startsWith('media ')),
          reason: s.view.text,
        );
      }
    });
  });

  group('replyWaitText — the four cases before the first word', () {
    test('no call yet: the routing comes first', () {
      final m = _Meter();
      expect(replyWaitText(m.snapshot, null, m.owner), 'Sto pensando…');
    });

    test('legge, with the measured share under T6', () async {
      final m = _Meter();
      final call = await m.begin(scope: m.mine);
      m.tick(3000);
      expect(
        replyWaitText(m.snapshot, null, m.owner),
        'Legge il contesto… 3 s',
      );
      call.onEvent({
        'prompt_progress': {'total': 1000, 'cache': 0, 'processed': 410},
        'choices': const [],
      });
      expect(
        replyWaitText(m.snapshot, null, m.owner),
        'Legge il contesto · 41 %… 3 s',
      );
    });

    test('in coda, behind the call the engine serves', () async {
      final m = _Meter();
      final theirs = await m.begin(scope: m.research);
      m.pieces(theirs, 2);
      await m.begin(scope: m.mine);
      m.tick(5000);
      final t = _telemetry(processing: 4, deferred: 1);
      expect(
        replyWaitText(m.snapshot, t, m.owner),
        'In coda dietro una ricerca… 5 s',
      );
      theirs.end(CallEnd.ok);
      expect(
        replyWaitText(m.snapshot, t, m.owner),
        'In coda dietro un\'altra richiesta… 5 s',
      );
    });

    test('in coda, behind the news digest', () async {
      final m = _Meter();
      final theirs = await m.begin(scope: m.news);
      m.pieces(theirs, 2);
      await m.begin(scope: m.mine);
      m.tick(12000);
      final t = _telemetry(processing: 4, deferred: 1);
      expect(
        replyWaitText(m.snapshot, t, m.owner),
        'In coda dietro la sintesi delle notizie… 12 s',
      );
    });

    test('chat(): the speed shows at the end', () async {
      final m = _Meter();
      await m.begin(scope: m.mine, streaming: false);
      m.tick(4000);
      expect(
        replyWaitText(m.snapshot, null, m.owner),
        'Al lavoro · 4 s · la velocità si vede alla fine',
      );
    });

    test('another chat\'s call is not this wait', () async {
      final m = _Meter();
      await m.begin(scope: m.otherChat);
      expect(replyWaitText(m.snapshot, null, m.owner), 'Sto pensando…');
    });
  });

  group('InferenceChip — the leaf', () {
    Future<_Meter> mount(
      WidgetTester tester, {
      InferenceTelemetry? telemetry,
    }) async {
      final m = _Meter(
        now: () => tester.binding.clock.now(),
        frame: const Duration(milliseconds: 250),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            inferenceActivityProvider.overrideWithValue(m.meter),
            inferenceTelemetryProvider.overrideWith(
              (ref) => _SeedTelemetry(telemetry),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Row(children: [InferenceChip(owner: m.owner)]),
            ),
          ),
        ),
      );
      await tester.pump();
      return m;
    }

    Future<void> frames(WidgetTester tester, Duration d) async {
      await tester.pump(d);
      await tester.pump();
    }

    testWidgets('hidden without data', (tester) async {
      await mount(tester);
      expect(find.byType(Tooltip), findsNothing);
      expect(find.textContaining('tok/s'), findsNothing);
    });

    testWidgets('reads the meter on its frames and the server\'s average', (
      tester,
    ) async {
      final m = await mount(
        tester,
        telemetry: InferenceTelemetryService.parse(
          'llamacpp:tokens_predicted_total 90321\n'
          'llamacpp:tokens_predicted_seconds_total 1888.43\n',
        ),
      );
      expect(find.text('media 48 tok/s'), findsOneWidget);
      expect(_colorOf(tester, 'media 48 tok/s')!.a, closeTo(0.5, 0.01));

      final call = await m.begin(scope: m.mine);
      await frames(tester, const Duration(seconds: 3));
      expect(find.text('legge il contesto · 3 s'), findsOneWidget);
      expect(_colorOf(tester, 'legge il contesto · 3 s'), HudTheme.indigo);
      expect(
        findTooltip(
          'Il motore legge la richiesta prima della prima parola. Su DS4 '
          'può durare minuti.',
        ),
        findsOneWidget,
      );

      for (var i = 0; i < 21; i++) {
        call.onEvent({
          'choices': [
            {
              'delta': {'content': 'x'},
            },
          ],
        });
        await tester.pump(const Duration(milliseconds: 50));
      }
      await frames(tester, const Duration(milliseconds: 250));
      expect(find.text('~20 tok/s · scrive'), findsOneWidget);

      await frames(tester, const Duration(seconds: 3));
      expect(find.textContaining('in silenzio da'), findsOneWidget);
      expect(
        _colorOf(
          tester,
          tester.widget<Text>(find.textContaining('in silenzio')).data!,
        ),
        HudTheme.amber,
      );

      call.end(CallEnd.ok);
      await frames(tester, const Duration(milliseconds: 250));
      expect(find.textContaining('ultima ~'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('fits 190 px with an ellipsis', (tester) async {
      final m = await mount(tester);
      final call = await m.begin(scope: m.background);
      for (var i = 0; i < 21; i++) {
        call.onEvent({
          'choices': [
            {
              'delta': {'content': 'x'},
            },
          ],
        });
        await tester.pump(const Duration(milliseconds: 50));
      }
      await frames(tester, const Duration(seconds: 3));
      final text = find.textContaining('in silenzio da');
      expect(text, findsOneWidget);
      expect(tester.widget<Text>(text).data, endsWith(' · in background'));
      expect(
        tester.getSize(find.byType(Tooltip)).width,
        lessThanOrEqualTo(190),
      );
      call.end(CallEnd.ok);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the frame timer dies with the chip', (tester) async {
      final m = await mount(tester);
      final call = await m.begin(scope: m.mine);
      await frames(tester, const Duration(milliseconds: 250));
      expect(m.meter.frameRunning, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(m.meter.frameRunning, isFalse);
      call.end(CallEnd.ok);
    });
  });

  group('ReplyWaitIndicator — the leaf', () {
    Future<_Meter> mount(
      WidgetTester tester, {
      InferenceTelemetry? telemetry,
    }) async {
      final m = _Meter(
        now: () => tester.binding.clock.now(),
        frame: const Duration(milliseconds: 250),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            inferenceActivityProvider.overrideWithValue(m.meter),
            inferenceTelemetryProvider.overrideWith(
              (ref) => _SeedTelemetry(telemetry),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(body: ReplyWaitIndicator(owner: m.owner)),
          ),
        ),
      );
      await tester.pump();
      return m;
    }

    testWidgets('«Sto pensando…» until a call of this chat opens, then '
        'the wait it is in', (tester) async {
      final m = await mount(
        tester,
        telemetry: InferenceTelemetryService.parse(
          'llamacpp:requests_processing 4\nllamacpp:requests_deferred 1\n',
        ),
      );
      expect(find.text('Sto pensando…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      final call = await m.begin(scope: m.mine);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(
        find.text('In coda dietro un\'altra richiesta… 5 s'),
        findsOneWidget,
      );
      call.end(CallEnd.ok);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('legge, and the timer dies with the line', (tester) async {
      final m = await mount(tester);
      final call = await m.begin(scope: m.mine);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('Legge il contesto… 3 s'), findsOneWidget);
      expect(m.meter.frameRunning, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(m.meter.frameRunning, isFalse);
      call.end(CallEnd.ok);
    });

    testWidgets('al lavoro: a chat() call', (tester) async {
      final m = await mount(tester);
      final body = await m.begin(scope: m.mine, streaming: false);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(
        find.text('Al lavoro · 4 s · la velocità si vede alla fine'),
        findsOneWidget,
      );
      body.end(CallEnd.ok);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('in the chat panel', () {
    testWidgets('the header chip and the wait line read this chat\'s call', (
      tester,
    ) async {
      final meter = InferenceActivity(now: () => tester.binding.clock.now());
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final h = ChatHarness.create(
        extra: [
          inferenceActivityProvider.overrideWithValue(meter),
          inferenceTelemetryProvider.overrideWith(
            (ref) => _SeedTelemetry(null),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: h.container,
          child: const MaterialApp(
            home: Scaffold(body: AiChatPanel(lockScope: true)),
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.textContaining('tok/s'), findsNothing);

      // The run's own call: the chip says where it is, the wait line too.
      final notifier = h.chat;
      // ignore: invalid_use_of_protected_member
      notifier.state = notifier.state.copyWith(
        messages: [seedMessage('q', 'user', 'domanda')],
        isLoading: true,
      );
      await tester.pump();
      expect(find.text('Sto pensando…'), findsOneWidget);

      final mine = InferenceScope(ScopeKind.chat, owner: notifier);
      final call = await mine.run(
        () async => meter.begin(url: _qwen, model: _model),
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('legge il contesto · 3 s'), findsOneWidget);
      expect(find.text('Legge il contesto… 3 s'), findsOneWidget);
      call.end(CallEnd.cancelled);

      // Another chat's call: the chip names it, the wait line ignores it.
      final theirs = InferenceScope(ScopeKind.research);
      final other = await theirs.run(
        () async => meter.begin(url: _qwen, model: _model),
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('legge il contesto · ricerca'), findsOneWidget);
      expect(find.text('Sto pensando…'), findsOneWidget);
      other.end(CallEnd.cancelled);

      // ignore: invalid_use_of_protected_member
      notifier.state = notifier.state.copyWith(isLoading: false);
      await tester.pump();
      await tearDownPanel(tester, h);
    });
  });
}
