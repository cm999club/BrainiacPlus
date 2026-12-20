// La card «Dove lavoro?» come griglia: sezioni per tipo, tessere con
// avatar o logo, scelta col clic e coi tasti 1-9.
//
// PNG del prima e del dopo, su richiesta:
//   mkdir -p /abs/cartella && BROWSER_CARD_PNG=/abs/cartella \
//     flutter test test/features/ai_assistant/widgets/chat/interaction_option_grid_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_choice_card.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_card.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_option_grid.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/png_fonts.dart';

/// Profili di prova (nessun account vero): uno con l'immagine dell'account,
/// gli altri con le iniziali sul colore del profilo.
List<ChromeProfile> _profiles({String? picture}) => [
  ChromeProfile(
    flavor: ChromeFlavor.chrome,
    directory: 'Default',
    name: 'Mario',
    email: 'mario.rossi@gmail.com',
    accountName: 'Mario Rossi',
    picture: picture,
    color: 0xFF1A73E8,
  ),
  const ChromeProfile(
    flavor: ChromeFlavor.chrome,
    directory: 'Profile 1',
    name: 'studio.it',
    email: 'mario@studio.it',
    color: 0xFF0B8043,
  ),
  const ChromeProfile(
    flavor: ChromeFlavor.chrome,
    directory: 'Profile 3',
    name: 'Blog',
    email: 'blogdimario@gmail.com',
    color: 0xFFD93025,
  ),
];

InteractionRequest _request(List<ChromeProfile> profiles, {bool grid = true}) {
  final rows = browserChoiceOptions(
    profiles,
    everydayReady: true,
    webviewReady: true,
  );
  return InteractionRequest(
    id: 'browser-png',
    kind: InteractionKind.question,
    title: kBrowserChoiceQuestion,
    detail: 'Vale per questo progetto; la cambi dal pannello del browser.',
    questions: [
      InteractionQuestion(
        header: kBrowserChoiceHeader,
        question: kBrowserChoiceQuestion,
        options: [for (final r in rows) r.option],
        groups: grid ? browserChoiceGroups(rows) : const [],
        allowText: false,
      ),
    ],
  );
}

Future<(InteractionBroker, Future<InteractionAnswer?>)> _pump(
  WidgetTester tester,
  InteractionRequest request, {
  Key? frame,
}) async {
  final broker = InteractionBroker();
  final future = broker.request(request);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [interactionBrokerProvider.overrideWithValue(broker)],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.dark,
        home: Scaffold(
          backgroundColor: const Color(0xFF15122E),
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: RepaintBoundary(
                key: frame,
                child: ColoredBox(
                  color: const Color(0xFF15122E),
                  child: InteractionCard(request: request),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (broker, future);
}

void main() {
  group('griglia delle opzioni', () {
    setUp(() {});

    testWidgets('tre sezioni, una nota ciascuna, nomi corti', (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(tester, _request(_profiles()));

      expect(find.byType(InteractionOptionGrid), findsOneWidget);
      expect(find.text('FINESTRA DELL\'APP'), findsOneWidget);
      expect(find.text('IL TUO CHROME'), findsOneWidget);
      expect(find.text('CHROME DI BRAINIACPLUS'), findsOneWidget);
      // La nota del gruppo una volta sola, non su ogni riga.
      expect(find.textContaining('chrome://inspect'), findsOneWidget);
      // Le tessere: nomi corti, non le etichette lunghe.
      expect(find.text('Mario'), findsOneWidget);
      expect(find.text('Mario Rossi'), findsOneWidget);
      expect(find.text('Nuovo profilo'), findsOneWidget);
      expect(find.textContaining('(Chrome, Default)'), findsNothing);
      // Le iniziali dove non c'è l'immagine.
      expect(find.text('B'), findsWidgets);
    });

    testWidgets('un clic sceglie e la risposta è l\'etichetta lunga', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final request = _request(_profiles());
      final (_, future) = await _pump(tester, request);
      final q = request.questions.single;

      await tester.tap(find.byKey(ValueKey('ask.option.${q.question}.2')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ask.send')));
      await tester.pump();

      final answer = await future;
      expect(answer!.choices[q.question], [q.options[2].label]);
      expect(q.options[2].label, startsWith('Il tuo Chrome: studio.it'));
    });

    testWidgets('il tasto 7 sceglie la settima tessera', (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final request = _request(_profiles());
      final (_, future) = await _pump(tester, request);
      final q = request.questions.single;

      await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ask.send')));
      await tester.pump();

      expect((await future)!.choices[q.question], [q.options[6].label]);
    });

    testWidgets('stretta: una colonna, niente overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(tester, _request(_profiles()));
      expect(tester.takeException(), isNull);
    });

    test('initialsOf', () {
      expect(initialsOf('Mario'), 'M');
      expect(initialsOf('Mario Rossi'), 'MR');
      expect(initialsOf('studio.it'), 'S');
      expect(initialsOf(''), '?');
    });
  });

  final pngDir = Platform.environment['BROWSER_CARD_PNG'];
  group('PNG', () {
    setUpAll(loadPngFonts);

    for (final grid in [false, true]) {
      testWidgets(grid ? 'dopo' : 'prima', (tester) async {
        tester.view.physicalSize = const Size(1840, 1500);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        String? picture;
        await tester.runAsync(() async {
          picture = await _fakeAvatar(Directory(pngDir!));
        });
        const frame = ValueKey('frame');
        await _pump(
          tester,
          _request(_profiles(picture: picture), grid: grid),
          frame: frame,
        );
        // Le immagini (file, memoria, asset) si decodificano fuori dal
        // tempo finto del test.
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)),
          );
          await tester.pump();
        }
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(frame),
          );
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$pngDir/browser-card-${grid ? 'dopo' : 'prima'}.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      });
    }
  }, skip: pngDir == null ? 'BROWSER_CARD_PNG=<cartella> per i PNG' : null);
}

/// Un avatar finto (un volto stilizzato), al posto di una foto vera.
Future<String> _fakeAvatar(Directory dir) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const s = 96.0;
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, s, s),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(s, s), [
        const Color(0xFF4F8EF7),
        const Color(0xFF9B5CF6),
      ]),
  );
  final skin = Paint()..color = const Color(0xFFF2C9A0);
  canvas.drawCircle(const Offset(s / 2, s * 0.4), s * 0.2, skin);
  canvas.drawOval(
    Rect.fromCenter(
      center: const Offset(s / 2, s * 0.95),
      width: s * 0.75,
      height: s * 0.6,
    ),
    skin,
  );
  final image = await recorder.endRecording().toImage(s.toInt(), s.toInt());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File('${dir.path}/avatar-finto.png')
    ..writeAsBytesSync(bytes!.buffer.asUint8List());
  return file.path;
}
