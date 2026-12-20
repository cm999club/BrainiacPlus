import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_backend.dart';
import 'package:brainiac_plus/core/browser/browser_job.dart';
import 'package:brainiac_plus/core/browser/compact_page.dart';
import 'package:brainiac_plus/core/browser/snapshot_nodes.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_jobs.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/browser_frames_fixture.dart';

// Spec 2026-11-23 lettura in isolate: i lavori fanno gli stessi passi della
// lettura di prima, nello stesso ordine. Qui la lettura di prima
// (`_read` di browser_tool.dart a f3564237) è rifatta coi pezzi pubblici,
// e i lavori devono dare lo stesso, in linea e nell'isolate.

const _room = 4000;

/// La lettura di prima, coi verdetti [verdicts] dei campi segreti.
({String body, String elements, String url}) _before(
  String text,
  Map<String, dynamic>? data,
  String backend,
  Map<String, bool>? verdicts,
) {
  final devtools = backend == kBrowserBackendChromeDevtools;
  final tree = devtools ? (data ?? const {})['snapshot'] : null;
  final parsed = tree is Map
      ? devtoolsTreeNodes(tree.cast<String, dynamic>())
      : parseSnapshotNodes(text, backend);
  final nodes = markPasswords(
    parsed,
    refs: {
      for (final e in (verdicts ?? const <String, bool>{}).entries)
        if (e.value) e.key,
    },
    cleared: verdicts == null
        ? null
        : {
            for (final e in verdicts.entries)
              if (!e.value) e.key,
          },
  );
  final header = tree is Map
      ? devtoolsTreeHeader(tree.cast<String, dynamic>())
      : snapshotHeader(text, backend);
  return (
    body: compactNodes(nodes, header, maxChars: _room),
    elements: _shape(
      elementsFromNodes(nodes, doubtful: devtools && tree is! Map),
    ),
    url: header.url,
  );
}

String _shape(Map<String, BrowserElement> els) => [
  for (final e in els.values)
    [
      e.ref,
      e.role,
      e.label,
      e.inForm,
      e.doubtful,
      e.ambiguous,
      e.frame,
      e.password,
      e.choice,
      e.url,
      e.passwordUnknown,
    ].join('|'),
].join('\n');

/// Una risposta riuscita di Chrome DevTools con l'albero [tree].
DecodedBrowserReply _dtReply(Map<String, dynamic> tree, {String text = ''}) =>
    DecodedBrowserReply(text: text, isError: false, data: {'snapshot': tree});

const _pinTree = <String, dynamic>{
  'id': '1_0',
  'role': 'RootWebArea',
  'name': 'Banca',
  'url': 'http://bank.test/p',
  'children': [
    {'id': '1_2', 'role': 'textbox', 'name': 'PIN', 'value': '4821'},
    {
      'id': '1_3',
      'role': 'Iframe',
      'name': 'pubblicita',
      'children': [
        {
          'id': '1_4',
          'role': 'RootWebArea',
          'name': 'Annuncio',
          'url': 'http://ad.test/ad',
          'children': [
            {'id': '1_5', 'role': 'textbox', 'name': 'Codice'},
          ],
        },
      ],
    },
  ],
};

void main() {
  for (final (mode, jobs) in [
    ('in linea', const InlineBrowserJobs() as BrowserJobs),
    ('isolate', const IsolateBrowserJobs()),
  ]) {
    group('lettura ($mode)', () {
      Future<BrowserJobEnd<ReadJobResult>> read(
        BrowserReply reply,
        String backend, {
        bool secretCheck = false,
        bool framesTimedOut = false,
        int room = _room,
        Future<Object?> Function(Object? question)? answer,
      }) => jobs
          .start(
            readJob,
            ReadJobInput(
              reply: reply,
              backend: backend,
              room: room,
              secretCheck: secretCheck,
              framesTimedOut: framesTimedOut,
            ),
            answer: answer,
          )
          .end;

      ReadPage page(BrowserJobEnd<ReadJobResult> end) =>
          (end as BrowserJobDone<ReadJobResult>).value as ReadPage;

      // DEV B+, 2026-11-23: lo snapshot arrivato al suo tetto di 8 s lascia
      // vuoto un iframe che non si è caricato; la lettura lo dice.
      group('riquadri non caricati', () {
        const snap =
            '### Page\n- Page URL: https://club.test/en\n'
            '- Page Title: Club\n### Snapshot\n```yaml\n'
            '- generic [ref=e1]:\n'
            '  - heading "Club" [level=1] [ref=e2]\n'
            '  - iframe [ref=e3]\n'
            '  - paragraph [ref=e4]: Fine\n```\n';
        const full =
            '### Page\n- Page URL: https://club.test/en\n'
            '- Page Title: Club\n### Snapshot\n```yaml\n'
            '- generic [ref=e1]:\n'
            '  - heading "Club" [level=1] [ref=e2]\n```\n';

        test('al tetto, con un iframe vuoto: una riga lo dice', () async {
          final body = page(
            await read(
              const DecodedBrowserReply(text: snap, isError: false),
              kBrowserBackendPlaywright,
              framesTimedOut: true,
            ),
          ).body;
          expect(body, endsWith(kBrowserFramesNotLoaded));
          expect(body, contains('Club'));
        });

        test('la riga sta nello spazio della lettura', () async {
          final body = page(
            await read(
              DecodedBrowserReply(
                text: snap.replaceFirst(
                  '  - paragraph [ref=e4]: Fine\n',
                  '  - paragraph [ref=e4]: ${'parola ' * 2000}\n',
                ),
                isError: false,
              ),
              kBrowserBackendPlaywright,
              framesTimedOut: true,
              room: 1200,
            ),
          ).body;
          expect(body, endsWith(kBrowserFramesNotLoaded));
          expect(body.length, lessThanOrEqualTo(1200));
        });

        test('prima del tetto, o senza iframe vuoti: niente riga', () async {
          for (final (text, timedOut) in [(snap, false), (full, true)]) {
            final body = page(
              await read(
                DecodedBrowserReply(text: text, isError: false),
                kBrowserBackendPlaywright,
                framesTimedOut: timedOut,
              ),
            ).body;
            expect(body, isNot(contains(kBrowserFramesNotLoaded)));
          }
        });
      });

      test('Playwright: chiede i campi, e dà la lettura di prima', () async {
        final asked = <Object?>[];
        const verdicts = {'e3': false, 'e4': true, 'e5': true};
        final end = await read(
          const DecodedBrowserReply(text: kPwLoginSnapshot, isError: false),
          kBrowserBackendPlaywright,
          answer: (q) async {
            asked.add(q);
            return (verdicts: verdicts, dialog: false);
          },
        );
        expect(asked, hasLength(1));
        expect((asked.single as PlaywrightVerdictsAsk).refs, [
          'e3',
          'e4',
          'e5',
        ]);
        final want = _before(
          kPwLoginSnapshot,
          null,
          kBrowserBackendPlaywright,
          verdicts,
        );
        final got = page(end);
        expect(got.body, want.body);
        expect(got.body, isNot(contains('Segreto-123')));
        expect(_shape(got.elements), want.elements);
        expect(got.url, want.url);
      });

      test('Playwright: un controllo fallito copre ogni campo', () async {
        final end = await read(
          const DecodedBrowserReply(text: kPwLoginSnapshot, isError: false),
          kBrowserBackendPlaywright,
          answer: (q) async => (verdicts: null, dialog: false),
        );
        final want = _before(
          kPwLoginSnapshot,
          null,
          kBrowserBackendPlaywright,
          const {},
        );
        expect(page(end).body, want.body);
        expect(page(end).body, isNot(contains('mario')));
      });

      test(
        'Playwright: un dialogo durante il controllo, nessuna lettura',
        () async {
          final end = await read(
            const DecodedBrowserReply(text: kPwLoginSnapshot, isError: false),
            kBrowserBackendPlaywright,
            answer: (q) async => (verdicts: null, dialog: true),
          );
          expect(
            (end as BrowserJobDone<ReadJobResult>).value,
            isA<ReadDialogOpen>(),
          );
        },
      );

      test('una pagina senza campi non fa domande', () async {
        var asked = false;
        final end = await read(
          const DecodedBrowserReply(text: kPwFramesSnapshot, isError: false),
          kBrowserBackendPlaywright,
          answer: (q) async {
            asked = true;
            return null;
          },
        );
        expect(asked, isFalse);
        final want = _before(
          kPwFramesSnapshot,
          null,
          kBrowserBackendPlaywright,
          const {},
        );
        expect(page(end).body, want.body);
        expect(_shape(page(end).elements), want.elements);
      });

      test(
        'Chrome DevTools con gli script: un gruppo per riquadro dello stesso sito',
        () async {
          final asked = <Object?>[];
          const verdicts = {'1_2': true};
          final end = await read(
            _dtReply(_pinTree),
            kBrowserBackendChromeDevtools,
            secretCheck: true,
            answer: (q) async {
              asked.add(q);
              return (verdicts: verdicts, dialog: false);
            },
          );
          expect((asked.single as DevtoolsVerdictsAsk).groups, [
            ['1_2'],
          ]);
          final want = _before(
            '',
            {'snapshot': _pinTree},
            kBrowserBackendChromeDevtools,
            verdicts,
          );
          expect(page(end).body, want.body);
          expect(page(end).body, isNot(contains('4821')));
          expect(_shape(page(end).elements), want.elements);
        },
      );

      test('Chrome DevTools senza script: nessuna domanda', () async {
        var asked = false;
        final end = await read(
          _dtReply(kDtLoginTree),
          kBrowserBackendChromeDevtools,
          answer: (q) async {
            asked = true;
            return null;
          },
        );
        expect(asked, isFalse);
        final want = _before(
          '',
          {'snapshot': kDtLoginTree},
          kBrowserBackendChromeDevtools,
          null,
        );
        expect(page(end).body, want.body);
        expect(_shape(page(end).elements), want.elements);
      });

      test('Chrome DevTools in testo: elementi dubbi, come prima', () async {
        final end = await read(
          const DecodedBrowserReply(text: kDtFramesText, isError: false),
          kBrowserBackendChromeDevtools,
        );
        final want = _before(
          kDtFramesText,
          null,
          kBrowserBackendChromeDevtools,
          null,
        );
        expect(page(end).body, want.body);
        expect(_shape(page(end).elements), want.elements);
        expect(page(end).elements.values.every((e) => e.doubtful), isTrue);
      });

      test('un errore del motore: il testo coperto', () async {
        final end = await read(
          const DecodedBrowserReply(
            text: 'Errore su https://x.test/?password=abc123',
            isError: true,
          ),
          kBrowserBackendPlaywright,
        );
        final value = (end as BrowserJobDone<ReadJobResult>).value;
        expect(value, isA<ReadEngineError>());
        final error = value as ReadEngineError;
        expect(error.dialog, isFalse);
        expect(error.masked, isNot(contains('abc123')));
        expect(
          error.masked,
          maskSecretParams('Errore su https://x.test/?password=abc123'),
        );
      });

      test('un errore con un dialogo aperto: il suo testo non passa', () async {
        final end = await read(
          const DecodedBrowserReply(
            text: 'A dialog is open (confirm: Paga 500 euro?)',
            isError: true,
          ),
          kBrowserBackendChromeDevtools,
        );
        final error =
            (end as BrowserJobDone<ReadJobResult>).value as ReadEngineError;
        expect(error.dialog, isTrue);
        expect(error.masked, isEmpty);
      });

      test('un dialogo aperto: nessuna lettura, sui due motori', () async {
        for (final (reply, backend) in [
          (
            const DecodedBrowserReply(
              text: '### Modal state\n- ["confirm" dialog with message "x"]',
              isError: false,
            ),
            kBrowserBackendPlaywright,
          ),
          (
            DecodedBrowserReply(
              text: '',
              isError: false,
              data: {
                'snapshot': kDtLoginTree,
                'dialog': {'type': 'confirm', 'message': 'x'},
              },
            ),
            kBrowserBackendChromeDevtools,
          ),
        ]) {
          final end = await read(reply, backend);
          expect(
            (end as BrowserJobDone<ReadJobResult>).value,
            isA<ReadDialogOpen>(),
            reason: backend,
          );
        }
      });

      test('la riga grezza dà la stessa lettura di quella già letta', () async {
        final line = jsonEncode({
          'result': {
            'content': [
              {'type': 'text', 'text': ''},
            ],
            'structuredContent': {'snapshot': kDtLoginTree},
          },
          'jsonrpc': '2.0',
          'id': 7,
        });
        final raw = await read(
          RawBrowserReply(line),
          kBrowserBackendChromeDevtools,
        );
        final decoded = await read(
          _dtReply(kDtLoginTree),
          kBrowserBackendChromeDevtools,
        );
        expect(page(raw).body, page(decoded).body);
        expect(_shape(page(raw).elements), _shape(page(decoded).elements));
      });

      // Spec §11.4: un errore vale come troppo pesante, mai come una lettura
      // senza copertura.
      test('una riga che non si capisce: fallito', () async {
        final end = await read(
          const RawBrowserReply('{"result": nonjson'),
          kBrowserBackendPlaywright,
        );
        expect(end, isA<BrowserJobFailed<ReadJobResult>>());
      });

      test('una risposta senza result: fallito', () async {
        final end = await read(
          const RawBrowserReply('{"jsonrpc":"2.0","id":3}'),
          kBrowserBackendChromeDevtools,
        );
        expect(end, isA<BrowserJobFailed<ReadJobResult>>());
      });
    });

    group('schede ($mode)', () {
      test('l\'elenco come compactTabs', () async {
        const listing =
            '## Pages\n1: Banca (https://bank.test/?token=abc123) [selected]\n'
            '2: Posta (https://mail.test/)';
        final end = await jobs
            .start(
              tabsJob,
              const TabsJobInput(
                reply: DecodedBrowserReply(text: listing, isError: false),
                backend: kBrowserBackendChromeDevtools,
                nonce: null,
                maxChars: 12000,
              ),
            )
            .end;
        final value = (end as BrowserJobDone<TabsJobResult>).value as TabsList;
        expect(value.text, compactTabs(listing, kBrowserBackendChromeDevtools));
        expect(value.text, isNot(contains('abc123')));
      });

      test('un errore del motore: il testo coperto', () async {
        final end = await jobs
            .start(
              tabsJob,
              const TabsJobInput(
                reply: DecodedBrowserReply(
                  text: 'boom https://x.test/?pin=1234',
                  isError: true,
                ),
                backend: kBrowserBackendChromeDevtools,
                nonce: null,
                maxChars: 12000,
              ),
            )
            .end;
        final value =
            (end as BrowserJobDone<TabsJobResult>).value as TabsEngineError;
        expect(value.masked, isNot(contains('1234')));
      });
    });

    group('esito di una scrittura su Chrome DevTools ($mode)', () {
      Future<BrowserFacts> facts(FactsJobInput input) async {
        final end = await jobs.start(devtoolsFactsJob, input).end;
        return (end as BrowserJobDone<BrowserFacts>).value;
      }

      final tree = <String, dynamic>{
        'id': '1_0',
        'role': 'RootWebArea',
        'name': 'Bonifico',
        'url': 'http://bank.test/b',
        'children': [
          {
            'id': '1_2',
            'role': 'textbox',
            'name': 'IBAN',
            'value': 'IT60 X054',
          },
          {
            'id': '1_3',
            'role': 'note',
            'name': '${kWriteMarkPrefix}k7=submitted',
          },
        ],
      };

      test(
        'i segni nell\'albero e nel testo, l\'indirizzo e il campo',
        () async {
          final f = await facts(
            FactsJobInput(
              DecodedBrowserReply(
                text: 'log ${kWriteMarkPrefix}k7=submitted',
                isError: false,
                data: {'snapshot': tree},
              ),
              markKey: 'k7',
              fieldRef: '1_2',
            ),
          );
          expect(f.isError, isFalse);
          expect(f.dialog, isFalse);
          expect(f.marks, {'submitted'});
          expect(f.url, 'http://bank.test/b');
          expect(f.fieldFound, isTrue);
          expect(f.fieldValue, 'IT60 X054');
        },
      );

      test('segni discordi: due stati', () async {
        final f = await facts(
          FactsJobInput(
            DecodedBrowserReply(
              text: '${kWriteMarkPrefix}k7=nopath-blocked',
              isError: false,
              data: {'snapshot': tree},
            ),
            markKey: 'k7',
          ),
        );
        expect(f.marks, {'submitted', 'nopath-blocked'});
      });

      test('un segno di un\'altra scrittura non conta', () async {
        final f = await facts(
          FactsJobInput(
            DecodedBrowserReply(
              text: '',
              isError: false,
              data: {'snapshot': tree},
            ),
            markKey: 'k8',
          ),
        );
        expect(f.marks, isEmpty);
      });

      test('un dialogo aperto, e un errore', () async {
        final open = await facts(
          const FactsJobInput(
            DecodedBrowserReply(
              text: '',
              isError: false,
              data: {
                'dialog': {'type': 'alert'},
              },
            ),
          ),
        );
        expect(open.dialog, isTrue);
        final error = await facts(
          const FactsJobInput(
            DecodedBrowserReply(text: 'No page selected', isError: true),
            fieldRef: '1_2',
          ),
        );
        expect(error.isError, isTrue);
        expect(error.fieldFound, isFalse);
      });
    });
  }

  // Spec §11.2: un tetto sui nodi, perché l'isolate ha lo stesso heap
  // dell'app.
  group('il tetto dei nodi', () {
    String paragraphs(int n) {
      final b = StringBuffer('### Snapshot\n```yaml\n');
      for (var i = 0; i < n; i++) {
        b.write('- paragraph [ref=e$i]: Testo $i\n');
      }
      b.write('```\n');
      return b.toString();
    }

    Future<BrowserJobEnd<ReadJobResult>> read(
      String text, {
      String backend = kBrowserBackendPlaywright,
    }) => const InlineBrowserJobs()
        .start(
          readJob,
          ReadJobInput(
            reply: DecodedBrowserReply(text: text, isError: false),
            backend: backend,
            room: _room,
            secretCheck: false,
          ),
        )
        .end;

    test('fino al tetto si legge', () async {
      final end = await read(paragraphs(kBrowserJobMaxNodes));
      expect(end, isA<BrowserJobDone<ReadJobResult>>());
    });

    test('oltre il tetto: fallito', () async {
      final end = await read(paragraphs(kBrowserJobMaxNodes + 1));
      expect(end, isA<BrowserJobFailed<ReadJobResult>>());
    });

    // DEV B+ (2026-11-23): un albero di Chrome DevTools oltre il tetto non
    // si decodifica nemmeno. La riga qui finisce con un pezzo che non è
    // JSON: una decodifica darebbe FormatException, non BrowserPageTooBig.
    test(
      'Chrome DevTools: un albero oltre il tetto non si decodifica',
      () async {
        final b = StringBuffer(
          '{"result":{"content":[{"type":"text","text":""}],'
          '"structuredContent":{"snapshot":{"id":"1_0","role":"RootWebArea",'
          '"children":[',
        );
        for (var i = 1; i <= kBrowserJobMaxNodes + 100; i++) {
          if (i > 1) b.write(',');
          b.write('{"id":"1_$i","role":"a"}');
        }
        b.write(']}}},NON JSON');
        await expectLater(
          readJob(
            ReadJobInput(
              reply: RawBrowserReply(b.toString()),
              backend: kBrowserBackendChromeDevtools,
              room: _room,
              secretCheck: false,
            ),
            (_) async => null,
          ),
          throwsA(isA<BrowserPageTooBig>()),
        );
      },
    );

    test('Chrome DevTools: un albero al tetto si legge ancora', () async {
      final b = StringBuffer(
        '{"result":{"content":[{"type":"text","text":""}],'
        '"structuredContent":{"snapshot":{"id":"1_0","role":"RootWebArea",'
        '"url":"https://x.test/","children":[',
      );
      for (var i = 1; i < kBrowserJobMaxNodes; i++) {
        if (i > 1) b.write(',');
        b.write('{"id":"1_$i","role":"a"}');
      }
      b.write(']}}},"jsonrpc":"2.0","id":1}');
      final result = await readJob(
        ReadJobInput(
          reply: RawBrowserReply(b.toString()),
          backend: kBrowserBackendChromeDevtools,
          room: _room,
          secretCheck: false,
        ),
        (_) async => null,
      );
      expect(result, isA<ReadPage>());
    });

    // DEV B+ (2026-11-23): 32 MB di nodi minuscoli fanno scattare il tetto
    // anche nel testo dei due motori.
    test('32 MB di nodi minuscoli: il tetto scatta, in testo', () async {
      for (final (text, backend) in [
        ('- a\n' * (8 << 20), kBrowserBackendPlaywright),
        ('uid=1_1 a\n' * (3 << 20), kBrowserBackendChromeDevtools),
      ]) {
        final end = await read(text, backend: backend);
        expect(end, isA<BrowserJobFailed<ReadJobResult>>(), reason: backend);
      }
    });
  });

  // Spec §11.2: 32 MB di ingresso, e il picco di memoria del processo prima
  // e dopo. È una misura, e il processo è uno solo: fuori dal gate, da
  // solo (`flutter test -P perf test/features/ai_assistant/browser_jobs_test.dart
  // --plain-name "picco di memoria" --dart-define=SHAPE=…`).
  test('32 MB di lettura: il picco di memoria', () async {
    const shape = String.fromEnvironment('SHAPE', defaultValue: 'short');
    const mb = 32 << 20;
    final b = StringBuffer();
    var i = 0;
    final String line;
    if (shape.startsWith('tree')) {
      // La riga si scrive a mano: decodificare e ricodificare l'albero qui
      // alzerebbe il picco prima della misura.
      final text = shape == 'treelong' ? 'parola ' * 30 : 'Testo';
      b.write('{"result":{"content":[{"type":"text","text":""}],');
      b.write('"structuredContent":{"snapshot":');
      b.write('{"id":"1_0","role":"RootWebArea","name":"T",');
      b.write('"url":"https://x.test/","children":[');
      while (b.length < mb - 300) {
        if (i > 0) b.write(',');
        if (shape == 'treetiny') {
          // Nodi minuscoli: il più possibile in 32 MB.
          b.write('{"id":"1_${++i}","role":"a"}');
          continue;
        }
        b.write('{"id":"1_${++i}","role":"paragraph","name":"",');
        b.write('"children":[{"id":"1_${++i}","role":"StaticText",');
        b.write('"name":"$text $i"}]}');
      }
      b.write(']}}},"jsonrpc":"2.0","id":1}');
      line = b.toString();
    } else if (shape == 'tiny' || shape == 'dttiny') {
      // Nodi minuscoli in testo: `- a` su Playwright, `uid=1_N a` su Chrome
      // DevTools. Il tetto deve scattare presto, senza fare prima tutte le
      // righe.
      if (shape == 'tiny') {
        b.write(
          '### Page\n- Page URL: https://x.test/\n### Snapshot\n```yaml\n',
        );
      }
      // Sotto i 32 MB del trasporto anche dopo l'escape degli a capo.
      var encoded = 0;
      while (encoded < mb - 300) {
        final row = shape == 'tiny' ? '- a\n' : 'uid=1_${i++} a\n';
        b.write(row);
        encoded += row.length + 1;
      }
      if (shape == 'tiny') b.write('```\n');
      line = jsonEncode({
        'result': {
          'content': [
            {'type': 'text', 'text': b.toString()},
          ],
        },
        'jsonrpc': '2.0',
        'id': 1,
      });
    } else {
      b.write('### Page\n- Page URL: https://x.test/\n### Snapshot\n```yaml\n');
      final text = shape == 'long' ? 'parola ' * 30 : 'Testo';
      while (b.length < mb - 300) {
        b.write('- paragraph [ref=e${i++}]: $text $i\n');
      }
      b.write('```\n');
      line = jsonEncode({
        'result': {
          'content': [
            {'type': 'text', 'text': b.toString()},
          ],
        },
        'jsonrpc': '2.0',
        'id': 1,
      });
    }
    final before = ProcessInfo.maxRss;
    final sw = Stopwatch()..start();
    final end = await const IsolateBrowserJobs()
        .start(
          readJob,
          ReadJobInput(
            reply: RawBrowserReply(line),
            backend: shape.startsWith('tree') || shape == 'dttiny'
                ? kBrowserBackendChromeDevtools
                : kBrowserBackendPlaywright,
            room: _room,
            secretCheck: false,
          ),
        )
        .end;
    final peak = ProcessInfo.maxRss;
    stdout.writeln(
      'SHAPE=$shape line=${line.length >> 20} MB '
      'end=${end.runtimeType} work=${end is BrowserJobDone<ReadJobResult> ? end.work.inMilliseconds : -1} ms '
      'wall=${sw.elapsedMilliseconds} ms '
      'maxRss before=${before >> 20} MB peak=${peak >> 20} MB '
      'delta=${(peak - before) >> 20} MB',
    );
    // DEV B+ (2026-11-23): con nodi minuscoli il tetto scatta presto, senza
    // aver prima fatto tutte le righe o decodificato tutto l'albero.
    final tiny = shape.endsWith('tiny');
    expect(peak - before, lessThan(tiny ? 150 << 20 : 1 << 30));
  }, tags: ['perf']);
}
