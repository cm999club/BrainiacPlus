import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';

/// A fake OpenAI endpoint: answers [reply], or never answers when null.
class _Fake {
  final HttpServer server;
  final String? reply;
  final prompts = <String>[];

  /// Every request body, as the transport sent it.
  final bodies = <Map<String, dynamic>>[];

  _Fake(this.server, this.reply) {
    server.listen((req) async {
      final body = jsonDecode(await utf8.decodeStream(req)) as Map;
      bodies.add(body.cast<String, dynamic>());
      prompts.add((body['messages'] as List).last['content'] as String);
      if (reply == null) return; // hang
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'role': 'assistant', 'content': reply},
            },
          ],
        }),
      );
      await req.response.close();
    });
  }

  static Future<_Fake> start(String? reply) async =>
      _Fake(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), reply);

  ProjectArchitect architect({ModelParams Function()? params}) =>
      ProjectArchitect(
        ollama: OllamaService(
          baseUrl: 'http://127.0.0.1:${server.port}',
          model: 'fake',
        ),
        params: params ?? _architectParams,
      );
}

/// The «Strumenti rapidi» profile's «Proponi un piano» as the app resolves
/// it: 0.2, 2 048 to answer + 2 048 to reason, and the 90 s.
ModelParams _architectParams() =>
    resolveModelParams(ModelProfiles.defaults, ModelUse.architect);

const _fastapi = '''
{"name": "bollette_api", "recipe": "api.fastapi",
 "description": "Un'API che tiene le bollette",
 "features": ["Elenco bollette", "Aggiungi una bolletta", "elenco bollette",
   " ", "Scadenze", "Totale mensile", "Esporta CSV", "Grafico", "Settima"]}
''';

void main() {
  final servers = <_Fake>[];
  Future<_Fake> fake(String? reply) async {
    final f = await _Fake.start(reply);
    servers.add(f);
    return f;
  }

  tearDown(() async {
    for (final s in servers) {
      await s.server.close(force: true);
    }
    servers.clear();
  });

  test('a valid answer maps onto the catalogue: features trimmed, '
      'deduplicated and capped at 6', () async {
    final f = await fake(_fastapi);
    final out = await f.architect().propose('un\'API per le bollette');
    final p = out.proposal!;
    expect(out.failure, isNull);
    expect(p.recipe.id, 'api.fastapi');
    expect(p.type, AppType.api);
    expect(p.recipeWasDefaulted, isFalse);
    expect(p.name, 'bollette_api');
    expect(p.features, [
      'Elenco bollette',
      'Aggiungi una bolletta',
      'Scadenze',
      'Totale mensile',
      'Esporta CSV',
      'Grafico',
    ]);
    // The prompt offers only visible recipes, by id, plus the intent.
    expect(f.prompts.single, contains('- api.fastapi (API / backend)'));
    expect(f.prompts.single, isNot(contains('legacy.')));
    expect(f.prompts.single, contains('un\'API per le bollette'));
  });

  test('a fenced answer is read', () async {
    final f = await fake('```json\n$_fastapi\n```');
    final out = await f.architect().propose('api');
    expect(out.proposal!.recipe.id, 'api.fastapi');
  });

  test('a <think> preamble with braces of its own is ignored', () async {
    final f = await fake(
      '<think>Forse {"recipe": "web.vite-react"}? No, è un backend.</think>\n'
      '$_fastapi',
    );
    final out = await f.architect().propose('api');
    expect(out.proposal!.recipe.id, 'api.fastapi');
  });

  test('an unknown recipe id falls back to the type\'s recommended one, and '
      'says so', () async {
    final f = await fake(
      '{"name": "x", "recipe": "api.django", "type": "api", "features": []}',
    );
    final p = (await f.architect().propose('api')).proposal!;
    expect(p.recipe, defaultRecipeFor(AppType.api));
    expect(p.recipeWasDefaulted, isTrue);
  });

  test('a pinned type wins over a recipe of another type', () async {
    final f = await fake(_fastapi);
    final p = (await f.architect().propose(
      'bollette',
      pinned: AppType.web,
    )).proposal!;
    expect(p.type, AppType.web);
    expect(p.recipe, defaultRecipeFor(AppType.web));
    expect(p.recipeWasDefaulted, isTrue);
    expect(f.prompts.single, contains('ha già scelto il tipo: Web app'));
    expect(f.prompts.single, isNot(contains('api.fastapi')));
  });

  test('an experimental stack is offered only to who names it', () async {
    final f = await fake(_fastapi);
    await f.architect().propose('un programma per rinominare le foto');
    await f.architect().propose('un programma in Blood');
    expect(f.prompts.first, isNot(contains('cli.blood')));
    expect(f.prompts.last, contains('cli.blood'));
    expect(f.prompts.last, contains('api.blood'));
  });

  test('prose with no proposal is unreadable', () async {
    final f = await fake('Certo! Ti consiglio FastAPI.');
    final out = await f.architect().propose('api');
    expect(out.failure, ProposeFailure.unreadable);
  });

  test('a backend that is off is «no answer»', () async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close(force: true);
    final out = await ProjectArchitect(
      ollama: OllamaService(baseUrl: 'http://127.0.0.1:$port', model: 'x'),
      params: _architectParams,
    ).propose('api');
    expect(out.failure, ProposeFailure.noAnswer);
  });

  test('architect time limit comes from the profile: too slow is «no '
      'answer», not a hang', () async {
    final f = await fake(null);
    final out = await f
        .architect(
          params: () => _architectParams().copyWith(
            timeLimit: const Duration(milliseconds: 200),
          ),
        )
        .propose('api');
    expect(out.failure, ProposeFailure.noAnswer);
  });

  test('the profile\'s 90 s is the default time limit, and the call is '
      'asked with its length and temperature', () async {
    final f = await fake(_fastapi);
    final params = _architectParams();
    expect(params.timeLimit, const Duration(seconds: 90));

    await f.architect().propose('un\'API per le bollette');

    final body = f.bodies.single;
    expect(body['max_tokens'], 4096);
    expect(body['temperature'], 0.2);
  });

  test('no limit means no timer: the architect waits until the user '
      'cancels', () async {
    final f = await fake(null);
    final token = CancelToken();
    final run = f
        .architect(params: () => const ModelParams(use: ModelUse.architect))
        .propose('api', cancel: token);
    var done = false;
    unawaited(run.then((_) => done = true));

    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(done, isFalse, reason: 'nothing ends it but the user');

    token.cancel();
    expect((await run).failure, ProposeFailure.cancelled);
  });

  test('«Annulla» is a cancel, not an error', () async {
    final f = await fake(null);
    final token = CancelToken();
    final run = f.architect().propose('api', cancel: token);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    token.cancel();
    expect((await run).failure, ProposeFailure.cancelled);
  });

  group('composeBuildBrief', () {
    final vite = recipeById('web.vite-react')!;
    final fastapi = recipeById('api.fastapi')!;

    test('lists the features in order with the stack\'s notes', () {
      final brief = composeBuildBrief(
        features: ['Elenco', ' ', 'Modulo'],
        recipe: vite,
        description: 'una lista della spesa',
      );
      expect(
        brief,
        startsWith('Costruisci una lista della spesa (stack: ${vite.label}).'),
      );
      expect(brief, contains('1. Elenco\n2. Modulo'));
      expect(brief, contains(vite.agentNotes));
      expect(brief, contains('.brainiac/plan.md'));
    });

    test('is deterministic: changing the stack only swaps its parts', () {
      final a = composeBuildBrief(features: ['Elenco'], recipe: vite);
      final b = composeBuildBrief(features: ['Elenco'], recipe: fastapi);
      expect(composeBuildBrief(features: ['Elenco'], recipe: vite), a);
      expect(b, contains(fastapi.agentNotes));
      expect(b, isNot(contains(vite.agentNotes)));
    });

    test('only the words: a small first version to start from', () {
      final brief = composeBuildBrief(
        features: const [],
        recipe: vite,
        description: 'una lista della spesa',
      );
      expect(brief, startsWith('Costruisci una lista della spesa'));
      expect(brief, contains('una prima versione piccola che funziona'));
      expect(brief, isNot(contains('Funzioni, in quest\'ordine')));
    });

    test('nothing said at all, no brief: nothing for the agent to build', () {
      expect(composeBuildBrief(features: [' '], recipe: vite), isEmpty);
    });
  });

  group('composeDraftBrief', () {
    test('the brief is read first, then the points in order', () {
      final brief = composeDraftBrief(
        made: 'Reel o storia',
        points: const ['Un gancio', ' ', 'Sottotitoli'],
        description: 'Come faccio il pane.',
        hasMaterials: true,
      );
      expect(
        brief,
        startsWith(
          'Prepara la prima bozza: Reel o storia. Come faccio il '
          'pane.\n',
        ),
      );
      expect(brief, contains('Prima leggi `brief.md`'));
      expect(brief, contains('`inbox/`'));
      expect(brief, contains('1. Un gancio\n2. Sottotitoli'));
      expect(brief, contains('`exports/`'));
    });

    test('no points and no material: neither is mentioned', () {
      final brief = composeDraftBrief(made: 'Logo e marchio', points: const []);
      expect(brief, startsWith('Prepara la prima bozza: Logo e marchio.\n'));
      expect(brief, isNot(contains('inbox')));
      expect(brief, isNot(contains('plan.md')));
    });
  });
}
