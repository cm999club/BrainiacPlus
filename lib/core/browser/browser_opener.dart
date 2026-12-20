import 'dart:io';

import 'browser_choice.dart';
import 'chrome_profiles.dart';
import 'dedicated_chrome.dart';

/// Apre a mano, per la persona, il browser che ha scelto dal globo della
/// chat (spec 2026-12-20 browser-picker): la finestra di BrainiacPlus
/// accanto alla chat, il suo Chrome nel profilo scelto o un Chrome di
/// BrainiacPlus. Dart puro: la finestra web la apre chi chiama
/// ([openWebview]), Chrome lo avvia [chrome].
class BrowserOpener {
  /// Apre la finestra di BrainiacPlus accanto alla chat.
  final Future<void> Function() openWebview;

  /// Trova e avvia Chrome; nei test uno con `spawn` e `candidates` finti.
  final DedicatedChrome chrome;

  BrowserOpener({required this.openWebview, DedicatedChrome? chrome})
    : chrome = chrome ?? DedicatedChrome();

  /// I binari da provare per il Chrome di tutti i giorni di [flavor]: un
  /// profilo di Chromium non si apre con Google Chrome, né il contrario.
  ///
  /// Su macOS e Windows sono i posti standard dell'installazione, presi da
  /// [chromeCandidates] (prima c'erano solo i nomi di Linux, e su un Mac il
  /// Chrome di tutti i giorni risultava «non installato»).
  static List<String> everydayCandidates(
    ChromeFlavor flavor, {
    String platform = 'linux',
    Map<String, String> env = const {},
  }) {
    if (platform == 'macos' || platform == 'windows') {
      final wanted = switch (flavor) {
        ChromeFlavor.chrome => 'google',
        ChromeFlavor.chromium => 'chromium',
      };
      return [
        for (final c in chromeCandidates(platform, env))
          if (c.toLowerCase().contains(wanted)) c,
        if (platform == 'windows' &&
            flavor == ChromeFlavor.chromium &&
            (env['LOCALAPPDATA'] ?? '').isNotEmpty)
          '${env['LOCALAPPDATA']}\\Chromium\\Application\\chrome.exe',
      ];
    }
    return switch (flavor) {
      ChromeFlavor.chrome => const [
        'google-chrome',
        'google-chrome-stable',
        '/opt/google/chrome/chrome',
      ],
      ChromeFlavor.chromium => const [
        'chromium',
        'chromium-browser',
        '/usr/bin/chromium',
      ],
    };
  }

  /// Apre [choice]. Lancia [DedicatedChromeException] con una frase per la
  /// persona se Chrome non c'è o non parte.
  Future<void> open(BrowserChoice choice) async {
    switch (choice) {
      case AppWebviewChoice():
        await openWebview();
      case BrainiacChrome(:final profileId):
        // Lo stesso Chrome che guida l'agente: già aperto si riusa.
        await chrome.ensureRunning(profileId);
      case EverydayChrome(:final flavor, :final directory):
        final exe = DedicatedChrome(
          home: chrome.home,
          searchPath: chrome.searchPath,
          platform: chrome.platform,
          env: chrome.env,
          candidates: everydayCandidates(
            flavor,
            platform: chrome.platform ?? Platform.operatingSystem,
            env: chrome.env ?? Platform.environment,
          ),
        ).findExecutable();
        if (exe == null) {
          throw DedicatedChromeException(
            '${flavor.label} non è installato su questo computer.',
          );
        }
        // Con Chrome già aperto apre una finestra nuova in quel profilo.
        await chrome.spawn(exe, ['--profile-directory=$directory']);
    }
  }
}
