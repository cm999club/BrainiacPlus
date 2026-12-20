import 'dart:io';

import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_upload_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chats_list.dart';
import 'package:brainiac_plus/features/phone/projects/phone_projects_tab.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:brainiac_plus/features/phone/projects/phone_uploads.dart';
import 'package:brainiac_plus/features/phone/projects/phone_welcome_screen.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/find_tooltip.dart';
import 'phone_session_fakes.dart';

/// Dal telefono: «Nuovo» crea un progetto creativo sul computer, e da lì
/// «Invia file al progetto» manda i file scelti.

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

/// Il computer nuovo: per il video dice modelli e app.
Map<String, Object?> _detailedRecipes() => {
  'recipes': [
    {
      'id': 'creative.video',
      'label': 'Video',
      'blurb': 'Montaggio.',
      'templates': [
        {'id': 'reel', 'label': 'Reel social', 'blurb': '', 'format': '9:16'},
        {'id': 'spot', 'label': 'Spot', 'blurb': '', 'format': '16:9'},
      ],
      'apps': [
        {'id': 'filmcraft', 'name': 'FilmCraft', 'label': '', 'on': true},
        {'id': 'soundcraft', 'name': 'SoundCraft', 'label': '', 'on': true},
      ],
    },
  ],
};

Future<_ConnectedClient> _pumpTab(
  WidgetTester tester, {
  required Map<String, Object?> recipes,
  PhoneWelcomeStore? welcome,
  PhoneUploadClient? uploads,
  List<({String path, String name, int size})> picked = const [],
}) async {
  tester.view.physicalSize = const Size(1080, 2412);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final client = _ConnectedClient();
  final projects = <Map<String, Object?>>[];
  client.handlers['projects.list'] = (_) async => {'projects': projects};
  client.handlers['project.recipes'] = (_) async => recipes;
  client.handlers['project.create'] = (p) async {
    projects.add({
      'path': '/home/u/BrainiacProjects/video-dicembre',
      'name': 'video-dicembre',
      'kind': 'generic',
    });
    return {
      'path': '/home/u/BrainiacProjects/video-dicembre',
      'name': 'video-dicembre',
    };
  };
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
  return client;
}

void main() {
  testWidgets('dal modello: il brief del reel, e le app scelte', (
    tester,
  ) async {
    final client = await _pumpTab(tester, recipes: _detailedRecipes());
    await tester.tap(find.byKey(const ValueKey('phone.projects.new')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('phone.newProject.name')),
      'Video dicembre',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('phone.newProject.next')));
    await tester.pumpAndSettle();

    // Il primo modello parte scelto; si passa allo spot e si spegne l'audio.
    await tester.tap(
      find.byKey(const ValueKey('phone.newProject.template.spot')),
    );
    await tester.pump();
    await tester.ensureVisible(
      find.byKey(const ValueKey('phone.newProject.app.soundcraft')),
    );
    await tester.tap(
      find.byKey(const ValueKey('phone.newProject.app.soundcraft')),
    );
    await tester.pump();
    expect(find.text('assets/filmcraft/'), findsOneWidget);
    expect(find.text('assets/soundcraft/'), findsNothing);
    await tester.ensureVisible(
      find.byKey(const ValueKey('phone.newProject.create')),
    );
    await tester.tap(find.byKey(const ValueKey('phone.newProject.create')));
    await tester.pumpAndSettle();

    final create = client.calls.lastWhere((c) => c.$1 == 'project.create');
    expect(create.$2, {
      'name': 'Video dicembre',
      'recipe': 'creative.video',
      'template': 'spot',
      'apps': ['filmcraft'],
    });
    expect(find.byKey(const ValueKey('phone.newProject.done')), findsOneWidget);
  });

  testWidgets('«Fatto» porta dentro il progetto appena creato', (tester) async {
    final client = await _pumpTab(tester, recipes: _detailedRecipes());
    client.handlers['chats.list'] = (_) async => {
      'activeId': null,
      'sessions': <Object?>[],
    };
    await tester.tap(find.byKey(const ValueKey('phone.projects.new')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('phone.newProject.name')),
      'Video dicembre',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('phone.newProject.next')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('phone.newProject.app.soundcraft')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('phone.newProject.create')),
    );
    await tester.tap(find.byKey(const ValueKey('phone.newProject.create')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('phone.newProject.sendFiles')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fatto', skipOffstage: false).first);
    await tester.pumpAndSettle();

    // Le chat del progetto nuovo: il passo dopo è la prima chat.
    expect(find.byType(PhoneChatsList), findsOneWidget);
    final list = tester.widget<PhoneChatsList>(find.byType(PhoneChatsList));
    expect(list.project, '/home/u/BrainiacProjects/video-dicembre');
    expect(list.projectName, 'video-dicembre');
  });

  testWidgets('«Da zero» non manda un modello; indietro torna al tipo', (
    tester,
  ) async {
    final client = await _pumpTab(tester, recipes: _detailedRecipes());
    await tester.tap(find.byKey(const ValueKey('phone.projects.new')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('phone.newProject.name')),
      'Prova',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('phone.newProject.next')));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Indietro'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.newProject.name')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.newProject.next')));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('phone.newProject.template.none')),
      find.byKey(const ValueKey('phone.newProject.template.reel')),
      const Offset(-200, 0),
    );
    await tester.tap(
      find.byKey(const ValueKey('phone.newProject.template.none')),
    );
    await tester.pump();
    await tester.ensureVisible(
      find.byKey(const ValueKey('phone.newProject.create')),
    );
    await tester.tap(find.byKey(const ValueKey('phone.newProject.create')));
    await tester.pumpAndSettle();
    final create = client.calls.lastWhere((c) => c.$1 == 'project.create');
    expect(create.$2, {
      'name': 'Prova',
      'recipe': 'creative.video',
      'apps': ['filmcraft', 'soundcraft'],
    });
  });

  testWidgets('i tipi che si creano dal computer si vedono e non si '
      'scelgono', (tester) async {
    await _pumpTab(tester, recipes: _detailedRecipes());
    await tester.tap(find.byKey(const ValueKey('phone.projects.new')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('phone.newProject.name')),
      'App',
    );
    await tester.tap(find.byKey(const ValueKey('phone.newProject.family.app')));
    await tester.pumpAndSettle();
    expect(find.text('App mobile'), findsOneWidget);
    final next = tester.widget<NeonButton>(
      find.byKey(const ValueKey('phone.newProject.next')),
    );
    expect(next.onPressed, isNull);
  });

  testWidgets('la prima volta il benvenuto, poi il nuovo progetto', (
    tester,
  ) async {
    final welcome = _Welcome(done: false);
    await _pumpTab(tester, recipes: _detailedRecipes(), welcome: welcome);
    await tester.tap(find.byKey(const ValueKey('phone.projects.new')));
    await tester.pumpAndSettle();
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
    expect(find.byKey(const ValueKey('phone.newProject.name')), findsOneWidget);
  });

  testWidgets('«Nuovo» crea un progetto video, e i file scelti partono per '
      'la sua inbox', (tester) async {
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final client = _ConnectedClient();
    final projects = <Map<String, Object?>>[];
    client.handlers['projects.list'] = (_) async => {'projects': projects};
    client.handlers['project.recipes'] = (_) async => {
      'recipes': [
        {'id': 'creative.brand', 'label': 'Identità visiva', 'blurb': ''},
        {'id': 'creative.video', 'label': 'Video', 'blurb': 'Montaggio.'},
      ],
    };
    client.handlers['project.create'] = (p) async {
      projects.add({
        'path': '/home/u/BrainiacProjects/video-dicembre',
        'name': 'video-dicembre',
        'kind': 'generic',
      });
      return {
        'path': '/home/u/BrainiacProjects/video-dicembre',
        'name': 'video-dicembre',
      };
    };
    final uploads = _FakeUploads();
    final dir = Directory.systemTemp.createTempSync('phone_pick_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final video = File('${dir.path}/VID_1.mp4')..writeAsBytesSync([1, 2, 3]);
    final picked = [(path: video.path, name: 'VID_1.mp4', size: 3)];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
          phoneUploadClientProvider.overrideWithValue(uploads),
          phoneFilePickerProvider.overrideWithValue(() async => picked),
          phoneWelcomeStoreProvider.overrideWithValue(_Welcome()),
        ],
        child: MaterialApp(
          home: Scaffold(body: PhoneProjectsTab(onOpenVoice: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('phone.projects.new')));
    await tester.pumpAndSettle();
    // Video è scelto di partenza; un computer che non dice i modelli crea
    // subito.
    await tester.enterText(
      find.byKey(const ValueKey('phone.newProject.name')),
      'Video dicembre',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('phone.newProject.next')));
    await tester.pumpAndSettle();

    final create = client.calls.lastWhere((c) => c.$1 == 'project.create');
    expect(create.$2, {'name': 'Video dicembre', 'recipe': 'creative.video'});
    expect(find.byKey(const ValueKey('phone.newProject.done')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('phone.newProject.sendFiles')));
    await tester.pumpAndSettle();
    expect(uploads.sent, [
      ('/home/u/BrainiacProjects/video-dicembre', 'VID_1.mp4', 3),
    ]);
    expect(find.text('VID_1.mp4'), findsOneWidget);
    expect(
      find.text('Arrivato in video-dicembre: inbox/VID_1.mp4'),
      findsOneWidget,
    );
  });
}

/// Una sessione «aperta» su un indirizzo, come dopo un collegamento vero.
class _ConnectedClient extends FakeSessionClient {
  @override
  ({String host, int port})? get connectedAddress =>
      (host: '192.168.0.103', port: 9465);
}
