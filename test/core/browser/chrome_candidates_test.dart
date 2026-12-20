import 'dart:io';

import 'package:brainiac_plus/core/browser/dedicated_chrome.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('chromeCandidates', () {
    test('Linux: i nomi del PATH, poi i percorsi di installazione', () {
      expect(chromeCandidates('linux', const {}), [
        'google-chrome',
        'google-chrome-stable',
        'chromium',
        'chromium-browser',
        '/opt/google/chrome/chrome',
        '/usr/bin/chromium',
      ]);
    });

    test('macOS: le app in /Applications, Chrome per primo', () {
      final list = chromeCandidates('macos', const {});
      expect(list, [
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        '/Applications/Chromium.app/Contents/MacOS/Chromium',
        '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser',
        '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
      ]);
      expect(list.first, contains('Google Chrome.app'));
    });

    test('Windows: Chrome nelle tre cartelle, poi Edge', () {
      final list = chromeCandidates('windows', const {
        'ProgramFiles': r'C:\Program Files',
        'ProgramFiles(x86)': r'C:\Program Files (x86)',
        'LOCALAPPDATA': r'C:\Users\mario\AppData\Local',
      });
      expect(list, [
        r'C:\Program Files\Google\Chrome\Application\chrome.exe',
        r'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe',
        r'C:\Users\mario\AppData\Local\Google\Chrome\Application\chrome.exe',
        r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
        r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
      ]);
    });

    test('Windows senza variabili: nessuna voce, nessun percorso rotto', () {
      expect(chromeCandidates('windows', const {}), isEmpty);
      // Una variabile vuota non diventa «\Google\…» alla radice.
      expect(chromeCandidates('windows', const {'ProgramFiles': ''}), isEmpty);
    });

    test('un sistema senza elenco (Android, iOS): nessuna voce', () {
      expect(chromeCandidates('android', const {}), isEmpty);
      expect(chromeCandidates('ios', const {}), isEmpty);
    });
  });

  test('un sistema senza elenco: findExecutable dà null senza cercare', () {
    final root = Directory.systemTemp.createTempSync('chrome_cand');
    addTearDown(() => root.deleteSync(recursive: true));
    expect(
      DedicatedChrome(
        home: root.path,
        platform: 'android',
        env: const {},
      ).findExecutable(),
      isNull,
    );
  });
}
