import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/features/ai_assistant/services/projects_tool.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_project_create.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_project_creations.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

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
      expect(r.outcome?.id, 'reel');
      final brief = r.briefIn(italianL10n);
      expect(brief, startsWith('# Reel o storia'));
      expect(brief, contains('`inbox/`'));
      expect(r.apps, r.recipe.craftApps);
      expect(
        readPhoneProjectCreate({'name': 'x'}).briefIn(italianL10n),
        isEmpty,
      );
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

    test('cosa si crea, con le sue scelte e di cosa parla', () {
      final r = readPhoneProjectCreate({
        'name': 'Pane in casa',
        'outcome': 'reel',
        'description': ' come faccio il pane in casa ',
        'choices': {'format': '1x1', 'length': 'mai', 'altro': 'x'},
      });
      expect(r.outcome?.id, 'reel');
      expect(r.recipe.id, 'creative.video');
      expect(r.choices['format'], '1x1');
      // Un'opzione che il computer non ha resta su quella di partenza.
      expect(r.choices['length'], r.outcome!.defaults['length']);
      expect(r.choices.keys, isNot(contains('altro')));
      final brief = r.briefIn(italianL10n);
      expect(brief, contains('come faccio il pane in casa'));
      expect(brief, contains('Formato: 1:1'));
      expect(brief, contains('`inbox/`'));
    });

    test('senza nome lo prende dalle parole, o da cosa si crea', () {
      final said = readPhoneProjectCreate({
        'outcome': 'reel',
        'description': 'come faccio il pane in casa',
      });
      expect(said.name, 'Pane in casa');
      expect(said.autoName, isTrue);
      final silent = readPhoneProjectCreate({'outcome': 'reel'});
      expect(silent.name, 'Reel o storia');
      final typed = readPhoneProjectCreate({'outcome': 'reel', 'name': 'Mio'});
      expect(typed.autoName, isFalse);
    });

    test('ciò che esegue comandi vuole il permesso dell\'agente', () {
      for (final outcome in ['telegram-bot', 'phone-app', 'scene-3d']) {
        expect(
          () => readPhoneProjectCreate({'name': 'x', 'outcome': outcome}),
          throwsA(
            isA<SessionRequestError>().having((e) => e.code, 'code', 'refused'),
          ),
          reason: outcome,
        );
      }
      final bot = readPhoneProjectCreate({
        'name': 'Promemoria',
        'outcome': 'telegram-bot',
        'description': 'un bot che ricorda le medicine',
        'start': true,
      }, canRun: true);
      expect(bot.recipe.type, AppType.bot);
      expect(bot.start, isTrue);
      expect(bot.briefIn(italianL10n), isEmpty);
      // Un progetto di file comincia quando il materiale è arrivato.
      expect(
        readPhoneProjectCreate({
          'outcome': 'reel',
          'start': true,
        }, canRun: true).start,
        isFalse,
      );
    });

    test('una voce sconosciuta e una descrizione che non è testo sono '
        'rifiutate', () {
      Matcher refuses(String code) => throwsA(
        isA<SessionRequestError>().having((e) => e.code, 'code', code),
      );
      expect(
        () => readPhoneProjectCreate({'outcome': 'ologramma'}),
        refuses('badOutcome'),
      );
      expect(
        () => readPhoneProjectCreate({'outcome': 3}),
        refuses('badOutcome'),
      );
      expect(
        () => readPhoneProjectCreate({'outcome': 'reel', 'description': 3}),
        refuses('badText'),
      );
      expect(
        () => readPhoneProjectCreate({
          'outcome': 'reel',
          'description': 'a' * (maxPhoneProjectDescription + 1),
        }),
        refuses('badText'),
      );
    });

    test('il telefono riceve tutta la galleria, nella lingua del '
        'computer', () {
      final json = phoneProjectRecipesJson(
        l10n: lookupAppLocalizations(const Locale('en')),
        canRun: true,
      );
      expect(json['canRunAgent'], isTrue);
      final outcomes = [
        for (final o in json['outcomes'] as List) o as Map<String, Object?>,
      ];
      expect(
        [for (final o in outcomes) o['id']],
        [for (final o in projectOutcomes) o.id],
      );
      final groups = [for (final g in json['groups'] as List) (g as Map)['id']];
      expect(outcomes.every((o) => groups.contains(o['group'])), isTrue);
      final reel = outcomes.firstWhere((o) => o['id'] == 'reel');
      expect(reel['label'], 'Reel or story');
      expect(reel['runs'], isFalse);
      expect(reel['choices'], isNotEmpty);
      expect(reel['requests'], hasLength(3));
      final bot = outcomes.firstWhere((o) => o['id'] == 'telegram-bot');
      expect(bot['runs'], isTrue);
      // Una risposta sta comoda in un messaggio della sessione (1 MiB).
      expect(jsonEncode(json).length, lessThan(64 * 1024));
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
            PhoneProjectAsk ask, {
            void Function(CreationState state)? onState,
          }) async {
            created.add((ask.name, ask.recipe.id));
            onState?.call(
              const CreationState(
                phase: CreationPhase.running,
                stages: [
                  CreationStage('Controllo l\'ambiente', StageState.done),
                  CreationStage('Preparo la cartella', StageState.running),
                  CreationStage('Scrivo i file del progetto'),
                ],
              ),
            );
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

    test('con `outcome` risponde subito, e la si segue fino alla '
        'fine', () async {
      gate = Completer<void>();
      final route = container.read(_routeProvider);
      final begun = await route('project.create', {
        'outcome': 'reel',
        'description': 'il pane',
      });
      // Risposta e domanda come le scrivono i telefoni.
      final wire =
          jsonDecode(
                File(
                  'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/'
                  'session_project_creation.json',
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      expect(begun.keys, (wire['begun'] as Map).keys);
      final id = begun['creation'];
      expect((wire['follow'] as Map).keys, ['creation']);
      expect(await route('project.creation', {'creation': id}), {
        'phase': 'running',
        'done': 1,
        'total': 3,
        'step': 'Preparo la cartella',
      });
      await expectLater(
        route('project.create', {'outcome': 'logo'}),
        throwsA(
          isA<SessionRequestError>().having((e) => e.code, 'code', 'busy'),
        ),
      );
      gate!.complete();
      await pumpEventQueue();
      final end = await route('project.creation', {'creation': id});
      expect(end['phase'], 'done');
      expect(end['path'], '/home/u/BrainiacProjects/video-dicembre');
      expect(end['name'], 'video-dicembre');
      expect(end['agent'], isFalse);
      // Un'altra creazione, o un'app ripartita: non è questa.
      for (final other in [null, '99', 0]) {
        expect(await route('project.creation', {'creation': other}), {
          'phase': 'unknown',
        });
      }
    });

    test('una creazione seguita che fallisce dice perché', () async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          phoneProjectCreatorProvider.overrideWithValue(
            (_, {onState}) async =>
                const ScaffoldResult(ok: false, message: 'Manca flutter.'),
          ),
        ],
      );
      final route = container.read(_routeProvider);
      final begun = await route('project.create', {'outcome': 'reel'});
      await pumpEventQueue();
      expect(await route('project.creation', {'creation': begun['creation']}), {
        'phase': 'failed',
        'message': 'Manca flutter.',
      });
    });

    test('una creazione fallita arriva al telefono col motivo', () async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          phoneProjectCreatorProvider.overrideWithValue(
            (_, {onState}) async =>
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
