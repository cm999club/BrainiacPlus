import 'package:brainiac_plus/core/browser/browser_backend.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('motore del browser', () {
    test('un valore ammesso resta com\'è', () {
      expect(
        browserBackendOrDefault('chromeDevtools'),
        kBrowserBackendChromeDevtools,
      );
      expect(browserBackendOrDefault('playwright'), kBrowserBackendPlaywright);
    });

    test('assente, sconosciuto o non testo: Playwright, senza errore', () {
      expect(browserBackendOrDefault(null), kBrowserBackendPlaywright);
      expect(browserBackendOrDefault('firefox'), kBrowserBackendPlaywright);
      expect(browserBackendOrDefault(42), kBrowserBackendPlaywright);
    });

    test('i default delle impostazioni: Playwright, script spenti', () {
      const s = BrowserBackendSettings();
      expect(s.backend, kBrowserBackendPlaywright);
      expect(s.allowScripts, isFalse);
      expect(
        const BrowserBackendSettings(backend: kBrowserBackendChromeDevtools),
        isNot(s),
      );
      expect(const BrowserBackendSettings(), s);
    });
  });

  group('scelte del Chrome di BrainiacPlus', () {
    test('i default: ricerca automatica, finestra, porta libera, telemetria '
        'spenta', () {
      const s = BrowserBackendSettings();
      expect(s.executablePath, '');
      expect(s.headless, isFalse);
      expect(s.debugPort, 0);
      expect(s.profileName, 'profilo');
      expect(s.telemetryOff, isTrue);
    });

    test('ogni campo conta nell\'uguaglianza', () {
      const base = BrowserBackendSettings();
      expect(const BrowserBackendSettings(headless: true), isNot(base));
      expect(const BrowserBackendSettings(debugPort: 9333), isNot(base));
      expect(const BrowserBackendSettings(profileName: 'altro'), isNot(base));
      expect(const BrowserBackendSettings(executablePath: '/x'), isNot(base));
      expect(const BrowserBackendSettings(telemetryOff: false), isNot(base));
    });

    test('il profilo: un nome valido resta, il resto è il default', () {
      expect(browserProfileNameOrDefault('mario-gmail-com'), 'mario-gmail-com');
      expect(browserProfileNameOrDefault('Mario'), 'profilo');
      expect(browserProfileNameOrDefault(''), 'profilo');
      expect(browserProfileNameOrDefault(null), 'profilo');
    });

    test('la porta: 1-65535 o 0, mai altro', () {
      expect(browserDebugPortOrDefault(9333), 9333);
      expect(browserDebugPortOrDefault(0), 0);
      expect(browserDebugPortOrDefault(-1), 0);
      expect(browserDebugPortOrDefault(65536), 0);
      expect(browserDebugPortOrDefault('9333'), 0);
    });

    test('il percorso del binario: spazi tolti, non testo vuoto', () {
      expect(browserExecutablePathOrDefault('  /usr/bin/x  '), '/usr/bin/x');
      expect(browserExecutablePathOrDefault(null), '');
      expect(browserExecutablePathOrDefault(7), '');
    });
  });
}
