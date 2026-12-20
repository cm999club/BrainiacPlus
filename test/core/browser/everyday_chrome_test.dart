import 'dart:io';

import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/everyday_chrome.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseDevToolsActivePort', () {
    test('porta e percorso del browser: il WebSocket su loopback', () {
      expect(
        parseDevToolsActivePort('9333\n/devtools/browser/0f1e-2d3c\n'),
        Uri.parse('ws://127.0.0.1:9333/devtools/browser/0f1e-2d3c'),
      );
      // Righe vuote e spazi attorno non contano, come per Chrome DevTools.
      expect(
        parseDevToolsActivePort('\n 9333 \n\n /devtools/browser/ab \n'),
        Uri.parse('ws://127.0.0.1:9333/devtools/browser/ab'),
      );
    });

    for (final bad in [
      '',
      '9333',
      'x\n/devtools/browser/ab',
      '0\n/devtools/browser/ab',
      '70000\n/devtools/browser/ab',
      '9333\n/devtools/page/ab',
      '9333\n/devtools/browser/ab?x=1',
      '9333\n/devtools/browser/ab@evil.test',
      '9333\n//evil.test/devtools/browser/ab',
    ]) {
      test('rifiuta ${bad.replaceAll('\n', r'\n')}', () {
        expect(parseDevToolsActivePort(bad), isNull);
      });
    }
  });

  group('everydayChromeEndpoint', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('everyday'));
    tearDown(() => home.deleteSync(recursive: true));

    void writePort(ChromeFlavor flavor, String content) {
      final f = everydayActivePortFile(home.path, flavor);
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(content);
    }

    test('legge il file della cartella del Chrome giusto', () async {
      writePort(ChromeFlavor.chromium, '9444\n/devtools/browser/cr\n');
      writePort(ChromeFlavor.chrome, '9333\n/devtools/browser/gc\n');
      final asked = <int>[];
      final uri = await everydayChromeEndpoint(
        home.path,
        ChromeFlavor.chromium,
        probe: (p) async {
          asked.add(p);
          return true;
        },
      );
      expect(uri.toString(), 'ws://127.0.0.1:9444/devtools/browser/cr');
      expect(asked, [9444]);
      expect(
        everydayActivePortFile(home.path, ChromeFlavor.chrome).path,
        '${home.path}/.config/google-chrome/DevToolsActivePort',
      );
    });

    test('senza file: dice di accendere il debug remoto', () async {
      await expectLater(
        everydayChromeEndpoint(
          home.path,
          ChromeFlavor.chrome,
          probe: (_) async => true,
        ),
        throwsA(
          isA<EverydayChromeUnavailable>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('Chrome'),
              contains('chrome://inspect/#remote-debugging'),
            ),
          ),
        ),
      );
    });

    test('file rovinato: lo dice, senza provare la porta', () async {
      writePort(ChromeFlavor.chrome, 'non una porta');
      var probed = false;
      await expectLater(
        everydayChromeEndpoint(
          home.path,
          ChromeFlavor.chrome,
          probe: (_) async => probed = true,
        ),
        throwsA(isA<EverydayChromeUnavailable>()),
      );
      expect(probed, isFalse);
    });

    test('file vecchio con la porta chiusa: Chrome è chiuso', () async {
      writePort(ChromeFlavor.chrome, '9333\n/devtools/browser/gc\n');
      await expectLater(
        everydayChromeEndpoint(
          home.path,
          ChromeFlavor.chrome,
          probe: (_) async => false,
        ),
        throwsA(
          isA<EverydayChromeUnavailable>().having(
            (e) => e.message,
            'message',
            contains('non risponde'),
          ),
        ),
      );
    });

    test('la prova vera della porta: aperta e chiusa', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      expect(await loopbackPortOpen(port), isTrue);
      await server.close();
      expect(await loopbackPortOpen(port), isFalse);
    });
  });
}
