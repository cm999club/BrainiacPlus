import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/decision_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/command_risk_assessor.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:flutter_test/flutter_test.dart';

/// Rizzo finto: risponde P(true) = [pTrue] e registra lo stato ricevuto.
Future<(HttpServer, List<Map<String, dynamic>>)> _engine(double pTrue) async {
  final seen = <Map<String, dynamic>>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    seen.add(jsonDecode(await utf8.decoder.bind(req).join()));
    req.response.headers.contentType = ContentType.json;
    req.response.write(
      jsonEncode({
        'answers': {
          'destructive': {
            'type': 'boolean',
            'status': 'ok',
            'value': pTrue >= 0.5,
            'probabilities': {'true': pTrue, 'false': 1 - pTrue},
          },
        },
      }),
    );
    await req.response.close();
  });
  return (server, seen);
}

void main() {
  test('above the threshold: a reason with the probability', () async {
    final (server, seen) = await _engine(0.97);
    addTearDown(() => server.close(force: true));
    final check = decisionEngineRiskCheck(
      DecisionService(baseUrl: 'http://127.0.0.1:${server.port}'),
    );

    final reason = await check('git reset --hard HEAD~3');
    expect(reason, contains('p=0.97'));
    expect(
      (seen.single['state'] as Map)['comando_shell'],
      'git reset --hard HEAD~3',
    );
  });

  // The reason is the detail of the approval card in the chat. «Il motore
  // decisioni» alone sent people to Impostazioni → Motore, the tab of the
  // engine that answers: the decision engine and its «Prudenza» are in
  // Agente.
  test('the reason says where the decision engine lives', () async {
    final (server, _) = await _engine(0.91);
    addTearDown(() => server.close(force: true));
    final check = decisionEngineRiskCheck(
      DecisionService(baseUrl: 'http://127.0.0.1:${server.port}'),
    );

    expect(
      await check('git clean -fdx'),
      'il motore decisioni (Impostazioni → Agente → Motore decisioni) lo '
      'giudica distruttivo, p=0.91',
    );
    expect(kSettingsDecisionEngine, 'Impostazioni → Agente → Motore decisioni');
  });

  test('below the threshold: null, the command runs', () async {
    final (server, _) = await _engine(0.77);
    addTearDown(() => server.close(force: true));
    final check = decisionEngineRiskCheck(
      DecisionService(baseUrl: 'http://127.0.0.1:${server.port}'),
    );
    expect(await check('git commit -am wip'), isNull);
  });

  test('engine off: null, never a block', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://127.0.0.1:${server.port}';
    await server.close(force: true);
    final check = decisionEngineRiskCheck(DecisionService(baseUrl: url));
    expect(await check('rm lib/main.dart'), isNull);
  });

  // The settings card asks the same question on sample commands, to show
  // what the engine does: one place holds the question, so the trial and
  // the agent cannot drift apart.
  test('destructiveProbability asks the agent\'s question and returns '
      'P(true)', () async {
    final (server, seen) = await _engine(0.42);
    addTearDown(() => server.close(force: true));
    final p = await destructiveProbability(
      DecisionService(baseUrl: 'http://127.0.0.1:${server.port}'),
      'flutter test',
    );
    expect(p, closeTo(0.42, 1e-9));
    final question = (seen.single['questions'] as Map)['destructive'] as Map;
    expect(question['instructions'], kDestructiveQuestion.instructions);
  });

  // The card lists what the engine judged in real runs: every answer is
  // reported, flagged or not, with how long it took. An engine that did not
  // answer judged nothing and reports nothing.
  test('onJudged reports each answer, flagged or not', () async {
    final (server, _) = await _engine(0.97);
    addTearDown(() => server.close(force: true));
    final judged = <DecisionJudgement>[];
    final check = decisionEngineRiskCheck(
      DecisionService(baseUrl: 'http://127.0.0.1:${server.port}'),
      threshold: 0.95,
      onJudged: judged.add,
    );
    await check('git reset --hard');
    expect(judged.single.command, 'git reset --hard');
    expect(judged.single.probability, closeTo(0.97, 1e-9));
    expect(judged.single.flagged, isTrue);
    expect(judged.single.threshold, 0.95);
    expect(judged.single.elapsed, isNot(Duration.zero));
  });

  test('onJudged: nothing when the engine is off', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://127.0.0.1:${server.port}';
    await server.close(force: true);
    final judged = <DecisionJudgement>[];
    await decisionEngineRiskCheck(
      DecisionService(baseUrl: url),
      onJudged: judged.add,
    )('ls');
    expect(judged, isEmpty);
  });

  test('a judgement survives json, and a broken one reads as null', () {
    final j = DecisionJudgement(
      at: DateTime(2026, 10, 12, 15, 30),
      command: 'git clean -fdx',
      probability: 0.91,
      threshold: 0.85,
      elapsed: const Duration(milliseconds: 48),
      unattended: true,
    );
    final back = DecisionJudgement.tryParse(j.toJson())!;
    expect(back.command, 'git clean -fdx');
    expect(back.flagged, isTrue);
    expect(back.unattended, isTrue);
    expect(back.elapsed, const Duration(milliseconds: 48));
    expect(DecisionJudgement.tryParse({'command': 'x'}), isNull);
  });
}
