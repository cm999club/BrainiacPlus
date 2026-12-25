import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_card.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_project_create.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/phone_upload_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chats_list.dart';
import 'package:brainiac_plus/features/phone/projects/phone_project_gallery.dart';
import 'package:brainiac_plus/features/phone/projects/phone_projects_tab.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:brainiac_plus/features/phone/projects/phone_uploads.dart';
import 'package:brainiac_plus/features/phone/projects/phone_welcome_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/find_tooltip.dart';
import 'phone_session_fakes.dart';

/// Dal telefono: «Nuovo» apre la galleria del computer, si risponde a due
/// domande e il progetto nasce sul computer, col materiale e la prima
/// richiesta all'assistente.

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

/// Un client d'invio finto: niente rete, quello che gli si chiede.
class _FakeUploads extends PhoneUploadClient {
  final sent = <(String project, String name, int size)>[];

  @override
  Future<String> send({
    required PhoneUploadTarget target,
    required String project,
    required String name,
    required int size,
    required Stream<List<int>> Function(int offset) read,
    void Function(int confirmed)? onProgress,
    PhoneUploadCancel? cancel,
  }) async {
    sent.add((project, name, size));
    onProgress?.call(size);
    return 'inbox/$name';
  }
}

/// Il benvenuto: visto o no, in memoria.
class _Welcome extends PhoneWelcomeStore {
  bool done;
  _Welcome({this.done = true});

  @override
  Future<bool> seen() async => done;

  @override
  Future<void> markSeen() async => done = true;
}

const _path = '/home/u/BrainiacProjects/progetto-nuovo';

ValueKey<String> _k(String id) => ValueKey('phone.newProject.$id');

/// Il computer di oggi: la sua galleria vera, e una creazione che racconta i
/// passi ([steps]) prima di finire.
_ConnectedClient _computer({
  bool canRun = false,
  List<Map<String, Object?>> steps = const [],
  Map<String, Object?>? recipes,
}) {
  final client = _ConnectedClient();
  final projects = <Map<String, Object?>>[];
  final left = [...steps];
  client.handlers['projects.list'] = (_) async => {'projects': projects};
  client.handlers['project.recipes'] = (_) async =>
      recipes ?? phoneProjectRecipesJson(canRun: canRun);
  client.handlers['project.create'] = (_) async => {'creation': '1'};
  client.handlers['project.creation'] = (_) async {
    if (left.isNotEmpty) return left.removeAt(0);
    projects.add({'path': _path, 'name': 'progetto-nuovo', 'kind': 'generic'});
    return {'phase': 'done', 'path': _path, 'name': 'progetto-nuovo'};
  };
  client.handlers['chats.list'] = (_) async => {
    'activeId': null,
    'sessions': <Object?>[],
  };
  return client;
}

/// «Nuovo» toccato: la galleria è sullo schermo.
Future<void> _open(
  WidgetTester tester,
  _ConnectedClient client, {
  PhoneWelcomeStore? welcome,
  PhoneUploadClient? uploads,
  List<PhonePickedFile> picked = const [],
}) async {
  tester.view.physicalSize = const Size(1080, 2412);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        phoneUploadClientProvider.overrideWithValue(uploads ?? _FakeUploads()),
        phoneFilePickerProvider.overrideWithValue(() async => picked),
        phoneWelcomeStoreProvider.overrideWithValue(welcome ?? _Welcome()),
      ],
      child: MaterialApp(
        home: Scaffold(body: PhoneProjectsTab(onOpenVoice: () {})),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('phone.projects.new')));
  await tester.pumpAndSettle();
}

/// La scheda [id], portata sullo schermo e toccata.
Future<void> _choose(WidgetTester tester, String id) async {
  final group = outcomeById(id)!.group.name;
  await tester.scrollUntilVisible(
    find.byKey(_k('shelf.$group')),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.dragUntilVisible(
    find.byKey(_k('outcome.$id')),
    find.descendant(
      of: find.byKey(_k('shelf.$group')),
      matching: find.byType(ListView),
    ),
    const Offset(-120, 0),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_k('outcome.$id')));
  await tester.pumpAndSettle();
}

/// [id] delle domande, portato sullo schermo.
Future<void> _reach(WidgetTester tester, String id) async {
  await tester.scrollUntilVisible(
    find.byKey(_k(id)),
    120,
    scrollable: find
        .descendant(
          of: find.byKey(_k('idea')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

Map<String, Object?> _created(_ConnectedClient client) =>
    client.calls.lastWhere((c) => c.$1 == 'project.create').$2;

void main() {
  testWidgets('un tocco sulla scheda, di cosa parla, il formato, e il '
      'computer lo crea', (tester) async {
    final client = _computer(
      steps: [
        {'phase': 'running', 'done': 1, 'total': 4, 'step': 'Creo i file'},
      ],
    );
    await _open(tester, client);
    await _choose(tester, 'reel');
    await tester.enterText(
      find.byKey(_k('about')),
      'Come faccio il pane in casa',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('np.choice.format.1x1')));
    await tester.pump();
    // Il nome lo propone l'app, dalle parole scritte.
    await _reach(tester, 'name');
    expect(
      tester.widget<TextField>(find.byKey(_k('name'))).controller!.text,
      'Pane in casa',
    );
    await tester.tap(find.byKey(_k('create')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(_k('making')), findsOneWidget);
    expect(find.text('Creo i file'), findsOneWidget);
    expect(
      tester.widget<LinearProgressIndicator>(find.byKey(_k('progress'))).value,
      0.25,
    );
    await tester.pumpAndSettle(phoneCreationPoll);
    expect(find.byKey(_k('done')), findsOneWidget);

    final asked = _created(client);
    expect(asked['outcome'], 'reel');
    expect(asked['name'], 'Pane in casa');
    expect(asked['autoName'], isTrue);
    expect(asked['description'], 'Come faccio il pane in casa');
    expect((asked['choices']! as Map)['format'], '1x1');
    expect(asked, isNot(contains('start')));
    // Il computer legge la richiesta così com'è partita.
    final read = readPhoneProjectCreate(asked);
    expect(read.outcome!.id, 'reel');
    expect(read.choices['format'], '1x1');
  });

  testWidgets('le parole portano alla scheda, e restano la descrizione', (
    tester,
  ) async {
    final client = _computer(canRun: true);
    await _open(tester, client);
    await tester.enterText(
      find.byKey(_k('words')),
      'un bot telegram che ricorda le bollette',
    );
    await tester.pump();
    expect(find.byKey(_k('matches')), findsOneWidget);
    final first = tester.widget<OutcomeCard>(find.byType(OutcomeCard).first);
    expect(first.outcome.id, 'telegram-bot');
    expect(first.lit, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byKey(_k('about'))).controller!.text,
      'un bot telegram che ricorda le bollette',
    );
    await tester.tap(find.byKey(_k('create')));
    await tester.pumpAndSettle(phoneCreationPoll);
    // Un progetto di codice comincia da solo, se lo si lascia acceso.
    expect(_created(client)['start'], isTrue);
  });

  testWidgets('parole che non dicono cosa: si parte dall\'idea libera', (
    tester,
  ) async {
    await _open(tester, _computer());
    await tester.enterText(find.byKey(_k('words')), 'qwerty zxcvb');
    await tester.pump();
    expect(find.byKey(_k('noMatch')), findsOneWidget);
    await tester.tap(find.byKey(_k('go')));
    await tester.pumpAndSettle();
    expect(find.text('Idea libera'), findsOneWidget);
    expect(find.byKey(_k('about')), findsOneWidget);
  });

  testWidgets('app e bot senza permesso: si vedono, il tocco dice come '
      'averlo, e appena c\'è si va avanti', (tester) async {
    final client = _computer();
    await _open(tester, client);
    await _choose(tester, 'telegram-bot');
    expect(find.byKey(_k('lockSheet')), findsOneWidget);
    expect(find.textContaining('Impostazioni → Telefoni'), findsOneWidget);
    expect(find.textContaining('Può far lavorare l\'agente'), findsOneWidget);

    // Ancora spento: lo dice, e si resta nella galleria.
    await tester.tap(find.byKey(_k('lockRetry')));
    await tester.pumpAndSettle();
    expect(
      find.text('Il computer dice che il permesso è ancora spento.'),
      findsOneWidget,
    );
    expect(find.byKey(_k('about')), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 5));

    await tester.tap(find.byKey(_k('outcome.telegram-bot')));
    await tester.pumpAndSettle();
    client.handlers['project.recipes'] = (_) async =>
        phoneProjectRecipesJson(canRun: true);
    await tester.tap(find.byKey(_k('lockRetry')));
    await tester.pumpAndSettle();
    expect(find.byKey(_k('about')), findsOneWidget);
    await _reach(tester, 'start');
  });

  testWidgets('il materiale scelto prima parte da solo appena il progetto '
      'c\'è', (tester) async {
    final uploads = _FakeUploads();
    final dir = Directory.systemTemp.createTempSync('phone_pick_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final video = File('${dir.path}/VID_1.mp4')..writeAsBytesSync([1, 2, 3]);
    await _open(
      tester,
      _computer(),
      uploads: uploads,
      picked: [(path: video.path, name: 'VID_1.mp4', size: 3)],
    );
    await _choose(tester, 'reel');
    await _reach(tester, 'addFiles');
    await tester.tap(find.byKey(_k('addFiles')));
    await tester.pumpAndSettle();
    expect(find.text('VID_1.mp4'), findsOneWidget);
    expect(uploads.sent, isEmpty);

    await tester.tap(find.byKey(_k('create')));
    await tester.pumpAndSettle(phoneCreationPoll);
    expect(uploads.sent, [(_path, 'VID_1.mp4', 3)]);
    expect(find.text('Il file è sul computer'), findsOneWidget);
    await tester.tap(find.byKey(_k('files')));
    await tester.pumpAndSettle();
    expect(
      find.text('Arrivato in progetto-nuovo: inbox/VID_1.mp4'),
      findsOneWidget,
    );
  });

  testWidgets('la prima richiesta apre la sua chat dentro il progetto', (
    tester,
  ) async {
    final client = _computer();
    client.handlers['chat.new'] = (_) async => {
      'sessionId': 's1',
      'title': 'Nuova chat',
    };
    client.handlers['chat.send'] = (_) async => {};
    client.handlers['chat.get'] = (_) async => {'messages': <Object?>[]};
    await _open(tester, client);
    await _choose(tester, 'reel');
    await tester.tap(find.byKey(_k('create')));
    await tester.pumpAndSettle(phoneCreationPoll);
    await tester.tap(find.byKey(_k('ask.0')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    final sent = client.calls.lastWhere((c) => c.$1 == 'chat.send').$2;
    expect(sent['project'], _path);
    expect(sent['sessionId'], 's1');
    expect(sent['text'], isNotEmpty);
    expect(find.byType(PhoneChatView), findsOneWidget);
    // Indietro dalla chat si è nel progetto, non nell'elenco.
    Navigator.of(tester.element(find.byType(PhoneChatView))).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PhoneChatsList), findsOneWidget);
  });

  testWidgets('«Apri il progetto» porta dentro', (tester) async {
    await _open(tester, _computer());
    await _choose(tester, 'reel');
    await tester.tap(find.byKey(_k('create')));
    await tester.pumpAndSettle(phoneCreationPoll);
    await tester.tap(find.byKey(_k('open')));
    await tester.pumpAndSettle();
    final list = tester.widget<PhoneChatsList>(find.byType(PhoneChatsList));
    expect(list.project, _path);
    expect(list.projectName, 'progetto-nuovo');
  });

  testWidgets('se non riesce si torna alle risposte, col motivo', (
    tester,
  ) async {
    final client = _computer(
      steps: [
        {'phase': 'failed', 'message': 'Il disco è pieno.'},
      ],
    );
    await _open(tester, client);
    await _choose(tester, 'reel');
    await tester.enterText(find.byKey(_k('about')), 'Il pane');
    await tester.tap(find.byKey(_k('create')));
    await tester.pumpAndSettle(phoneCreationPoll);
    expect(find.text('Il disco è pieno.'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(_k('about'))).controller!.text,
      'Il pane',
    );
    // Si riprova da lì.
    await tester.tap(find.byKey(_k('create')));
    await tester.pumpAndSettle(phoneCreationPoll);
    expect(find.byKey(_k('done')), findsOneWidget);
  });

  testWidgets('indietro si torna alla galleria con le parole, e la '
      'descrizione scritta resta', (tester) async {
    await _open(tester, _computer());
    await tester.enterText(find.byKey(_k('words')), 'un reel sul pane');
    await tester.pump();
    await tester.tap(find.byKey(_k('go')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_k('about')), 'Il pane, in tre passi');
    await tester.tap(findTooltip('Indietro'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(_k('words'))).controller!.text,
      'un reel sul pane',
    );
    await tester.tap(find.byKey(_k('go')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(_k('about'))).controller!.text,
      'Il pane, in tre passi',
    );
  });

  testWidgets('la prima volta il benvenuto, poi la galleria', (tester) async {
    final welcome = _Welcome(done: false);
    await _open(tester, _computer(), welcome: welcome);
    expect(find.text('Un\'AI che lavora sul tuo computer'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('phone.welcome.next')),
    );
    await tester.tap(find.byKey(const ValueKey('phone.welcome.next')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('phone.welcome.power.files')),
    );
    await tester.tap(find.byKey(const ValueKey('phone.welcome.power.files')));
    await tester.pump();
    expect(find.text('MP4'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('phone.welcome.create')),
    );
    await tester.tap(find.byKey(const ValueKey('phone.welcome.create')));
    await tester.pumpAndSettle();
    expect(welcome.done, isTrue);
    expect(find.byKey(_k('pick')), findsOneWidget);
  });

  testWidgets('un computer di prima: i suoi modelli, col nome e basta', (
    tester,
  ) async {
    final client = _computer(
      recipes: {
        'recipes': [
          {
            'id': 'creative.video',
            'label': 'Video',
            'blurb': '',
            'templates': [
              {'id': 'reel', 'label': 'Reel', 'blurb': '', 'format': '9:16'},
            ],
          },
        ],
      },
    );
    client.handlers['project.create'] = (_) async => {
      'path': _path,
      'name': 'progetto-nuovo',
    };
    await _open(tester, client);
    expect(find.byType(OutcomeCard), findsOneWidget);
    await _choose(tester, 'reel');
    expect(find.byKey(_k('about')), findsNothing);
    await tester.enterText(find.byKey(_k('name')), 'Video dicembre');
    await tester.pump();
    await tester.tap(find.byKey(_k('create')));
    await tester.pumpAndSettle();
    expect(find.byKey(_k('done')), findsOneWidget);
    expect(_created(client), {
      'name': 'Video dicembre',
      'recipe': 'creative.video',
      'template': 'reel',
    });
  });

  testWidgets('un computer che non crea dal telefono lo dice', (tester) async {
    final client = _computer();
    client.handlers.remove('project.recipes');
    await _open(tester, client);
    expect(
      find.textContaining('aggiorna BrainiacPlus sul computer'),
      findsOneWidget,
    );
  });

  group('la galleria', () {
    test('un computer di prima senza modelli: una voce per tipo', () {
      final gallery = PhoneGallery.fromJson({
        'recipes': [
          {'id': 'creative.brand', 'label': 'Identità', 'blurb': ''},
          {'id': 'creative.video', 'label': 'Video', 'blurb': ''},
          {'id': 'creative.sconosciuta', 'label': '?', 'blurb': ''},
        ],
      });
      expect(gallery.detailed, isFalse);
      expect(gallery.items, hasLength(2));
      expect(
        [for (final i in gallery.items) i.outcome.recipeId],
        ['creative.brand', 'creative.video'],
      );
      expect(gallery.items.last.legacy, {'recipe': 'creative.video'});
    });

    test('una voce che questo telefono non conosce si salta', () {
      final gallery = PhoneGallery.fromJson({
        'canRunAgent': false,
        'outcomes': [
          {'id': 'ologramma', 'runs': false},
          {'id': 'reel', 'runs': false},
          {'id': 'telegram-bot', 'runs': true},
        ],
      });
      expect(
        [for (final i in gallery.items) (i.outcome.id, i.locked)],
        [('reel', false), ('telegram-bot', true)],
      );
    });

    test('i limiti del telefono sono quelli del computer', () {
      expect(phoneProjectNameLimit, maxPhoneProjectName);
      expect(phoneProjectAboutLimit, maxPhoneProjectDescription);
    });

    test('ogni voce del computer si vede sul telefono, e torna indietro '
        'com\'era', () {
      final gallery = PhoneGallery.fromJson(
        phoneProjectRecipesJson(canRun: true),
      );
      expect(gallery.items, hasLength(projectOutcomes.length));
      for (final item in gallery.items) {
        final read = readPhoneProjectCreate(
          const PhoneIdea(
            description: 'Un pane',
          ).request(item, proposed: 'Pane'),
          canRun: true,
        );
        expect(read.outcome, item.outcome);
        expect(read.choices, item.outcome.defaults);
        expect(read.start, !item.outcome.creative);
      }
    });
  });

  group('la creazione raccontata', () {
    Future<List<PhoneCreation>> follow(_ConnectedClient client) =>
        createOnComputer(client, const {}).toList();

    test('il computer che sparisce si aspetta, poi si riprende', () async {
      final client = _computer();
      var asked = 0;
      final ok = client.handlers['project.creation']!;
      client.handlers['project.creation'] = (p) async {
        if (asked++ == 0) throw const PhoneApiException('offline', 'giù');
        return ok(p);
      };
      final seen = await follow(client);
      expect(seen.last, isA<PhoneCreationDone>());
      expect(
        seen.whereType<PhoneCreationRunning>().where((s) => s.waiting),
        hasLength(1),
      );
    });

    test('un computer ripartito nel frattempo: non si sa', () async {
      final client = _computer(
        steps: [
          {'phase': 'unknown'},
        ],
      );
      final seen = await follow(client);
      expect((seen.last as PhoneCreationFailed).reason, isNull);
    });

    test('un rifiuto porta il motivo del computer', () async {
      final client = _computer();
      client.handlers['project.create'] = (_) async =>
          throw const PhoneApiException('busy', 'Ne sta già creando uno.');
      final seen = await follow(client);
      expect(
        (seen.last as PhoneCreationFailed).reason,
        'Ne sta già creando uno.',
      );
    });
  });
}

/// Una sessione «aperta» su un indirizzo, come dopo un collegamento vero.
class _ConnectedClient extends FakeSessionClient {
  @override
  ({String host, int port})? get connectedAddress =>
      (host: '192.168.0.103', port: 9465);
}
