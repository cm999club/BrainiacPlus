// NotebookLM nelle «Fonti del progetto», disegnato in PNG, uno stato per
// volta.
//
//   mkdir -p /abs/cartella && SOURCES_PNG=/abs/cartella \
//     flutter test test/features/ai_assistant/project_sources_png_test.dart
//
// Senza SOURCES_PNG il gruppo si salta. I dati sono inventati.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_sources_panel.dart';
import 'package:brainiac_plus/features/connections/google/google_providers.dart';
import 'package:brainiac_plus/features/connections/google/google_services_section.dart';
import 'package:brainiac_plus/features/settings/providers/mcp_login_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/research_section.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_notebook.dart';
import '../../support/png_fonts.dart';
import '../../support/precache_images.dart';

class _Logins implements McpLogins {
  _Logins(this.signedIn);

  bool signedIn;

  @override
  bool isLoggedIn(String url) => signedIn && url.contains('notebook');

  @override
  Future<void> login(String url) async => signedIn = true;

  @override
  void logout(String url) => signedIn = false;
}

const _answer =
    'Il cantiere apre a marzo e chiude entro giugno. La strada resta aperta '
    'ai residenti, con un senso unico nelle ore di punta.';

void main() {
  final out = Platform.environment['SOURCES_PNG'];

  group('sources PNG', skip: out == null, () {
    setUpAll(loadPngFonts);
    late Directory home;
    late Directory dir;
    late FakeNotebook google;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      home = Directory.systemTemp.createTempSync('sourcespng');
      dir = Directory('${home.path}/Piazza nuova')..createSync();
      google = FakeNotebook()
        ..notebooks.addAll({
          'nb-a': 'Piazza nuova',
          'nb-b': 'Appunti di cucina',
          'nb-c': 'Guida al trasloco',
        })
        ..answer = {
          'answer': _answer,
          'groundingMetadata': {
            'groundingChunks': [
              for (final (i, name, url) in [
                (1, 'Programma dei lavori.pdf', null),
                (2, 'Avviso alla cittadinanza', 'https://comune.example.org/a'),
              ])
                {
                  'sourceReference': {
                    'source': 'notebooks/nb-a/sources/s$i',
                    'displayName': name,
                    'originalUrl': ?url,
                  },
                },
            ],
            'groundingSupports': [
              {
                'segment': {'endIndex': 46},
                'groundingChunkIndices': [0],
              },
              {
                'segment': {'endIndex': utf8.encode(_answer).length - 1},
                'groundingChunkIndices': [0, 1],
              },
            ],
          },
        };
      const ProjectSourcesService().addAll(
        dir.path,
        const [
          SourceDraft(
            url: 'https://comune.example.org/a',
            title: 'Avviso alla cittadinanza',
            provider: 'searxng',
            excerpt: 'Date, deviazioni e orari del cantiere.',
          ),
          SourceDraft(
            url: 'https://giornale.example.org/piazza',
            title: 'La piazza cambia volto',
            provider: 'manual',
          ),
          SourceDraft(
            url: 'http://localhost:3000/',
            title: 'Bozza della pagina',
            provider: 'manual',
          ),
        ],
        usedBy: 'p1',
        now: DateTime(2026, 12, 28),
      );
    });
    tearDown(() => home.deleteSync(recursive: true));

    void link() => const ProjectResearchLinkService().save(
      dir.path,
      const ResearchLink(notebookId: 'nb-a', notebookTitle: 'Piazza nuova'),
    );

    Future<void> shoot(
      WidgetTester t,
      String name, {
      Widget? child,
      bool hasClient = true,
      bool signedIn = true,
      bool light = false,
      Size size = const Size(520, 620),
      Future<void> Function()? then,
    }) async {
      t.view.physicalSize = size * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      if (hasClient) {
        GoogleStore(dir.path).clientFile
          ..createSync(recursive: true)
          ..writeAsStringSync(
            jsonEncode({
              'installed': {
                'client_id': '1-a.apps.googleusercontent.com',
                'client_secret': 'GOCSPX-test-0000',
              },
            }),
          );
      }
      final logins = _Logins(signedIn);
      final key = GlobalKey();
      await t.pumpWidget(
        RepaintBoundary(
          key: key,
          child: ProviderScope(
            overrides: [
              notebookLmClientProvider.overrideWithValue(
                NotebookLmClient(
                  open: google.client,
                  token: () async =>
                      logins.signedIn ? FakeNotebook.token : null,
                  pause: (_) async {},
                ),
              ),
              mcpLoginsProvider.overrideWithValue(logins),
              mcpConnectionProvider.overrideWith((ref) async => McpRegistry()),
              googleHomeProvider.overrideWithValue(dir.path),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: light ? AppTheme.lightTheme : AppTheme.darkTheme,
              home: Scaffold(
                backgroundColor: light ? null : Neon.deep,
                body: Padding(
                  padding: const EdgeInsets.all(20),
                  child: child ?? ProjectSourcesPanel(projectPath: dir.path),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      if (then != null) await then();
      await t.pumpAndSettle();
      await precacheShownImages(t);
      expect(t.takeException(), isNull);
      await t.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final shot = await box.toImage(pixelRatio: 2);
        final bytes = await shot.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        shot.dispose();
      });
      await t.pumpWidget(const SizedBox());
    }

    Future<void> tap(WidgetTester t, String key) async {
      await t.ensureVisible(find.byKey(Key(key)));
      await t.tap(find.byKey(Key(key)));
      await t.pumpAndSettle();
    }

    testWidgets('1 not linked', (t) => shoot(t, '1-da-collegare'));

    testWidgets(
      '2 no Google client',
      (t) => shoot(
        t,
        '2-manca-google',
        hasClient: false,
        signedIn: false,
        then: () => tap(t, 'nlm-link'),
      ),
    );

    testWidgets(
      '3 sign in',
      (t) =>
          shoot(t, '3-accedi', signedIn: false, then: () => tap(t, 'nlm-link')),
    );

    testWidgets(
      '4 choose',
      (t) => shoot(
        t,
        '4-scegli-notebook',
        then: () async {
          await tap(t, 'nlm-link');
          await tap(t, 'nlm-notebook-nb-a');
        },
      ),
    );

    testWidgets('5 linked', (t) async {
      link();
      await shoot(t, '5-collegato');
    });

    for (final light in [false, true]) {
      testWidgets('5 sent, light: $light', (t) async {
        link();
        await shoot(
          t,
          '5-fonti-inviate${light ? '-chiaro' : ''}',
          light: light,
          then: () => tap(t, 'nlm-send'),
        );
      });
    }

    testWidgets('6 an answer', (t) async {
      link();
      await shoot(
        t,
        '6-chiedi',
        then: () async {
          await tap(t, 'nlm-ask');
          await t.enterText(
            find.byKey(const Key('nlm-question')),
            'Quando apre il cantiere?',
          );
          await t.testTextInput.receiveAction(TextInputAction.send);
          await t.pumpAndSettle();
          FocusManager.instance.primaryFocus?.unfocus();
        },
      );
    });

    testWidgets('7 the access expired', (t) async {
      link();
      google.refuse(401, FakeNotebook.error(401, 'UNAUTHENTICATED', 'x'));
      await shoot(t, '7-accesso-scaduto', then: () => tap(t, 'nlm-send'));
    });

    for (final signedIn in [false, true]) {
      testWidgets('8 settings, signed in: $signedIn', (t) async {
        await shoot(
          t,
          signedIn ? '9-impostazioni' : '8-impostazioni-da-collegare',
          signedIn: signedIn,
          size: const Size(760, 900),
          child: const SingleChildScrollView(child: ResearchSection()),
          then: () async {
            final check = find.byKey(const Key('research-nlm-check'));
            if (check.evaluate().isNotEmpty) {
              await tap(t, 'research-nlm-check');
            }
          },
        );
      });
    }

    testWidgets(
      '10 the Google page',
      (t) => shoot(
        t,
        '10-pagina-google',
        size: const Size(760, 560),
        child: const SingleChildScrollView(
          child: GoogleServicesSection(hasClient: true),
        ),
      ),
    );
  });
}
