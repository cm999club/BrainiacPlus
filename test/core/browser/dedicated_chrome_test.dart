import 'dart:io';

import 'package:brainiac_plus/core/browser/dedicated_chrome.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory home;
  late Directory bin;

  setUp(() {
    home = Directory.systemTemp.createTempSync('dedicated_home');
    bin = Directory.systemTemp.createTempSync('dedicated_bin');
  });
  tearDown(() {
    home.deleteSync(recursive: true);
    bin.deleteSync(recursive: true);
  });

  // Un Chrome vero è eseguibile: il finto lo rende tale con chmod.
  void install(String name) {
    final f = File('${bin.path}/$name')..writeAsStringSync('');
    Process.runSync('chmod', ['755', f.path]);
  }

  void writePort(String profile, String text) {
    final f = File(
      '${home.path}/.brainiac/browser/$profile/DevToolsActivePort',
    );
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(text);
  }

  test('cerca Chrome prima di Chromium nel PATH', () {
    install('chromium');
    install('google-chrome');
    final c = DedicatedChrome(home: home.path, searchPath: '/nope:${bin.path}');
    expect(c.findExecutable(), '${bin.path}/google-chrome');
  });

  test('executableProblem: file, cartella, eseguibile e Windows', () {
    final text = File('${bin.path}/testo')..writeAsStringSync('');
    final run = File('${bin.path}/run')..writeAsStringSync('');
    Process.runSync('chmod', ['755', run.path]);
    expect(
      DedicatedChrome.executableProblem('${bin.path}/manca'),
      startsWith('Il file non esiste'),
    );
    expect(
      DedicatedChrome.executableProblem(bin.path),
      startsWith('È una cartella'),
    );
    expect(
      DedicatedChrome.executableProblem(text.path),
      startsWith('Il file non è eseguibile'),
    );
    expect(DedicatedChrome.executableProblem(run.path), isNull);
    // Su Windows non c'è il bit x: basta che sia un file.
    expect(DedicatedChrome.executableProblem(text.path, windows: true), isNull);
  });

  test('nessun Chrome: null', () {
    expect(
      DedicatedChrome(
        home: home.path,
        searchPath: bin.path,
        candidates: const [],
      ).findExecutable(),
      isNull,
    );
  });

  test('argomenti: profilo in ~/.brainiac/browser, porta scelta da Chrome', () {
    final c = DedicatedChrome(home: home.path);
    expect(c.launchArgs('mario-gmail-com'), [
      '--user-data-dir=${home.path}/.brainiac/browser/mario-gmail-com',
      '--remote-debugging-port=0',
      '--no-first-run',
      '--no-default-browser-check',
      // Telemetria spenta di default (vedi browserTelemetryOff).
      '--no-usage-statistics',
      '--no-performance-crux',
      'about:blank',
    ]);
  });

  test('senza telemetria spenta: niente flag di statistiche', () {
    final c = DedicatedChrome(home: home.path, telemetryOff: false);
    expect(c.launchArgs('p'), isNot(contains('--no-usage-statistics')));
    expect(c.launchArgs('p'), isNot(contains('--no-performance-crux')));
  });

  test('senza finestra e con porta fissa: i flag giusti', () {
    final c = DedicatedChrome(home: home.path, headless: true, debugPort: 9333);
    final args = c.launchArgs('p');
    expect(args, contains('--headless=new'));
    expect(args, contains('--remote-debugging-port=9333'));
    expect(args, isNot(contains('--remote-debugging-port=0')));
  });

  test('il binario scelto a mano parte, non quello trovato da solo', () async {
    install('chromium');
    final mine = File('${bin.path}/mio-chrome')..writeAsStringSync('');
    Process.runSync('chmod', ['755', mine.path]);
    writePort('p', '2222\n');
    final launched = <String>[];
    final c = DedicatedChrome(
      home: home.path,
      searchPath: bin.path,
      executablePath: mine.path,
      spawn: (exe, _) async => launched.add(exe),
      probe: (uri) async => uri.port == 2222,
    );
    // Porta già aperta: nessun avvio, e si prova a riusarla.
    expect(await c.ensureRunning('p'), Uri.parse('http://127.0.0.1:2222'));
    expect(launched, isEmpty);

    final fresh = DedicatedChrome(
      home: home.path,
      searchPath: bin.path,
      executablePath: mine.path,
      spawn: (exe, _) async {
        launched.add(exe);
        writePort('q', '3333\n');
      },
      probe: (uri) async => uri.port == 3333,
    );
    expect(await fresh.ensureRunning('q'), Uri.parse('http://127.0.0.1:3333'));
    expect(launched.single, mine.path);
  });

  test('un binario scelto che non esiste: errore con il percorso', () {
    final c = DedicatedChrome(
      home: home.path,
      searchPath: bin.path,
      executablePath: '${bin.path}/non-c-e',
    );
    expect(
      c.resolveExecutable,
      throwsA(
        isA<DedicatedChromeException>().having(
          (e) => e.message,
          'message',
          allOf(startsWith('Il file non esiste'), contains('non-c-e')),
        ),
      ),
    );
  });

  test('un binario scelto che non si può eseguire: errore dedicato', () {
    File('${bin.path}/testo').writeAsStringSync('');
    final c = DedicatedChrome(
      home: home.path,
      executablePath: '${bin.path}/testo',
    );
    expect(
      c.resolveExecutable,
      throwsA(
        isA<DedicatedChromeException>().having(
          (e) => e.message,
          'message',
          startsWith('Il file non è eseguibile'),
        ),
      ),
    );
  });

  test('il binario in cui si è caduti senza scelta resta quello di prima', () {
    install('google-chrome');
    final c = DedicatedChrome(home: home.path, searchPath: bin.path);
    expect(c.resolveExecutable(), '${bin.path}/google-chrome');
  });

  test('legge la porta da DevToolsActivePort', () {
    final c = DedicatedChrome(home: home.path);
    expect(c.activePort('p'), isNull);
    writePort('p', '45123\n/devtools/browser/abc');
    expect(c.activePort('p'), 45123);
    writePort('p', 'rotto');
    expect(c.activePort('p'), isNull);
    writePort('p', '70000');
    expect(c.activePort('p'), isNull);
  });

  test(
    'riusa un Chrome già aperto che risponde, senza avviarne un altro',
    () async {
      writePort('p', '45123\n');
      var spawned = 0;
      final c = DedicatedChrome(
        home: home.path,
        searchPath: bin.path,
        spawn: (_, _) async => spawned++,
        probe: (uri) async => uri.port == 45123,
      );
      expect(await c.ensureRunning('p'), Uri.parse('http://127.0.0.1:45123'));
      expect(spawned, 0);
    },
  );

  test(
    'avvia Chrome, ignora una porta vecchia e aspetta quella nuova',
    () async {
      install('chromium');
      writePort('p', '1111\n');
      final launched = <List<String>>[];
      late DedicatedChrome c;
      c = DedicatedChrome(
        home: home.path,
        searchPath: bin.path,
        spawn: (exe, args) async {
          launched.add([exe, ...args]);
          writePort('p', '2222\n/devtools/browser/x');
        },
        probe: (uri) async => uri.port == 2222,
      );

      expect(await c.ensureRunning('p'), Uri.parse('http://127.0.0.1:2222'));
      expect(launched.single.first, '${bin.path}/chromium');
      expect(launched.single, contains('--remote-debugging-port=0'));
    },
  );

  test('senza Chrome installato: errore leggibile', () async {
    final c = DedicatedChrome(
      home: home.path,
      searchPath: bin.path,
      candidates: const [],
      probe: (_) async => false,
    );
    await expectLater(
      c.ensureRunning('p'),
      throwsA(
        isA<DedicatedChromeException>().having(
          (e) => e.message,
          'message',
          contains('non è installato'),
        ),
      ),
    );
  });

  test('Chrome che non apre la porta: errore dopo l\'attesa', () async {
    install('chromium');
    final c = DedicatedChrome(
      home: home.path,
      searchPath: bin.path,
      spawn: (_, _) async {},
      probe: (_) async => false,
      startTimeout: const Duration(milliseconds: 300),
    );
    await expectLater(
      c.ensureRunning('p'),
      throwsA(isA<DedicatedChromeException>()),
    );
  });

  test('probeDevTools: nessuno in ascolto è falso', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    expect(
      await DedicatedChrome.probeDevTools(DedicatedChrome.endpointFor(port)),
      isFalse,
    );
  });

  test('probeDevTools: un /json/version che risponde 200 è vero', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      req.response.statusCode = req.uri.path == '/json/version' ? 200 : 404;
      req.response.close();
    });
    addTearDown(() => server.close(force: true));
    expect(
      await DedicatedChrome.probeDevTools(
        DedicatedChrome.endpointFor(server.port),
      ),
      isTrue,
    );
  });
}
