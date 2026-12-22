import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/browser_opener.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/dedicated_chrome.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('opener'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Un finto `google-chrome` eseguibile in una cartella del PATH.
  String fakeBin(String name) {
    final f = File('${dir.path}/$name')..writeAsStringSync('#!/bin/sh\n');
    Process.runSync('chmod', ['+x', f.path]);
    return f.path;
  }

  test('la finestra di BrainiacPlus apre la finestra accanto', () async {
    var webview = 0;
    final opener = BrowserOpener(openWebview: () async => webview++);
    await opener.open(const AppWebviewChoice());
    expect(webview, 1);
  });

  test('il Chrome di tutti i giorni parte nel profilo scelto', () async {
    final exe = fakeBin('google-chrome');
    final spawned = <(String, List<String>)>[];
    final opener = BrowserOpener(
      openWebview: () async {},
      chrome: DedicatedChrome(
        platform: 'linux',
        searchPath: dir.path,
        env: const {},
        spawn: (e, a) async => spawned.add((e, a)),
      ),
    );
    await opener.open(
      const EverydayChrome(flavor: ChromeFlavor.chrome, directory: 'Profile 1'),
    );
    expect(spawned.single.$1, exe);
    expect(spawned.single.$2, ['--profile-directory=Profile 1']);
  });

  test('un profilo di Chromium non si apre con Chrome', () async {
    fakeBin('google-chrome');
    final opener = BrowserOpener(
      openWebview: () async {},
      chrome: DedicatedChrome(
        // Percorsi interi del Mac: su Linux un Chromium in /usr/bin della
        // macchina che prova risponderebbe davvero.
        platform: 'macos',
        searchPath: dir.path,
        env: const {},
        spawn: (_, _) async => fail('non deve partire'),
      ),
    );
    expect(
      () => opener.open(
        const EverydayChrome(
          flavor: ChromeFlavor.chromium,
          directory: 'Default',
        ),
      ),
      throwsA(
        isA<DedicatedChromeException>().having(
          (e) => e.message,
          'message',
          contains('Chromium'),
        ),
      ),
    );
  });

  test('il Chrome di BrainiacPlus si avvia col suo profilo', () async {
    final exe = fakeBin('chromium');
    final spawned = <List<String>>[];
    late DedicatedChrome chrome;
    chrome = DedicatedChrome(
      home: dir.path,
      platform: 'linux',
      searchPath: dir.path,
      env: const {},
      candidates: [exe],
      spawn: (_, args) async {
        spawned.add(args);
        File(
          '${chrome.userDataDir('profilo').path}/DevToolsActivePort',
        ).writeAsStringSync('9333\n/devtools/browser/x\n');
      },
      probe: (_) async => spawned.isNotEmpty,
    );
    final opener = BrowserOpener(openWebview: () async {}, chrome: chrome);
    await opener.open(const BrainiacChrome(profileId: 'profilo'));
    expect(
      spawned.single,
      contains('--user-data-dir=${dir.path}/.brainiac/browser/profilo'),
    );
  });

  test('macOS: il Chrome di tutti i giorni è in /Applications', () {
    expect(
      BrowserOpener.everydayCandidates(ChromeFlavor.chrome, platform: 'macos'),
      ['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'],
    );
    expect(
      BrowserOpener.everydayCandidates(
        ChromeFlavor.chromium,
        platform: 'macos',
      ),
      ['/Applications/Chromium.app/Contents/MacOS/Chromium'],
    );
  });

  test('Windows: chrome.exe sotto Program Files, mai Edge', () {
    final c = BrowserOpener.everydayCandidates(
      ChromeFlavor.chrome,
      platform: 'windows',
      env: const {
        'ProgramFiles': r'C:\Program Files',
        'LOCALAPPDATA': r'C:\Users\x\AppData\Local',
      },
    );
    expect(
      c,
      contains(r'C:\Program Files\Google\Chrome\Application\chrome.exe'),
    );
    expect(c.where((p) => p.contains('Edge')), isEmpty);
    expect(
      BrowserOpener.everydayCandidates(
        ChromeFlavor.chromium,
        platform: 'windows',
        env: const {'LOCALAPPDATA': r'C:\Users\x\AppData\Local'},
      ),
      [r'C:\Users\x\AppData\Local\Chromium\Application\chrome.exe'],
    );
  });

  test('Linux resta com\'era', () {
    expect(BrowserOpener.everydayCandidates(ChromeFlavor.chrome), [
      'google-chrome',
      'google-chrome-stable',
      '/opt/google/chrome/chrome',
    ]);
  });
}
