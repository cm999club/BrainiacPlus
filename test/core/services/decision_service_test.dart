import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/decision_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un Rizzo Flow finto su loopback: registra l'ultima richiesta e risponde
/// con quello che il test decide. Niente rete vera, niente GPU.
class _FakeRizzo {
  final HttpServer _server;
  int status;
  Object? body;
  Duration stall;
  String? lastPath;
  Map<String, dynamic>? lastRequest;

  _FakeRizzo._(this._server, this.status, this.body, this.stall) {
    _server.listen((req) async {
      lastPath = req.uri.path;
      final raw = await utf8.decoder.bind(req).join();
      if (raw.isNotEmpty) {
        lastRequest = jsonDecode(raw) as Map<String, dynamic>;
      }
      if (stall > Duration.zero) await Future<void>.delayed(stall);
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(body ?? {}));
      await req.response.close();
    });
  }

  static Future<_FakeRizzo> start({
    int status = 200,
    Object? body,
    Duration stall = Duration.zero,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _FakeRizzo._(server, status, body, stall);
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> stop() => _server.close(force: true);
}

Map<String, dynamic> _answer(
  String type,
  Map<String, double> probabilities, {
  String status = 'ok',
  Map<String, dynamic> extra = const {},
}) => {
  'type': type,
  'status': status,
  'probabilities': probabilities,
  'uncertainty': {
    'top_probability': probabilities.values.reduce((a, b) => a > b ? a : b),
    'entropy_nats': 0.1,
    'concentration': 0.9,
    'unavailable_probability': probabilities['__insufficient__'] ?? 0.0,
  },
  ...extra,
};

void main() {
  test(
    'sends typed questions to /v1/decisions and reads typed answers',
    () async {
      final rizzo = await _FakeRizzo.start(
        body: {
          'mode': 'shared',
          'answers': {
            'urgent': _answer(
              'boolean',
              {'true': 0.9, 'false': 0.08, '__insufficient__': 0.02},
              extra: {'value': true, 'probability_true_given_available': 0.918},
            ),
            'queue': _answer(
              'choice',
              {'access': 0.7, 'billing': 0.25, '__insufficient__': 0.05},
              extra: {'choice': 'access'},
            ),
            'effort': _answer(
              'score',
              {'0': 0.1, '1': 0.3, '2': 0.6},
              extra: {'score': 1.5, 'normalized_score': 0.75},
            ),
          },
        },
      );
      addTearDown(rizzo.stop);

      final answers = await DecisionService(baseUrl: rizzo.baseUrl).decide(
        state: 'Non riesco ad accedere, consegna oggi.',
        questions: {
          'urgent': const BooleanDecision('È urgente?'),
          'queue': const ChoiceDecision('Quale reparto?', {
            'access': 'Accesso e password',
            'billing': 'Pagamenti',
          }),
          'effort': const ScoreDecision('Quanto lavoro serve?', [
            'Poco',
            'Medio',
            'Molto',
          ]),
        },
      );

      expect(rizzo.lastPath, '/v1/decisions');
      final sent = rizzo.lastRequest!;
      expect(sent['state'], 'Non riesco ad accedere, consegna oggi.');
      final questions = sent['questions'] as Map<String, dynamic>;
      expect(questions['urgent'], {
        'type': 'boolean',
        'instructions': 'È urgente?',
      });
      expect(questions['queue'], {
        'type': 'choice',
        'instructions': 'Quale reparto?',
        'options': [
          {'id': 'access', 'description': 'Accesso e password'},
          {'id': 'billing', 'description': 'Pagamenti'},
        ],
      });
      expect((questions['effort'] as Map)['levels'], [
        'Poco',
        'Medio',
        'Molto',
      ]);

      expect(answers, isNotNull);
      final urgent = answers!['urgent']!;
      expect(urgent.status, DecisionStatus.ok);
      expect(urgent.boolValue, isTrue);
      expect(urgent.probabilityOf('true'), 0.9);
      expect(urgent.topProbability, 0.9);
      expect(answers['queue']!.choice, 'access');
      expect(answers['effort']!.score, 1.5);
      expect(answers['effort']!.normalizedScore, 0.75);
    },
  );

  test('an abstention has no value and says why', () async {
    final rizzo = await _FakeRizzo.start(
      body: {
        'answers': {
          'deadline': _answer(
            'boolean',
            {'true': 0.1, 'false': 0.1, '__insufficient__': 0.8},
            status: 'insufficient_evidence',
            extra: {'value': null},
          ),
        },
      },
    );
    addTearDown(rizzo.stop);

    final answers = await DecisionService(baseUrl: rizzo.baseUrl).decide(
      state: {'message': 'ciao'},
      questions: {'deadline': const BooleanDecision('C\'è una scadenza?')},
    );

    final deadline = answers!['deadline']!;
    expect(deadline.status, DecisionStatus.insufficientEvidence);
    expect(deadline.boolValue, isNull);
    expect(deadline.isAccepted, isFalse);
  });

  test('abstention can be turned off per question', () {
    expect(const BooleanDecision('x', allowAbstain: false).toJson(), {
      'type': 'boolean',
      'instructions': 'x',
      'policy': {'allow_abstain': false},
    });
  });

  test(
    'a server that is down means null, so callers keep their fallback',
    () async {
      final rizzo = await _FakeRizzo.start();
      final url = rizzo.baseUrl;
      await rizzo.stop();

      final answers = await DecisionService(
        baseUrl: url,
      ).decide(state: 'x', questions: {'q': const BooleanDecision('q?')});
      expect(answers, isNull);
    },
  );

  test(
    'an error status or a malformed body means null, never a guess',
    () async {
      final failing = await _FakeRizzo.start(
        status: 422,
        body: {'detail': 'bad'},
      );
      addTearDown(failing.stop);
      expect(
        await DecisionService(
          baseUrl: failing.baseUrl,
        ).decide(state: 'x', questions: {'q': const BooleanDecision('q?')}),
        isNull,
      );

      final garbled = await _FakeRizzo.start(body: {'answers': 'nope'});
      addTearDown(garbled.stop);
      expect(
        await DecisionService(
          baseUrl: garbled.baseUrl,
        ).decide(state: 'x', questions: {'q': const BooleanDecision('q?')}),
        isNull,
      );
    },
  );

  test(
    'a slow server times out into null instead of blocking the UI',
    () async {
      final rizzo = await _FakeRizzo.start(stall: const Duration(seconds: 2));
      addTearDown(rizzo.stop);

      final answers = await DecisionService(
        baseUrl: rizzo.baseUrl,
        timeout: const Duration(milliseconds: 200),
      ).decide(state: 'x', questions: {'q': const BooleanDecision('q?')});
      expect(answers, isNull);
    },
  );

  test('isAvailable reads /health', () async {
    final ready = await _FakeRizzo.start(body: {'status': 'ready'});
    addTearDown(ready.stop);
    expect(await DecisionService(baseUrl: ready.baseUrl).isAvailable(), isTrue);
    expect(ready.lastPath, '/health');

    final loading = await _FakeRizzo.start(body: {'status': 'loading'});
    addTearDown(loading.stop);
    expect(
      await DecisionService(baseUrl: loading.baseUrl).isAvailable(),
      isFalse,
    );
  });

  test('refuses a non-loopback endpoint: AI stays on this machine', () {
    expect(
      () => DecisionService(baseUrl: 'http://192.168.1.10:8017'),
      throwsArgumentError,
    );
    expect(
      () => DecisionService(baseUrl: 'https://api.typesafe.ai'),
      throwsArgumentError,
    );
    expect(DecisionService(baseUrl: 'http://localhost:8017'), isNotNull);
    expect(DecisionService(baseUrl: 'http://[::1]:8017'), isNotNull);
  });

  test('question ids and choice ids follow the server contract', () {
    expect(
      () => ChoiceDecision('x', const {'bad id!': 'a', 'ok': 'b'}).toJson(),
      throwsArgumentError,
    );
    expect(
      () => ChoiceDecision('x', const {'only': 'a'}).toJson(),
      throwsArgumentError,
    );
  });

  // Rizzo Flow's /health, as this machine answered on 2026-10-12: the card
  // says where the engine runs and which model it loaded, not just «Acceso».
  group('DecisionEngineHealth', () {
    test('reads model, device and load time', () {
      final h = DecisionEngineHealth.fromJson({
        'status': 'ready',
        'model': {
          'source': 'XHToken/Spark-X2.5-4B',
          'precision': 'q8_0',
          'device': 'gpu',
          'backend': 'vulkan',
          'device_name': 'AMD Radeon AI PRO R9700 (RADV GFX1201)',
          'load_seconds': 3.563769231999686,
        },
      })!;
      expect(h.ready, isTrue);
      expect(h.modelName, 'Spark-X2.5-4B');
      expect(h.precision, 'q8_0');
      expect(h.onGpu, isTrue);
      expect(h.where, 'AMD Radeon AI PRO R9700 (Vulkan)');
      expect(h.loadSeconds, closeTo(3.56, 0.01));
    });

    test('on the CPU, and without a model block, still reads', () {
      final cpu = DecisionEngineHealth.fromJson({
        'status': 'ready',
        'model': {'device': 'cpu', 'backend': 'cpu'},
      })!;
      expect(cpu.onGpu, isFalse);
      expect(cpu.where, 'CPU');
      expect(
        DecisionEngineHealth.fromJson({'status': 'loading'})!.ready,
        isFalse,
      );
      expect(DecisionEngineHealth.fromJson('nope'), isNull);
    });
  });
}
