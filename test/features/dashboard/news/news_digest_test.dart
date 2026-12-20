import 'dart:async';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/services/inference_scope.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/dashboard/news/news_cache.dart';
import 'package:brainiac_plus/features/dashboard/news/news_digest.dart';
import 'package:brainiac_plus/features/dashboard/news/news_search.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A model that answers from a script, and remembers what it was asked and
/// what the gate and the scope were when its stream began.
class _ScriptedLlm extends OllamaService {
  _ScriptedLlm(this.chunks, {this.gate, this.error, this.finish});

  final List<String> chunks;
  final InferenceGate? gate;

  /// Thrown after [chunks].
  final Object? error;

  /// What [lastFinishReason] says once the stream ends.
  final String? finish;

  List<ChatMessage>? asked;
  ModelParams? params;
  bool? gateBusy;
  ScopeKind? scope;

  @override
  String? get lastFinishReason => finish;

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
    gateBusy = gate?.busy;
    scope = InferenceScope.current?.kind;
    for (final c in chunks) {
      yield c;
    }
    if (error != null) throw error!;
  }
}

void main() {
  NewsItem item(int i) => NewsItem(
    title: 'Titolo $i',
    url: 'https://example.com/news/$i?utm_source=feed',
    source: 'example.com',
    // Late in the UTC day: a date written in local time would be the next.
    publishedAt: DateTime.utc(2026, 10, 27, 23, 30),
    topic: 'Linux',
  );

  final twenty = [for (var i = 1; i <= 20; i++) item(i)];
  final three = twenty.take(3).toList();

  test('the prompt numbers the first 15 items and carries no link', () {
    final prompt = newsDigestPrompt(
      twenty,
      topics: const ['Flutter', 'AI locale'],
      language: 'it',
    );
    for (var i = 1; i <= 15; i++) {
      expect(prompt, contains('[$i] Titolo $i — example.com, 2026-10-27\n'));
    }
    expect(prompt, isNot(contains('[16]')));
    expect(prompt, isNot(contains('Titolo 16')));
    expect(prompt.toLowerCase(), isNot(contains('http')));
    expect(prompt, isNot(contains('example.com/news')));
    expect(
      prompt,
      contains(
        'SINTESI\n'
        '- prima riga\n'
        '- seconda riga\n'
        '- terza riga\n'
        'TITOLI\n'
        '[3] titolo riscritto\n'
        '[7] titolo riscritto',
      ),
    );
    expect(prompt, contains('Flutter, AI locale'));
    expect(prompt, contains('in italiano'));
    expect(
      newsDigestPrompt(three, topics: const ['Linux'], language: 'en'),
      contains('in inglese'),
    );

    final linked = NewsItem(
      title: 'Esce Flutter 4, note su https://flutter.dev/notes e altro',
      url: 'https://example.com/a',
      source: 'example.com',
      publishedAt: DateTime.utc(2026, 10, 27),
      topic: 'Flutter',
    );
    final withLink = newsDigestPrompt(
      [linked],
      topics: const ['Flutter'],
      language: 'it',
    );
    expect(withLink.toLowerCase(), isNot(contains('http')));
    expect(withLink, contains('[1] Esce Flutter 4, note su'));
  });

  test('a clean reply parses', () {
    const reply =
        'SINTESI\n'
        '- Flutter 4 esce con un motore nuovo.\n'
        '- Ollama aggiunge Qwen.\n'
        '- Il kernel 7.1 arriva in Ubuntu.\n'
        'TITOLI\n'
        '[3] Flutter 4 è uscito\n'
        '[7] Qwen arriva su Ollama\n';
    final digest = parseNewsDigest(reply, count: 15, key: 'k')!;
    expect(digest.key, 'k');
    expect(digest.lines, [
      'Flutter 4 esce con un motore nuovo.',
      'Ollama aggiunge Qwen.',
      'Il kernel 7.1 arriva in Ubuntu.',
    ]);
    expect(digest.titles, {
      3: 'Flutter 4 è uscito',
      7: 'Qwen arriva su Ollama',
    });

    const markdown =
        'Ecco la sintesi.\n\n'
        '**SINTESI**\n'
        '• Prima.\n'
        '* Seconda.\n'
        '\n'
        '## Titoli:\n'
        '- [1]  Uno riscritto \n';
    final loose = parseNewsDigest(markdown, count: 15, key: 'k')!;
    expect(loose.lines, ['Prima.', 'Seconda.']);
    expect(loose.titles, {1: 'Uno riscritto'});
  });

  test('an index out of range or repeated is dropped', () {
    const reply =
        'SINTESI\n'
        '- Una riga.\n'
        'TITOLI\n'
        '[0] zero\n'
        '[3] il primo tre\n'
        '[16] sedici\n'
        '[3] il secondo tre\n'
        '[15] quindici\n';
    final digest = parseNewsDigest(reply, count: 15, key: 'k')!;
    expect(digest.titles, {3: 'il primo tre', 15: 'quindici'});
  });

  test(
    'a summary line with a link is dropped, at most 3 lines and 5 titles',
    () {
      final long = 'parola ' * 60;
      final reply = [
        'SINTESI',
        '- Prima riga.',
        '- Leggi su https://example.com/x',
        '- Vedi HTTP://example.com',
        '- $long',
        '- Terza riga buona.',
        '- Quarta riga di troppo.',
        'TITOLI',
        for (var i = 1; i <= 7; i++) '[$i] titolo $i',
        '[8] ${'lungo ' * 50}',
      ].join('\n');
      final digest = parseNewsDigest(reply, count: 15, key: 'k')!;
      expect(digest.lines, hasLength(3));
      expect(digest.lines.first, 'Prima riga.');
      expect(digest.lines[1].length, lessThanOrEqualTo(240));
      expect(digest.lines[1], startsWith('parola parola'));
      expect(digest.lines[1], endsWith('…'));
      expect(digest.lines.last, 'Terza riga buona.');
      expect(digest.lines.join(' ').toLowerCase(), isNot(contains('http')));
      expect(digest.titles.keys, [1, 2, 3, 4, 5]);

      final cut = parseNewsDigest(
        'TITOLI\n[8] ${'lungo ' * 50}',
        count: 15,
        key: 'k',
      )!;
      expect(cut.titles[8]!.length, lessThanOrEqualTo(160));
      expect(cut.titles[8], endsWith('…'));
    },
  );

  test('reasoning is cut before parsing', () {
    const reply =
        '<think>Rifletto. TITOLI\n[2] x\nSINTESI\n- y</think>\n'
        'SINTESI\n'
        '- La riga vera.\n'
        'TITOLI\n'
        '[1] Il titolo vero\n';
    final digest = parseNewsDigest(reply, count: 15, key: 'k')!;
    expect(digest.lines, ['La riga vera.']);
    expect(digest.titles, {1: 'Il titolo vero'});

    expect(
      parseNewsDigest(
        '<think>SINTESI\n- y\nTITOLI\n[2] x</think>',
        count: 15,
        key: 'k',
      ),
      isNull,
    );
    expect(
      parseNewsDigest('<think>TITOLI\n[2] x', count: 15, key: 'k'),
      isNull,
      reason: 'an unclosed think is all thought',
    );
  });

  test('a reply with nothing usable is null', () {
    for (final reply in [
      '',
      '   \n',
      'Ecco le notizie di oggi.',
      'SINTESI\nTITOLI\n',
      'SINTESI\n- https://example.com\nTITOLI\n[99] fuori\n[x] lettera',
      '[1] senza il blocco dei titoli',
    ]) {
      expect(
        parseNewsDigest(reply, count: 15, key: 'k'),
        isNull,
        reason: reply,
      );
    }
  });

  test('the prompt\'s own template is no digest', () {
    final prompt = newsDigestPrompt(
      three,
      topics: const ['Linux'],
      language: 'it',
    );
    final echoed = prompt.substring(
      prompt.indexOf('SINTESI\n'),
      prompt.indexOf('\n\nRegole:'),
    );
    expect(echoed, contains('prima riga'), reason: 'the template as asked');
    expect(
      parseNewsDigest(echoed, count: 15, key: 'k'),
      isNull,
      reason: 'a model that echoes the format has said nothing',
    );
    for (final reply in [
      'SINTESI\n- Prima riga\n* SECONDA   RIGA\n•  terza riga  \n'
          'TITOLI\n[3] Titolo riscritto\n- [7] titolo   riscritto\n',
      '**SINTESI**\n- prima riga\n**TITOLI**\n[1] titolo riscritto',
    ]) {
      expect(
        parseNewsDigest(reply, count: 15, key: 'k'),
        isNull,
        reason: reply,
      );
    }

    // A placeholder beside real text is dropped, and the real text stays.
    final mixed = parseNewsDigest(
      'SINTESI\n'
      '- Flutter 4 esce con un motore nuovo.\n'
      '- seconda riga\n'
      '- Ollama aggiunge Qwen.\n'
      'TITOLI\n'
      '[3] titolo riscritto\n'
      '[3] Flutter 4 è uscito\n'
      '[7] titolo riscritto\n',
      count: 15,
      key: 'k',
    )!;
    expect(mixed.lines, [
      'Flutter 4 esce con un motore nuovo.',
      'Ollama aggiunge Qwen.',
    ]);
    expect(mixed.titles, {3: 'Flutter 4 è uscito'});

    final onlyLines = parseNewsDigest(
      'SINTESI\n- Una riga vera.\nTITOLI\n[3] titolo riscritto',
      count: 15,
      key: 'k',
    )!;
    expect(onlyLines.lines, ['Una riga vera.']);
    expect(onlyLines.titles, isEmpty);
  });

  test('a title line with a link is dropped like a summary line', () {
    // The contract at the top of news_digest.dart: links only come from
    // the search. TITOLI let them through to the screen.
    final digest = parseNewsDigest(
      [
        'SINTESI',
        '- Una riga.',
        'TITOLI',
        '[2] Flutter 4 su https://x.it',
        '[3] Guida su www.b.it',
        '[4] Vedi HTTP://example.com/a',
        '[5] Un titolo pulito',
      ].join('\n'),
      count: 15,
      key: 'k',
    )!;
    expect(digest.titles, {5: 'Un titolo pulito'});

    expect(
      parseNewsDigest(
        'TITOLI\n[2] vedi https://a.it\n[3] www.b.it ok',
        count: 15,
        key: 'k',
      ),
      isNull,
    );
  });

  test('a bare www link never reaches the prompt or the summary', () {
    final bare = NewsItem(
      title: 'Guida a (www.flutter.dev/docs) e WWW.Example.com/x del giorno',
      url: 'https://example.com/a',
      source: 'example.com',
      publishedAt: DateTime.utc(2026, 10, 27),
      topic: 'Flutter',
    );
    final prompt = newsDigestPrompt(
      [bare],
      topics: const ['Flutter', 'vedi www.topic.it'],
      language: 'it',
    );
    expect(prompt.toLowerCase(), isNot(contains('www.')));
    expect(prompt, contains('[1] Guida a e del giorno — example.com'));
    expect(prompt, contains('sui temi: Flutter, vedi'));

    final digest = parseNewsDigest(
      'SINTESI\n'
      '- Prima riga vera.\n'
      '- Leggi su www.example.com/x\n'
      '- Vedi WWW.Example.com\n'
      '- Seconda riga vera.\n'
      'TITOLI\n'
      '[1] Titolo vero\n',
      count: 15,
      key: 'k',
    )!;
    expect(digest.lines, ['Prima riga vera.', 'Seconda riga vera.']);
    expect(digest.lines.join(' ').toLowerCase(), isNot(contains('www.')));

    expect(
      parseNewsDigest('SINTESI\n- www.example.com', count: 15, key: 'k'),
      isNull,
    );
  });

  test('newsDigestCanRun only when all four are free', () {
    var allowed = 0;
    for (final engineUp in [true, false, null]) {
      for (final gateBusy in [false, true]) {
        for (final queueActive in [0, 1, 2]) {
          for (final queueActiveId in [null, 'task-1']) {
            for (final researchRunning in [false, true]) {
              final expected =
                  engineUp == true &&
                  !gateBusy &&
                  queueActive == 0 &&
                  queueActiveId == null &&
                  !researchRunning;
              if (expected) allowed++;
              expect(
                newsDigestCanRun(
                  engineUp: engineUp,
                  gateBusy: gateBusy,
                  queueActive: queueActive,
                  queueActiveId: queueActiveId,
                  researchRunning: researchRunning,
                ),
                expected,
                reason:
                    'engine $engineUp, gate busy $gateBusy, queue '
                    '$queueActive/$queueActiveId, research $researchRunning',
              );
            }
          }
        }
      }
    }
    expect(allowed, 1);
  });

  test(
    'the digester holds the gate while it streams and runs in the news scope',
    () async {
      final gate = InferenceGate();
      final llm = _ScriptedLlm([
        'SINTESI\n- Una riga.\n',
        'TITOLI\n[2] Il secondo\n',
      ], gate: gate);
      const params = ModelParams(use: ModelUse.newsDigest);
      var asked = 0;
      final digester = NewsDigester(
        llm: llm,
        params: () {
          asked++;
          return params;
        },
        gate: gate,
      );

      expect(gate.busy, isFalse);
      final outcome = await digester.digest(
        twenty,
        topics: const ['Linux'],
        language: 'it',
      );

      expect(llm.gateBusy, isTrue);
      expect(llm.scope, ScopeKind.news);
      expect(gate.busy, isFalse);
      expect(asked, 1);
      expect(llm.params, same(params));
      expect(llm.asked, hasLength(1));
      expect(llm.asked!.single.role, 'user');
      expect(
        llm.asked!.single.content,
        newsDigestPrompt(twenty, topics: const ['Linux'], language: 'it'),
      );
      final digest = (outcome as NewsDigestDone).digest;
      expect(digest.key, newsDigestKeyOf(twenty));
      expect(digest.lines, ['Una riga.']);
      expect(digest.titles, {2: 'Il secondo'});
    },
  );

  test('a throwing stream is Failed, an empty reply is Failed, a junk reply is '
      'Unusable, each freeing the gate', () async {
    Future<NewsDigestOutcome> run(
      List<String> chunks, {
      Object? error,
      String? finish,
    }) async {
      final gate = InferenceGate();
      final llm = _ScriptedLlm(
        chunks,
        gate: gate,
        error: error,
        finish: finish,
      );
      final outcome = await NewsDigester(
        llm: llm,
        params: () => const ModelParams(use: ModelUse.newsDigest),
        gate: gate,
      ).digest(three, topics: const ['Linux'], language: 'it');
      expect(llm.gateBusy, isTrue);
      expect(gate.busy, isFalse);
      return outcome;
    }

    expect(
      await run(const [], error: OllamaException('nessun motore')),
      isA<NewsDigestFailed>(),
    );
    expect(
      await run(const ['SINTESI\n- Una riga.\n'], error: StateError('rotto')),
      isA<NewsDigestFailed>(),
      reason: 'a stream that breaks halfway is no complete reply',
    );
    expect(await run(const []), isA<NewsDigestFailed>());
    expect(await run(const [' ', '\n']), isA<NewsDigestFailed>());
    expect(
      await run(const ['SINTESI\n- Una riga.'], finish: 'time_limit'),
      isA<NewsDigestFailed>(),
      reason: 'cut by the time limit',
    );
    expect(await run(const ['Non so.']), isA<NewsDigestUnusable>());
    expect(
      await run(const ['TITOLI\n[5] fuori dai tre']),
      isA<NewsDigestUnusable>(),
      reason: 'the indexes count the items the model saw',
    );
    expect(
      await run(const ['SINTESI\n- Una riga.'], finish: 'stop'),
      isA<NewsDigestDone>(),
    );
  });

  test('no items asks nothing', () async {
    final gate = InferenceGate();
    final llm = _ScriptedLlm(const ['SINTESI\n- Una riga.'], gate: gate);
    final outcome = await NewsDigester(
      llm: llm,
      params: () => const ModelParams(use: ModelUse.newsDigest),
      gate: gate,
    ).digest(const [], topics: const ['Linux'], language: 'it');
    expect(outcome, isA<NewsDigestUnusable>());
    expect(llm.asked, isNull);
    expect(gate.busy, isFalse);
  });

  test('the provider wires the model, the gate and the digest parameters', () {
    final llm = _ScriptedLlm(const []);
    final container = ProviderContainer(
      overrides: [
        llmClientProvider.overrideWithValue(llm),
        modelParamsSourceProvider.overrideWithValue(ModelParamsSource.fixed()),
      ],
    );
    addTearDown(container.dispose);
    final digester = container.read(newsDigesterProvider);
    expect(digester.llm, same(llm));
    expect(digester.gate, same(container.read(inferenceGateProvider)));
    final params = digester.params();
    expect(params.use, ModelUse.newsDigest);
    expect(
      params.temperature,
      ModelParamsSource.fixed()(ModelUse.newsDigest).temperature,
    );
  });
}
