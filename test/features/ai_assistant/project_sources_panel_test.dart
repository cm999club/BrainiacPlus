import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_oauth.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_notebook_section.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_sources_panel.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/connections/google/google_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/mcp_login_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_notebook.dart';

/// The sign-in, with no browser: done or refused at once.
class _Logins implements McpLogins {
  final urls = <String>{};
  bool refuse = false;

  @override
  bool isLoggedIn(String url) => urls.contains(url);

  @override
  Future<void> login(String url) async {
    if (refuse) throw const McpOAuthFailure('Accesso rifiutato');
    urls.add(url);
  }

  @override
  void logout(String url) => urls.remove(url);
}

void main() {
  late Directory dir;
  const svc = ProjectSourcesService();
  setUp(() => dir = Directory.systemTemp.createTempSync('sourcespanel'));
  tearDown(() => dir.deleteSync(recursive: true));

  void seed() {
    svc.addAll(
      dir.path,
      [
        const SourceDraft(
          url: 'https://a.dev/guide',
          title: 'Alpha guide',
          provider: 'searxng',
          excerpt: 'About alpha',
        ),
        const SourceDraft(
          url: 'https://b.dev/post',
          title: 'Beta post',
          provider: 'ddg',
        ),
      ],
      usedBy: 'p1',
      now: DateTime(2026, 10, 13),
    );
  }

  Widget host({
    Future<String> Function(String url)? fetchTitle,
    Future<bool> Function(Uri url)? openUrl,
  }) => ProviderScope(
    child: MaterialApp(
      home: Scaffold(
        body: ProjectSourcesPanel(
          projectPath: dir.path,
          fetchTitle: fetchTitle ?? (_) async => 'Fetched title',
          openUrl: openUrl,
        ),
      ),
    ),
  );

  List<dynamic> stored() =>
      jsonDecode(svc.file(dir.path).readAsStringSync()) as List<dynamic>;

  testWidgets('lists the sources with host, provider and date', (t) async {
    seed();
    await t.pumpWidget(host());

    expect(find.text('Alpha guide'), findsOneWidget);
    expect(find.text('Beta post'), findsOneWidget);
    expect(find.text('a.dev · searxng · 13/10'), findsOneWidget);
    expect(find.text('b.dev · ddg · 13/10'), findsOneWidget);
    expect(find.text('About alpha'), findsOneWidget);
    expect(find.text('2'), findsOneWidget, reason: 'count badge');
  });

  testWidgets('an empty project says so', (t) async {
    await t.pumpWidget(host());
    expect(find.text('Nessuna fonte ancora.'), findsOneWidget);
  });

  testWidgets('delete removes the row and the entry', (t) async {
    seed();
    await t.pumpWidget(host());

    final ids = svc.list(dir.path).map((s) => s.id).toList();
    await t.tap(find.byKey(Key('source-delete-${ids.first}')));
    await t.pump();

    expect(find.text('Alpha guide'), findsNothing);
    expect(find.text('Beta post'), findsOneWidget);
    expect(svc.list(dir.path).map((s) => s.id), [ids.last]);
  });

  testWidgets('Aggiungi URL fetches the title and stores a manual source', (
    t,
  ) async {
    t.view.physicalSize = const Size(1000, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    seed();
    await t.pumpWidget(host());

    await t.enterText(
      find.byKey(const Key('sources-add-field')),
      'https://n.dev',
    );
    await t.tap(find.byKey(const Key('sources-add-confirm')));
    await t.pumpAndSettle();

    expect(find.text('Fetched title'), findsOneWidget);
    final last = stored().last as Map<String, dynamic>;
    expect(last['url'], 'https://n.dev');
    expect(last['title'], 'Fetched title');
    expect(last['provider'], 'manual');
  });

  testWidgets('only http(s) urls are accepted', (t) async {
    await t.pumpWidget(host());

    for (final bad in [
      'not a url',
      'ftp://x.dev/file',
      'https://',
      'file:///etc/passwd',
    ]) {
      await t.enterText(find.byKey(const Key('sources-add-field')), bad);
      await t.tap(find.byKey(const Key('sources-add-confirm')));
      await t.pump();
      expect(
        find.text('Inserisci un indirizzo http:// o https://'),
        findsOneWidget,
        reason: bad,
      );
    }
    expect(find.byKey(const Key('sources-add-field')), findsOneWidget);
    expect(svc.list(dir.path), isEmpty);
  });

  testWidgets('a failing title fetch falls back to the host', (t) async {
    await t.pumpWidget(
      host(fetchTitle: (_) async => throw const HttpException('HTTP 404')),
    );

    await t.enterText(
      find.byKey(const Key('sources-add-field')),
      'https://down.dev/page',
    );
    await t.tap(find.byKey(const Key('sources-add-confirm')));
    await t.pumpAndSettle();

    expect(find.text('down.dev'), findsOneWidget);
    expect(svc.list(dir.path).single.title, 'down.dev');
  });

  testWidgets('a pasted list adds every address once, without the words '
      'around them', (t) async {
    await t.pumpWidget(host(fetchTitle: (url) async => 'T $url'));
    await t.enterText(
      find.byKey(const Key('sources-add-field')),
      'Guarda https://a.dev/uno, poi (https://b.dev/due). E https://a.dev/uno',
    );
    await t.tap(find.byKey(const Key('sources-add-confirm')));
    await t.pumpAndSettle();
    expect(svc.list(dir.path).map((s) => s.url), [
      'https://a.dev/uno',
      'https://b.dev/due',
    ]);
  });

  testWidgets('a source taken away comes back where it was', (t) async {
    seed();
    final before = stored();
    await t.pumpWidget(host());
    final id = svc.list(dir.path).first.id;
    await t.tap(find.byKey(Key('source-delete-$id')));
    await t.pump();
    expect(svc.list(dir.path), hasLength(1));
    await t.tap(find.text('Ripristina'));
    await t.pump();
    expect(stored(), before);
    expect(find.text('Alpha guide'), findsOneWidget);
  });

  const failureText = 'Non riesco ad aprire il link';

  testWidgets('open launches the url and says nothing when it works', (
    t,
  ) async {
    seed();
    final opened = <Uri>[];
    await t.pumpWidget(
      host(
        openUrl: (u) async {
          opened.add(u);
          return true;
        },
      ),
    );

    final id = svc.list(dir.path).first.id;
    await t.tap(find.byKey(Key('source-open-$id')));
    await t.pump();

    expect(opened, [Uri.parse('https://a.dev/guide')]);
    expect(find.text(failureText), findsNothing);
  });

  testWidgets('open refuses anything but http(s) and says so', (t) async {
    svc.addAll(dir.path, [
      const SourceDraft(
        url: 'file:///etc/passwd',
        title: 'Local file',
        provider: 'ddg',
      ),
    ]);
    var launched = false;
    await t.pumpWidget(
      host(
        openUrl: (_) async {
          launched = true;
          return true;
        },
      ),
    );

    final id = svc.list(dir.path).single.id;
    await t.tap(find.byKey(Key('source-open-$id')));
    await t.pump();

    expect(launched, isFalse);
    expect(find.text(failureText), findsOneWidget);
  });

  testWidgets('open says so when the launcher returns false', (t) async {
    seed();
    await t.pumpWidget(host(openUrl: (_) async => false));

    final id = svc.list(dir.path).first.id;
    await t.tap(find.byKey(Key('source-open-$id')));
    await t.pump();

    expect(find.text(failureText), findsOneWidget);
  });

  testWidgets('open says so when the launcher throws', (t) async {
    seed();
    await t.pumpWidget(
      host(openUrl: (_) async => throw StateError('no browser')),
    );

    final id = svc.list(dir.path).first.id;
    await t.tap(find.byKey(Key('source-open-$id')));
    await t.pump();

    expect(find.text(failureText), findsOneWidget);
  });

  testWidgets('a url added while the panel closes is still saved', (t) async {
    final fetch = Completer<String>();
    await t.pumpWidget(host(fetchTitle: (_) => fetch.future));

    await t.enterText(
      find.byKey(const Key('sources-add-field')),
      'https://late.dev',
    );
    await t.tap(find.byKey(const Key('sources-add-confirm')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400)); // fetch pending

    // The panel goes away while the title is still being fetched.
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    fetch.complete('Late title');
    await t.pump();

    final saved = svc.list(dir.path).single;
    expect(saved.url, 'https://late.dev');
    expect(saved.title, 'Late title');
    expect(saved.provider, 'manual');
  });

  group('NotebookLM', () {
    const links = ProjectResearchLinkService();
    const url = 'https://notebook.googleapis.com/mcp';
    late FakeNotebook google;
    late _Logins logins;
    late Directory home;
    late ProviderContainer app;
    late List<String> picked;
    final opened = <Uri>[];
    var changes = 0;

    setUp(() {
      changes = 0;
      SharedPreferences.setMockInitialValues({});
      google = FakeNotebook()
        ..notebooks.addAll({
          'nb-a': 'Biblioteca Flutter',
          'nb-b': 'Appunti Go',
        });
      logins = _Logins()..urls.add(url);
      home = Directory.systemTemp.createTempSync('sourceshome');
      picked = [];
      opened.clear();
    });
    tearDown(() => home.deleteSync(recursive: true));

    Future<void> open(WidgetTester t, {bool hasClient = true}) async {
      t.view.physicalSize = const Size(1000, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      if (hasClient) {
        GoogleStore(home.path).clientFile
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
      app = ProviderContainer(
        overrides: [
          notebookLmClientProvider.overrideWithValue(
            NotebookLmClient(
              open: google.client,
              token: () async =>
                  logins.isLoggedIn(url) ? FakeNotebook.token : null,
              pause: (_) async {},
            ),
          ),
          mcpLoginsProvider.overrideWithValue(logins),
          googleHomeProvider.overrideWithValue(home.path),
          notebookPickFilesProvider.overrideWithValue((_) async => picked),
          githubOpenUrlProvider.overrideWithValue((u) async {
            opened.add(u);
            return true;
          }),
        ],
      );
      addTearDown(app.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 480,
                  child: ProjectSourcesPanel(
                    projectPath: dir.path,
                    onChanged: () => changes++,
                    fetchTitle: (_) async => 'Fetched title',
                    openUrl: (u) async {
                      opened.add(u);
                      return true;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    String folderTitle() => 'BrainiacPlus · ${p.basename(dir.path)}';

    Future<void> tap(WidgetTester t, String key) async {
      await t.ensureVisible(find.byKey(Key(key)));
      await t.tap(find.byKey(Key(key)));
      await t.pumpAndSettle();
    }

    testWidgets('a project that is not linked offers the link, and asks '
        'nothing until the person does', (t) async {
      await open(t);

      expect(find.byKey(const Key('nlm-link')), findsOneWidget);
      expect(find.byKey(const Key('nlm-send')), findsNothing);
      expect(google.calls, isEmpty);
    });

    testWidgets('linking and unlinking say so on the panel and to the page', (
      t,
    ) async {
      await open(t);
      expect(find.byKey(const Key('nlm-linked')), findsNothing);
      await tap(t, 'nlm-link');
      await tap(t, 'nlm-notebook-nb-a');
      await tap(t, 'nlm-link-confirm');
      expect(find.byKey(const Key('nlm-linked')), findsOneWidget);
      expect(changes, 1);
      await tap(t, 'nlm-unlink');
      expect(find.byKey(const Key('nlm-linked')), findsNothing);
      expect(changes, 2);
    });

    group('the link', () {
      testWidgets('no Google client yet: it leads to Connections', (t) async {
        logins.urls.clear();
        await open(t, hasClient: false);
        await tap(t, 'nlm-link');

        expect(find.byKey(const Key('nlm-open-google')), findsOneWidget);
        expect(find.byKey(const Key('nlm-sign-in')), findsNothing);
        expect(find.byKey(const Key('nlm-link-confirm')), findsNothing);
      });

      testWidgets('not signed in: the API, the sign-in, then the notebooks; '
          'the chat gets the server too, not trusted', (t) async {
        logins.urls.clear();
        await open(t);
        await tap(t, 'nlm-link');
        expect(google.calls, isEmpty);

        await tap(t, 'nlm-api');
        expect(
          opened.single.queryParameters['apiid'],
          'notebook.googleapis.com',
        );
        await tap(t, 'nlm-sign-in');

        expect(find.text('Biblioteca Flutter'), findsOneWidget);
        final server = app.read(extendedSettingsProvider).mcpServers.single;
        expect(server.url, url);
        expect(server.trusted, isFalse);
      });

      testWidgets('a refused sign-in says why and stays there', (t) async {
        logins
          ..urls.clear()
          ..refuse = true;
        await open(t);
        await tap(t, 'nlm-link');
        await tap(t, 'nlm-sign-in');

        expect(find.text('Accesso rifiutato'), findsOneWidget);
        expect(app.read(extendedSettingsProvider).mcpServers, isEmpty);
      });

      testWidgets('it says what goes to Google', (t) async {
        final says = find.textContaining('Il codice del progetto no.');
        await open(t);
        expect(says, findsOne, reason: 'before any click');
        await tap(t, 'nlm-link');
        expect(
          find.descendant(
            of: find.byKey(const Key('nlm-link-dialog')),
            matching: says,
          ),
          findsOne,
        );
      });

      testWidgets('a new notebook is the default, named after the folder', (
        t,
      ) async {
        await open(t);
        await tap(t, 'nlm-link');
        await tap(t, 'nlm-link-confirm');

        expect(google.notebooks.values, contains(folderTitle()));
        final link = links.read(dir.path)!;
        expect(google.notebooks[link.notebookId], folderTitle());
        expect(link.notebookTitle, folderTitle());
        expect(find.text(folderTitle()), findsOneWidget);
        expect(find.byKey(const Key('nlm-link')), findsNothing);
      });

      testWidgets('an existing one can be chosen, and none is made', (t) async {
        await open(t);
        await tap(t, 'nlm-link');
        await tap(t, 'nlm-notebook-nb-b');
        await tap(t, 'nlm-link-confirm');

        expect(google.notebooks, hasLength(2));
        expect(links.read(dir.path)!.notebookId, 'nb-b');
        expect(find.text('Appunti Go'), findsOneWidget);
      });

      testWidgets('many notebooks can be searched', (t) async {
        for (var i = 0; i < 9; i++) {
          google.notebooks['n$i'] = 'Quaderno $i';
        }
        await open(t);
        await tap(t, 'nlm-link');
        await t.enterText(find.byKey(const Key('nlm-find')), 'flutter');
        await t.pumpAndSettle();

        expect(find.text('Biblioteca Flutter'), findsOneWidget);
        expect(find.text('Quaderno 3'), findsNothing);
      });

      testWidgets('cancelling links nothing', (t) async {
        await open(t);
        await tap(t, 'nlm-link');
        await tap(t, 'nlm-link-cancel');

        expect(links.read(dir.path), isNull);
        expect(google.notebooks, hasLength(2));
      });

      testWidgets('one that cannot be made: the reason stays there and '
          'nothing is written', (t) async {
        await open(t);
        await tap(t, 'nlm-link');
        google.refuse(500, FakeNotebook.error(500, 'INTERNAL', 'Oggi no'));
        await tap(t, 'nlm-link-confirm');

        expect(find.text('Oggi no'), findsOneWidget);
        expect(find.byKey(const Key('nlm-link-confirm')), findsOneWidget);
        expect(links.read(dir.path), isNull);
      });

      testWidgets('the API is off: the way to turn it on, and again', (
        t,
      ) async {
        google.refuse(403, {
          'error': {
            'message': 'x',
            'details': [
              {'reason': 'SERVICE_DISABLED'},
            ],
          },
        });
        await open(t);
        await tap(t, 'nlm-link');
        await tap(t, 'nlm-fix-api');
        expect(opened.single.host, 'console.cloud.google.com');
        await tap(t, 'nlm-retry');
        expect(find.text('Appunti Go'), findsOneWidget);
      });

      testWidgets('an access that expired: the sign-in again', (t) async {
        google.refuse(401, FakeNotebook.error(401, 'UNAUTHENTICATED', 'x'));
        await open(t);
        await tap(t, 'nlm-link');
        await tap(t, 'nlm-fix-sign-in');
        await tap(t, 'nlm-sign-in');
        expect(find.text('Appunti Go'), findsOneWidget);
      });
    });

    group('linked', () {
      setUp(
        () => links.save(
          dir.path,
          const ResearchLink(notebookId: 'nb-a', notebookTitle: 'Il mio'),
        ),
      );

      String? words(WidgetTester t, String key) =>
          t.widget<Text>(find.byKey(Key(key))).data;

      void add(Map<String, String> sources) => svc.addAll(dir.path, [
        for (final MapEntry(key: url, value: provider) in sources.entries)
          SourceDraft(url: url, title: 'T', provider: provider),
      ]);

      testWidgets('a research.json with an id that is not an id is not a '
          'link', (t) async {
        links
            .file(dir.path)
            .writeAsStringSync(
              jsonEncode({'notebookId': '--profile=x', 'notebookTitle': 'x'}),
            );
        await open(t);
        expect(find.byKey(const Key('nlm-link')), findsOneWidget);
        expect(find.byKey(const Key('nlm-send')), findsNothing);
      });

      testWidgets('opening the panel asks Google nothing', (t) async {
        await open(t);
        expect(find.text('Il mio'), findsOneWidget);
        expect(google.calls, isEmpty);
      });

      testWidgets('«Apri» opens the notebook page', (t) async {
        await open(t);
        await tap(t, 'nlm-open');
        expect(opened, [Uri.parse(NotebookLmClient.notebookUrl('nb-a'))]);
      });

      testWidgets('«Scollega» removes research.json and offers the link '
          'again', (t) async {
        await open(t);
        await tap(t, 'nlm-unlink');
        expect(links.file(dir.path).existsSync(), isFalse);
        expect(find.byKey(const Key('nlm-link')), findsOneWidget);
      });

      testWidgets('reading the notebook says what it holds', (t) async {
        google.sources['nb-a'] = [
          {'name': 'x/sources/1'},
          {'name': 'x/sources/2', 'state': 'PROCESSING'},
          {'name': 'x/sources/3', 'state': 'FAILED'},
        ];
        await open(t);
        await tap(t, 'nlm-refresh');
        expect(
          words(t, 'nlm-held'),
          'Gemini Notebook · 3 fonti, 1 in lettura, 1 non letta',
        );
      });

      testWidgets('«Invia le fonti» sends the public addresses, says how many '
          'it left out and follows the reading', (t) async {
        add({
          'https://a.dev/g': 'x',
          'http://localhost:8080/docs': 'x',
          'https://b.dev/p': 'x',
          'http://nas.local/x': 'x',
        });
        await open(t);
        await tap(t, 'nlm-send');

        expect(google.sources['nb-a']!.map((s) => s['originalUrl']), [
          'https://a.dev/g',
          'https://b.dev/p',
        ]);
        expect(
          words(t, 'nlm-done'),
          '2 fonti inviate a Gemini Notebook, 2 saltate (indirizzi locali)',
        );
        expect(words(t, 'nlm-held'), 'Gemini Notebook · 2 fonti');

        await tap(t, 'nlm-send');
        expect(
          words(t, 'nlm-done'),
          "2 c'erano già, 2 saltate (indirizzi locali)",
        );
      });

      testWidgets('the notebook never gets its own answers back', (t) async {
        add({
          'https://a.dev/g': 'searxng',
          'https://nb.example/doc': 'notebooklm',
          'http://localhost:1/': 'x',
        });
        await open(t);
        await tap(t, 'nlm-send');
        expect(google.sources['nb-a'], hasLength(1));
        expect(
          words(t, 'nlm-done'),
          '1 fonte inviata a Gemini Notebook, 2 saltate (locali o del notebook)',
        );
      });

      testWidgets('nothing to send: it says why, and asks nothing', (t) async {
        await open(t);
        await tap(t, 'nlm-send');
        expect(words(t, 'nlm-done'), 'Nessuna fonte da inviare');

        add({'http://127.0.0.1:8888/': 'x'});
        await tap(t, 'nlm-send');
        expect(
          words(t, 'nlm-done'),
          'Nessuna fonte da inviare: 1 è un indirizzo locale',
        );
        expect(google.calls, isEmpty);
      });

      testWidgets('a page Google refuses is named with the reason', (t) async {
        add({'https://a.dev/g': 'x', 'https://b.dev/p': 'x'});
        google
          ..refuse(200, {})
          ..refuse(400, FakeNotebook.error(400, 'INVALID', 'Pagina chiusa'));
        await open(t);
        await tap(t, 'nlm-send');
        expect(words(t, 'nlm-done'), contains('Google non ne ha presa 1'));
        expect(find.text('a.dev: Pagina chiusa'), findsOneWidget);
      });

      testWidgets('an access that expired: signing in again keeps the '
          'link', (t) async {
        add({'https://a.dev/g': 'x'});
        google.refuse(401, FakeNotebook.error(401, 'UNAUTHENTICATED', 'x'));
        await open(t);
        await tap(t, 'nlm-send');
        expect(words(t, 'nlm-problem'), contains('scaduto'));

        await tap(t, 'nlm-fix-sign-in');
        await tap(t, 'nlm-sign-in');
        expect(find.byKey(const Key('nlm-problem')), findsNothing);
        expect(links.read(dir.path)!.notebookId, 'nb-a');
      });

      testWidgets('files go one by one; a type it does not read is told', (
        t,
      ) async {
        picked = [
          for (final name in ['Tesi.pdf', 'foto.png', 'gioco.exe'])
            (File(p.join(home.path, name))..writeAsBytesSync([1, 2])).path,
        ];
        await open(t);
        await t.runAsync(() async {
          await t.tap(find.byKey(const Key('nlm-file')));
          for (var i = 0; i < 100 && google.sources['nb-a']?.length != 2; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await t.pumpAndSettle();

        expect(google.sources['nb-a']!.map((s) => s['displayName']), [
          'Tesi.pdf',
          'foto.png',
        ]);
        expect(
          words(t, 'nlm-done'),
          '2 file inviati a Gemini Notebook, Google non ne ha presa 1',
        );
        expect(find.textContaining('gioco.exe'), findsOneWidget);
      });

      testWidgets('a question: the answer, its marks and its sources', (
        t,
      ) async {
        google.answer = {
          'answer': 'Usa Riverpod.',
          'groundingMetadata': {
            'groundingChunks': [
              {
                'sourceReference': {
                  'source': 'notebooks/nb-a/sources/s1',
                  'displayName': 'Una guida',
                  'originalUrl': 'https://a.dev/g',
                },
              },
            ],
            'groundingSupports': [
              {
                'segment': {'endIndex': 13},
                'groundingChunkIndices': [0],
              },
            ],
          },
        };
        await open(t);
        await tap(t, 'nlm-ask');
        await t.enterText(find.byKey(const Key('nlm-question')), 'Che uso?');
        await t.pump();
        await t.tap(find.text('Chiedi').last);
        await t.pumpAndSettle();

        expect(google.calls, ['ask notebooks/nb-a Che uso?']);
        expect(
          find.textContaining('Usa Riverpod. [1]', findRichText: true),
          findsOneWidget,
        );
        await tap(t, 'nlm-ref-0-0');
        expect(opened, [Uri.parse('https://a.dev/g')]);
      });

      testWidgets('a question with no answer keeps its words', (t) async {
        google.answer = {'noAnswerReason': 'NOT_IN_SOURCES'};
        await open(t);
        await tap(t, 'nlm-ask');
        await t.enterText(find.byKey(const Key('nlm-question')), 'Boh?');
        await t.testTextInput.receiveAction(TextInputAction.send);
        await t.pumpAndSettle();
        expect(find.textContaining('non rispondono'), findsOneWidget);
        expect(find.text('Boh?'), findsOneWidget);
      });
    });
  });
}
