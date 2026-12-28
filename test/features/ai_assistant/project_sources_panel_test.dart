import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_sources_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A NotebookLM account on a table: what `nlm` would list, create and take.
class _FakeNb implements NotebookLmClient {
  List<NlmNotebook> notebooks = const [
    NlmNotebook(id: 'nb-a', title: 'Biblioteca Flutter', sourceCount: 48),
    NlmNotebook(id: 'nb-b', title: 'Appunti Go', sourceCount: 2),
  ];
  NlmException? listError;
  NlmException? createError;
  NlmException? addError;
  final created = <String>[];
  final added = <List<String>>[];
  int listCalls = 0;

  @override
  Future<List<NlmNotebook>> listNotebooks({CancellationSignal? signal}) async {
    listCalls++;
    if (listError != null) throw listError!;
    return notebooks;
  }

  @override
  Future<NlmNotebook> createNotebook(String title) async {
    created.add(title);
    if (createError != null) throw createError!;
    return NlmNotebook(id: 'nb-new', title: title, sourceCount: 0);
  }

  @override
  Future<void> addUrls(String notebookId, List<String> urls) async {
    added.add(urls);
    if (addError != null) throw addError!;
  }

  @override
  Future<NlmAnswer> query(
    String notebookId,
    String question, {
    CancellationSignal? signal,
  }) => throw UnimplementedError();
  @override
  Future<void> research(
    String notebookId,
    String query, {
    required bool deep,
    CancellationSignal? signal,
  }) => throw UnimplementedError();
  @override
  Future<List<NlmSource>> sources(
    String notebookId, {
    CancellationSignal? signal,
  }) => throw UnimplementedError();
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
  }) => MaterialApp(
    home: Scaffold(
      body: ProjectSourcesPanel(
        projectPath: dir.path,
        fetchTitle: fetchTitle ?? (_) async => 'Fetched title',
        openUrl: openUrl,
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
    late _FakeNb nb;
    final opened = <Uri>[];

    setUp(() {
      nb = _FakeNb();
      opened.clear();
    });

    Widget hostNb() => MaterialApp(
      home: Scaffold(
        body: ProjectSourcesPanel(
          projectPath: dir.path,
          fetchTitle: (_) async => 'Fetched title',
          notebookClient: nb,
          openUrl: (u) async {
            opened.add(u);
            return true;
          },
        ),
      ),
    );

    String folderTitle() => 'BrainiacPlus · ${p.basename(dir.path)}';

    Future<void> openLinkDialog(WidgetTester t) async {
      await t.pumpWidget(hostNb());
      await t.tap(find.byKey(const Key('nlm-link')));
      await t.pumpAndSettle();
    }

    testWidgets('a project that is not linked offers «Collega NotebookLM» '
        'and nothing else', (t) async {
      await t.pumpWidget(hostNb());

      expect(find.text('Collega NotebookLM'), findsOneWidget);
      expect(find.byKey(const Key('nlm-send')), findsNothing);
      expect(find.byKey(const Key('nlm-unlink')), findsNothing);
      expect(nb.listCalls, 0, reason: 'nothing asked until the user does');
    });

    testWidgets('the dialog says what leaves the machine', (t) async {
      await openLinkDialog(t);

      expect(
        find.text(
          'Le domande di ricerca (generate dal modello locale da descrizione '
          'e campo) e gli indirizzi delle fonti vanno a Google NotebookLM. '
          'Il codice del progetto no.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('creating is the default: the notebook is made, named after '
        'the folder, and research.json says so', (t) async {
      await openLinkDialog(t);

      expect(find.text('Crea "${folderTitle()}"'), findsOneWidget);
      await t.tap(find.byKey(const Key('nlm-link-confirm')));
      await t.pumpAndSettle();

      expect(nb.created, [folderTitle()]);
      final link = links.read(dir.path)!;
      expect(link.notebookId, 'nb-new');
      expect(link.notebookTitle, folderTitle());
      expect(jsonDecode(links.file(dir.path).readAsStringSync()), {
        'notebookId': 'nb-new',
        'notebookTitle': folderTitle(),
      });
      expect(find.text('NotebookLM: ${folderTitle()}'), findsOneWidget);
      expect(find.byKey(const Key('nlm-link')), findsNothing);
    });

    testWidgets('an existing notebook can be chosen instead, and none is '
        'created', (t) async {
      await openLinkDialog(t);

      await t.tap(find.byKey(const Key('nlm-notebook-choice')));
      await t.pumpAndSettle();
      await t.tap(find.text('Appunti Go').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('nlm-link-confirm')));
      await t.pumpAndSettle();

      expect(nb.created, isEmpty);
      final link = links.read(dir.path)!;
      expect(link.notebookId, 'nb-b');
      expect(link.notebookTitle, 'Appunti Go');
      expect(find.text('NotebookLM: Appunti Go'), findsOneWidget);
    });

    testWidgets('cancelling links nothing', (t) async {
      await openLinkDialog(t);

      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();

      expect(links.read(dir.path), isNull);
      expect(nb.created, isEmpty);
      expect(find.byKey(const Key('nlm-link')), findsOneWidget);
    });

    testWidgets('a notebook that cannot be created: the reason stays in the '
        'dialog and nothing is written', (t) async {
      nb.createError = const NlmException(
        NlmFailure.failed,
        'NotebookLM non ha risposto in tempo',
      );
      await openLinkDialog(t);

      await t.tap(find.byKey(const Key('nlm-link-confirm')));
      await t.pumpAndSettle();

      expect(find.text('NotebookLM non ha risposto in tempo'), findsOneWidget);
      expect(find.byKey(const Key('nlm-link-confirm')), findsOneWidget);
      expect(links.read(dir.path), isNull);
    });

    testWidgets('an expired login is said and nothing can be confirmed', (
      t,
    ) async {
      nb.listError = const NlmException(
        NlmFailure.authExpired,
        'Accesso scaduto: esegui `nlm login` nel terminale',
      );
      await openLinkDialog(t);

      expect(
        find.text('Accesso scaduto: esegui `nlm login` nel terminale'),
        findsOneWidget,
      );
      expect(
        t
            .widget<FilledButton>(find.byKey(const Key('nlm-link-confirm')))
            .onPressed,
        isNull,
      );
    });

    group('linked', () {
      setUp(
        () => links.save(
          dir.path,
          const ResearchLink(notebookId: 'nb-1', notebookTitle: 'Il mio'),
        ),
      );

      testWidgets('a research.json with an id that is not an id is not a '
          'link', (t) async {
        links
            .file(dir.path)
            .writeAsStringSync(
              jsonEncode({'notebookId': '--profile=x', 'notebookTitle': 'x'}),
            );
        await t.pumpWidget(hostNb());

        expect(find.byKey(const Key('nlm-link')), findsOneWidget);
        expect(find.byKey(const Key('nlm-send')), findsNothing);
      });

      testWidgets('shows the notebook and its three actions', (t) async {
        await t.pumpWidget(hostNb());

        expect(find.text('NotebookLM: Il mio'), findsOneWidget);
        expect(find.text('Apri'), findsOneWidget);
        expect(find.text('Invia fonti al notebook'), findsOneWidget);
        expect(find.text('Scollega'), findsOneWidget);
        expect(find.byKey(const Key('nlm-link')), findsNothing);
      });

      testWidgets('«Apri» opens the notebook page', (t) async {
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-open')));
        await t.pump();

        expect(opened, [Uri.parse(NotebookLmClient.notebookUrl('nb-1'))]);
      });

      testWidgets('«Scollega» removes research.json and offers the link '
          'again', (t) async {
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-unlink')));
        await t.pumpAndSettle();

        expect(links.file(dir.path).existsSync(), isFalse);
        expect(find.byKey(const Key('nlm-link')), findsOneWidget);
        expect(find.text('NotebookLM: Il mio'), findsNothing);
      });

      testWidgets('«Invia fonti» sends the public addresses and says how many '
          'it left out', (t) async {
        svc.addAll(dir.path, [
          const SourceDraft(url: 'https://a.dev/g', title: 'A', provider: 'x'),
          const SourceDraft(
            url: 'http://localhost:8080/docs',
            title: 'L',
            provider: 'x',
          ),
          const SourceDraft(url: 'https://b.dev/p', title: 'B', provider: 'x'),
          const SourceDraft(
            url: 'http://192.168.1.5/wiki',
            title: 'W',
            provider: 'x',
          ),
          const SourceDraft(
            url: 'http://nas.local/x',
            title: 'N',
            provider: 'x',
          ),
        ]);
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-send')));
        await t.pumpAndSettle();

        expect(nb.added, [
          ['https://a.dev/g', 'https://b.dev/p'],
        ]);
        expect(
          find.text(
            '2 fonti inviate a NotebookLM, 3 saltate (indirizzi locali)',
          ),
          findsOneWidget,
        );
      });

      testWidgets('«Invia fonti» with only public addresses says the count', (
        t,
      ) async {
        seed();
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-send')));
        await t.pumpAndSettle();

        expect(find.text('2 fonti inviate a NotebookLM'), findsOneWidget);
      });

      testWidgets('«Invia fonti» does not send the notebook its own answers '
          'back', (t) async {
        svc.addAll(dir.path, [
          const SourceDraft(
            url: 'https://a.dev/g',
            title: 'A',
            provider: 'searxng',
          ),
          const SourceDraft(
            url: 'https://nb.example/doc',
            title: 'From the notebook',
            provider: 'notebooklm',
          ),
          const SourceDraft(
            url: 'https://notebooklm.google.com/notebook/nb-1',
            title: 'Answer',
            provider: 'notebooklm',
          ),
        ]);
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-send')));
        await t.pumpAndSettle();

        expect(nb.added, [
          ['https://a.dev/g'],
        ]);
        expect(
          find.text(
            '1 fonte inviata a NotebookLM, 2 saltate (risposte del notebook)',
          ),
          findsOneWidget,
        );
      });

      testWidgets('«Invia fonti» counts both kinds of skipped source', (
        t,
      ) async {
        svc.addAll(dir.path, [
          const SourceDraft(url: 'https://a.dev/g', title: 'A', provider: 'x'),
          const SourceDraft(
            url: 'http://localhost:8080/docs',
            title: 'L',
            provider: 'x',
          ),
          const SourceDraft(
            url: 'https://nb.example/doc',
            title: 'N',
            provider: 'notebooklm',
          ),
        ]);
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-send')));
        await t.pumpAndSettle();

        expect(
          find.text(
            '1 fonte inviata a NotebookLM, 2 saltate (locali o del notebook)',
          ),
          findsOneWidget,
        );
      });

      testWidgets('«Invia fonti» with only the notebook\'s own answers sends '
          'nothing', (t) async {
        svc.addAll(dir.path, [
          const SourceDraft(
            url: 'https://nb.example/doc',
            title: 'N',
            provider: 'notebooklm',
          ),
        ]);
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-send')));
        await t.pumpAndSettle();

        expect(nb.added, isEmpty);
        expect(
          find.text('Nessuna fonte da inviare: 1 è una risposta del notebook'),
          findsOneWidget,
        );
      });

      testWidgets('«Invia fonti» with only local addresses sends nothing', (
        t,
      ) async {
        svc.addAll(dir.path, [
          const SourceDraft(
            url: 'http://127.0.0.1:8888/',
            title: 'L',
            provider: 'x',
          ),
        ]);
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-send')));
        await t.pumpAndSettle();

        expect(nb.added, isEmpty);
        expect(
          find.text('Nessuna fonte da inviare: 1 è un indirizzo locale'),
          findsOneWidget,
        );
      });

      testWidgets('«Invia fonti» with no sources says so', (t) async {
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-send')));
        await t.pumpAndSettle();

        expect(nb.added, isEmpty);
        expect(find.text('Nessuna fonte da inviare'), findsOneWidget);
      });

      testWidgets('«Invia fonti» that fails says why', (t) async {
        seed();
        nb.addError = const NlmException(
          NlmFailure.authExpired,
          'Accesso scaduto: esegui `nlm login` nel terminale',
        );
        await t.pumpWidget(hostNb());

        await t.tap(find.byKey(const Key('nlm-send')));
        await t.pumpAndSettle();

        expect(
          find.text('Accesso scaduto: esegui `nlm login` nel terminale'),
          findsOneWidget,
        );
      });
    });
  });
}
