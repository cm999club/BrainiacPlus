import 'dart:async';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/features/ai_assistant/services/projects_tool.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_project_create.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// `project.create` dal telefono: solo progetti creativi, un nome vero, una
/// creazione per volta, con la stessa creazione della chat.

typedef _Route =
    Future<Map<String, Object?>> Function(
      String method,
      Map<String, Object?> params,
    );

final _routeProvider = Provider<_Route>(
  (ref) =>
      (method, params) => routePhoneRequest(
        ref,
        '7f3a9c1e',
        method,
        params,
        broadcast: (_, _) {},
      ),
);

void main() {
  group('readPhoneProjectCreate', () {
    test('nome e ricetta creativa', () {
      final r = readPhoneProjectCreate({
        'name': '  Video dicembre ',
        'recipe': 'creative.photo',
      });
      expect(r.name, 'Video dicembre');
      expect(r.recipe.id, 'creative.photo');
    });

    test('senza ricetta: video', () {
      expect(readPhoneProjectCreate({'name': 'x'}).recipe.id, 'creative.video');
    });

    test('nome vuoto, lungo, con barre o caratteri nascosti: badName', () {
      for (final name in [
        '',
        '   ',
        3,
        'x' * (maxPhoneProjectName + 1),
        'a/b',
        r'a\b',
        'abc\u202Edef',
      ]) {
        expect(
          () => readPhoneProjectCreate({'name': name}),
          throwsA(
            isA<SessionRequestError>().having((e) => e.code, 'code', 'badName'),
          ),
          reason: '$name',
        );
      }
    });

    test('una ricetta che non è creativa: badRecipe', () {
      expect(
        () => readPhoneProjectCreate({'name': 'x', 'recipe': 'api.axum'}),
        throwsA(
          isA<SessionRequestError>().having((e) => e.code, 'code', 'badRecipe'),
        ),
      );
    });

    test('un modello scrive il brief, le app di partenza sono della '
        'ricetta', () {
      final r = readPhoneProjectCreate({
        'name': 'Reel',
        'recipe': 'creative.video',
        'template': 'reel',
      });
      expect(r.brief, startsWith('# Brief · Reel social'));
      expect(r.brief, contains('inbox/'));
      expect(r.apps, r.recipe.craftApps);
      expect(readPhoneProjectCreate({'name': 'x'}).brief, isEmpty);
    });

    test('le app scelte dal telefono, senza doppioni', () {
      final r = readPhoneProjectCreate({
        'name': 'x',
        'recipe': 'creative.video',
        'apps': ['filmcraft', 'filmcraft', 'photocraft'],
      });
      expect(r.apps, ['filmcraft', 'photocraft']);
      expect(
        readPhoneProjectCreate({'name': 'x', 'apps': <String>[]}).apps,
        isEmpty,
      );
    });

    test('un modello di un altro tipo e un\'app sconosciuta sono '
        'rifiutati', () {
      expect(
        () => readPhoneProjectCreate({
          'name': 'x',
          'recipe': 'creative.video',
          'template': 'logo',
        }),
        throwsA(
          isA<SessionRequestError>().having(
            (e) => e.code,
            'code',
            'badTemplate',
          ),
        ),
      );
      for (final apps in [
        ['../../bin/sh'],
        'filmcraft',
        [1],
      ]) {
        expect(
          () => readPhoneProjectCreate({'name': 'x', 'apps': apps}),
          throwsA(
            isA<SessionRequestError>().having((e) => e.code, 'code', 'badApps'),
          ),
        );
      }
    });

    test('ogni ricetta dice i suoi modelli e le sue app', () {
      final recipes = [
        for (final r in phoneProjectRecipesJson()['recipes'] as List) r as Map,
      ];
      final video = recipes.firstWhere((r) => r['id'] == 'creative.video');
      expect([
        for (final t in video['templates'] as List) (t as Map)['id'],
      ], containsAll(['reel', 'spot']));
      final apps = [for (final a in video['apps'] as List) a as Map];
      expect(apps.map((a) => a['id']), contains('filmcraft'));
      expect(apps.every((a) => a['on'] == true), isTrue);
      final custom = recipes.firstWhere((r) => r['id'] == 'creative.custom');
      expect((custom['apps'] as List).length, greaterThan(5));
      expect(
        (custom['apps'] as List).every((a) => (a as Map)['on'] == false),
        isTrue,
      );
    });

    test('i tipi offerti sono i creativi', () {
      final ids = [
        for (final r in phoneProjectRecipesJson()['recipes'] as List)
          (r as Map)['id'],
      ];
      expect(ids, contains('creative.video'));
      expect(ids.every((id) => (id as String).startsWith('creative.')), isTrue);
      // Vuole Node e Blender: si crea dal computer.
      expect(ids, isNot(contains('creative.3d')));
      expect(
        () => readPhoneProjectCreate({'name': 'x', 'recipe': 'creative.3d'}),
        throwsA(isA<SessionRequestError>()),
      );
    });
  });

  group('routePhoneRequest project.create', () {
    late List<(String, String)> created;
    late Completer<void>? gate;
    late ProviderContainer container;

    setUp(() {
      created = [];
      gate = null;
      container = ProviderContainer(
        overrides: [
          phoneProjectCreatorProvider.overrideWithValue((
            PhoneProjectAsk ask,
          ) async {
            created.add((ask.name, ask.recipe.id));
            await gate?.future;
            return ScaffoldResult(
              ok: true,
              projectPath: '/home/u/BrainiacProjects/video-dicembre',
              message: 'Creato.',
            );
          }),
        ],
      );
    });
    tearDown(() => container.dispose());

    test('crea e torna percorso e nome della cartella', () async {
      final r = await container.read(_routeProvider)('project.create', {
        'name': 'Video dicembre',
        'recipe': 'creative.video',
      });
      expect(created, [('Video dicembre', 'creative.video')]);
      expect(r['path'], '/home/u/BrainiacProjects/video-dicembre');
      expect(r['name'], 'video-dicembre');
    });

    test('una creazione per volta: la seconda è busy', () async {
      gate = Completer<void>();
      final route = container.read(_routeProvider);
      final first = route('project.create', {'name': 'a'});
      await expectLater(
        route('project.create', {'name': 'b'}),
        throwsA(
          isA<SessionRequestError>().having((e) => e.code, 'code', 'busy'),
        ),
      );
      gate!.complete();
      await first;
      expect(created.map((c) => c.$1), ['a']);
    });

    test('una creazione fallita arriva al telefono col motivo', () async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          phoneProjectCreatorProvider.overrideWithValue(
            (_) async =>
                const ScaffoldResult(ok: false, message: 'Cartella già presa.'),
          ),
        ],
      );
      await expectLater(
        container.read(_routeProvider)('project.create', {'name': 'a'}),
        throwsA(
          isA<SessionRequestError>()
              .having((e) => e.code, 'code', 'refused')
              .having((e) => e.reason, 'reason', 'Cartella già presa.'),
        ),
      );
    });
  });
}
