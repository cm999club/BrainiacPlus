import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/dedicated_chrome.dart';
import 'package:brainiac_plus/core/browser/everyday_chrome.dart';
import 'package:brainiac_plus/core/browser/everyday_link.dart';
import 'package:flutter_test/flutter_test.dart';

const _mine = EverydayChrome(flavor: ChromeFlavor.chrome, directory: 'Default');

void main() {
  late Directory dir;
  final spawned = <(String, List<String>)>[];
  setUp(() {
    dir = Directory.systemTemp.createTempSync('link');
    spawned.clear();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Un finto `google-chrome` eseguibile in una cartella del PATH.
  String fakeBin(String name) {
    final f = File('${dir.path}/$name')..writeAsStringSync('#!/bin/sh\n');
    Process.runSync('chmod', ['+x', f.path]);
    return f.path;
  }

  /// `Local State` com'è in Chrome.
  void localState({bool? on, String? lastUsed}) {
    final f = ChromeProfiles(
      home: dir.path,
      platform: 'linux',
    ).localStateFile(ChromeFlavor.chrome);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(
      jsonEncode({
        'devtools': {
          'remote_debugging': {'user-enabled': ?on},
        },
        'profile': {'last_used': ?lastUsed},
      }),
    );
  }

  /// La porta che Chrome scrive quando parte col debug remoto acceso.
  void port() =>
      (everydayActivePortFile(dir.path, ChromeFlavor.chrome, platform: 'linux')
            ..parent.createSync(recursive: true))
          .writeAsStringSync('9333\n/devtools/browser/ab\n');

  EverydayLink link({
    void Function()? onSpawn,
    bool Function()? open,
    String platform = 'linux',
  }) => EverydayLink(
    home: dir.path,
    platform: platform,
    env: const {},
    searchPath: dir.path,
    spawn: (e, a) async {
      spawned.add((e, a));
      onSpawn?.call();
    },
    probe: (_) async => open?.call() ?? true,
  );

  group('aprirlo', () {
    test('parte nel profilo scelto', () async {
      final exe = fakeBin('google-chrome');
      await link().open(
        const EverydayChrome(
          flavor: ChromeFlavor.chrome,
          directory: 'Profile 1',
        ),
      );
      expect(spawned.single.$1, exe);
      expect(spawned.single.$2, ['--profile-directory=Profile 1']);
    });

    test('un profilo di Chromium non si apre con Chrome', () async {
      fakeBin('google-chrome');
      // Percorsi interi del Mac: su Linux un Chromium in /usr/bin della
      // macchina che prova risponderebbe davvero.
      await expectLater(
        link(platform: 'macos').open(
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
      expect(spawned, isEmpty);
    });
  });

  group('a che punto è', () {
    test('senza Chrome: manca', () async {
      expect(
        await link(platform: 'macos').state(ChromeFlavor.chrome),
        ChromeLinkState.missing,
      );
    });

    test('mai acceso, o spento: da collegare', () async {
      fakeBin('google-chrome');
      expect(await link().state(ChromeFlavor.chrome), ChromeLinkState.off);
      localState(on: false);
      expect(await link().state(ChromeFlavor.chrome), ChromeLinkState.off);
      expect(ChromeLinkState.off.linked, isFalse);
    });

    test('acceso con Chrome chiuso: basta aprirlo', () async {
      fakeBin('google-chrome');
      localState(on: true);
      expect(await link().state(ChromeFlavor.chrome), ChromeLinkState.asleep);
      // Un file della porta rimasto da prima, e nessuno che risponde.
      port();
      expect(
        await link(open: () => false).state(ChromeFlavor.chrome),
        ChromeLinkState.asleep,
      );
      expect(ChromeLinkState.asleep.linked, isTrue);
    });

    test('acceso e aperto: pronto', () async {
      fakeBin('google-chrome');
      port();
      expect(await link().state(ChromeFlavor.chrome), ChromeLinkState.ready);
    });

    test('un Local State rovinato vale come spento', () async {
      fakeBin('google-chrome');
      localState(on: true);
      ChromeProfiles(
        home: dir.path,
        platform: 'linux',
      ).localStateFile(ChromeFlavor.chrome).writeAsStringSync('{rotto');
      expect(link().switchedOn(ChromeFlavor.chrome), isFalse);
    });
  });

  group('collegarsi', () {
    Future<Uri> connect(EverydayLink l, [EverydayChrome choice = _mine]) =>
        l.connect(
          choice,
          patience: const Duration(milliseconds: 200),
          step: const Duration(milliseconds: 5),
          settle: Duration.zero,
        );
    final address = Uri.parse('ws://127.0.0.1:9333/devtools/browser/ab');

    test('chiuso: lo apre e aspetta che risponda', () async {
      fakeBin('google-chrome');
      localState(on: true);
      expect(await connect(link(onSpawn: port)), address);
      expect(spawned.single.$2, ['--profile-directory=Default']);
    });

    test('si apre ma non risponde: lo dice, non aspetta per sempre', () async {
      fakeBin('google-chrome');
      localState(on: true);
      await expectLater(
        connect(link()),
        throwsA(isA<EverydayChromeUnavailable>()),
      );
    });

    test('spento: non apre niente e dice come si accende', () async {
      fakeBin('google-chrome');
      await expectLater(
        connect(link()),
        throwsA(
          isA<EverydayChromeUnavailable>().having(
            (e) => e.message,
            'message',
            contains(kRemoteDebuggingPage),
          ),
        ),
      );
      expect(spawned, isEmpty);
    });

    test('aperto su un altro profilo: prima porta davanti quello scelto, '
        'dove nascono le schede nuove', () async {
      fakeBin('google-chrome');
      localState(on: true, lastUsed: 'Profile 3');
      port();
      expect(await connect(link()), address);
      expect(spawned.single.$2, ['--profile-directory=Default']);
    });

    test('aperto sul profilo giusto: nessuna finestra in più', () async {
      fakeBin('google-chrome');
      localState(on: true, lastUsed: 'Default');
      port();
      expect(await connect(link()), address);
      expect(spawned, isEmpty);
    });
  });

  test('macOS: Chrome è in /Applications', () {
    expect(EverydayLink.candidates(ChromeFlavor.chrome, platform: 'macos'), [
      '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    ]);
    expect(EverydayLink.candidates(ChromeFlavor.chromium, platform: 'macos'), [
      '/Applications/Chromium.app/Contents/MacOS/Chromium',
    ]);
  });

  test('Windows: chrome.exe sotto Program Files, mai Edge', () {
    final c = EverydayLink.candidates(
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
      EverydayLink.candidates(
        ChromeFlavor.chromium,
        platform: 'windows',
        env: const {'LOCALAPPDATA': r'C:\Users\x\AppData\Local'},
      ),
      [r'C:\Users\x\AppData\Local\Chromium\Application\chrome.exe'],
    );
  });

  test('Linux: i nomi nel PATH', () {
    expect(EverydayLink.candidates(ChromeFlavor.chrome), [
      'google-chrome',
      'google-chrome-stable',
      '/opt/google/chrome/chrome',
    ]);
  });
}
