// La card «Tocca a te» e la pagina del browser sul telefono in PNG.
//
//   mkdir -p /abs/cartella && HANDOFF_PNG=/abs/cartella \
//     [HANDOFF_PAGE=/abs/pagina.jpg] \
//     flutter test test/features/ai_assistant/browser_handoff_png_test.dart
//
// HANDOFF_PAGE è la foto (1280×720) che il telefono mostra come pagina del
// computer. Senza HANDOFF_PNG il gruppo si salta. I dati sono inventati.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_card.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/png_fonts.dart';
import '../phone/projects/phone_session_fakes.dart';

const _title = 'Tocca a te su negozio.example: accedi al tuo account';

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

InteractionRequest _request({bool windowless = false}) => InteractionRequest(
  id: 'h1',
  kind: InteractionKind.question,
  title: _title,
  questions: const [
    InteractionQuestion(
      header: 'Tocca a te',
      question: _title,
      options: [
        InteractionOption(label: kHandoffReturn),
        InteractionOption(label: kHandoffDecline),
      ],
    ),
  ],
  handoff: InteractionHandoff(
    site: 'negozio.example',
    remote: true,
    windowless: windowless,
  ),
);

void main() {
  final dir = Platform.environment['HANDOFF_PNG'];

  group('handoff PNG', skip: dir == null, () {
    setUpAll(loadPngFonts);

    Future<void> save(WidgetTester tester, GlobalKey key, String name) async {
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      });
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    void size(WidgetTester tester, Size logical) {
      tester.view.physicalSize = logical * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
    }

    testWidgets('computer', (tester) async {
      size(tester, const Size(760, 500));
      for (final (name, windowless, take) in [
        ('pc-1-tocca-a-te', false, false),
        ('pc-2-controllo-preso', false, true),
        ('pc-3-senza-finestra', true, false),
      ]) {
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: ProviderScope(
              key: UniqueKey(),
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: AppTheme.darkTheme,
                home: Scaffold(
                  backgroundColor: Neon.deep,
                  body: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: InteractionCard(
                        request: _request(windowless: windowless),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await settle(tester);
        if (take) {
          await tester.tap(find.byKey(const ValueKey('handoff.take')));
          await settle(tester);
        }
        await save(tester, key, name);
      }
    });

    testWidgets('telefono', (tester) async {
      size(tester, const Size(390, 844));
      final page = Platform.environment['HANDOFF_PAGE'];
      final jpeg = page == null
          ? 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
                'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='
          : base64Encode(File(page).readAsBytesSync());
      final client = FakeSessionClient();
      client.handlers['chat.read'] = (_) async => {
        'messages': <Object?>[],
        'more': false,
      };
      client.handlers['focus.get'] = (_) async => {
        'project': '/work/negozio',
        'sessionId': 'b',
        'busy': true,
        'readsWhileWorking': true,
      };
      client.handlers['interactions.list'] = (_) async => {
        'interactions': [
          {
            ..._request().toJson(),
            'project': '/work/negozio',
            'sessionId': 'b',
          },
        ],
        'canAnswer': true,
      };
      Map<String, Object?> view(String? field) => {
        'jpeg': jpeg,
        'width': 1280,
        'height': 720,
        'site': 'negozio.example',
        'secure': true,
        'field': field,
      };
      client.handlers['browser.view'] = (_) async => view(null);
      client.handlers['browser.input'] = (_) async => view('password');
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: ProviderScope(
            overrides: [
              phoneSessionClientProvider.overrideWithValue(client),
              phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              // Il titolo in testata non nomina un font: qui sarebbe a riquadri.
              theme: AppTheme.darkTheme.copyWith(
                appBarTheme: const AppBarTheme(
                  titleTextStyle: TextStyle(fontFamily: 'Inter'),
                ),
              ),
              home: Consumer(
                builder: (context, ref, _) {
                  unawaited(ref.read(phoneLinkProvider.notifier).refresh());
                  return const PhoneChatView(
                    project: '/work/negozio',
                    projectName: 'Negozio di prova',
                    sessionId: 'b',
                    title: 'Il mio ordine',
                    follow: false,
                  );
                },
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await save(tester, key, 'telefono-1-chat');
      await tester.tap(find.byKey(const ValueKey('phone.ho.h1.take')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('phone.browser.page')));
      await settle(tester);
      await save(tester, key, 'telefono-2-pagina');
    });
  });
}
