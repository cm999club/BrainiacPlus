import 'dart:convert';
import 'dart:io';

import '../platform/user_home.dart';
import 'browser_choice.dart';
import 'chrome_profiles.dart';
import 'dedicated_chrome.dart';
import 'everyday_chrome.dart';

/// A che punto è il collegamento fra l'agente e il Chrome della persona.
enum ChromeLinkState {
  /// Chrome non è installato.
  missing,

  /// Il debug remoto è spento: la persona lo accende una volta sola.
  off,

  /// Il debug remoto è acceso ma Chrome è chiuso: basta aprirlo.
  asleep,

  /// Chrome è aperto e risponde.
  ready;

  /// L'agente può usarlo senza che la persona accenda niente.
  bool get linked => this == asleep || this == ready;
}

/// Il Chrome di tutti i giorni visto da BrainiacPlus (spec 2026-12-30
/// browser-own-chrome): trovarlo, aprirlo nel profilo scelto, sapere se
/// l'agente ci si può collegare e aspettare che lo sia. Dart puro, uguale
/// su Linux, macOS e Windows.
///
/// L'interruttore di `chrome://inspect/#remote-debugging` resta acceso fra
/// un avvio e l'altro (`devtools.remote_debugging.user-enabled` in
/// `Local State`): dopo la prima volta basta avviare Chrome. Provato con un
/// Chrome 159 vero su Linux.
class EverydayLink {
  /// La home della persona; null = quella vera.
  final String? home;

  /// `Platform.operatingSystem`; null = questa macchina.
  final String? platform;

  /// L'ambiente e il PATH dove cercare Chrome; null = quelli veri.
  final Map<String, String>? env;
  final String? searchPath;

  /// Avvia un programma, senza aspettarlo. Nei test, finto.
  final Future<void> Function(String executable, List<String> args)? spawn;

  /// Prova la porta di Chrome. Nei test, finta.
  final PortProbe probe;

  const EverydayLink({
    this.home,
    this.platform,
    this.env,
    this.searchPath,
    this.spawn,
    this.probe = loopbackPortOpen,
  });

  String get _home => home ?? userHomeDir() ?? '';
  String get _platform => platform ?? Platform.operatingSystem;
  Map<String, String> get _env => env ?? Platform.environment;

  ChromeProfiles get _profiles =>
      ChromeProfiles(home: _home, platform: _platform);

  DedicatedChrome _finder(ChromeFlavor flavor) => DedicatedChrome(
    home: _home,
    searchPath: searchPath,
    platform: _platform,
    env: _env,
    candidates: candidates(flavor, platform: _platform, env: _env),
    spawn: spawn,
  );

  /// I binari da provare per [flavor]: un profilo di Chromium non si apre
  /// con Google Chrome, né il contrario.
  static List<String> candidates(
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

  /// Il programma di [flavor]; null se non è installato.
  String? executable(ChromeFlavor flavor) => _finder(flavor).findExecutable();

  /// I browser installati, nell'ordine in cui si mostrano.
  Set<ChromeFlavor> installed() => {
    for (final f in ChromeFlavor.values)
      if (executable(f) != null) f,
  };

  /// Apre [choice]: Chrome chiuso parte, Chrome già aperto fa una finestra
  /// nuova in quel profilo. Lancia [DedicatedChromeException] con una frase
  /// per la persona se il programma non c'è.
  Future<void> open(EverydayChrome choice) async {
    final finder = _finder(choice.flavor);
    final exe = finder.findExecutable();
    if (exe == null) {
      throw DedicatedChromeException(
        '${choice.flavor.label} non è installato su questo computer.',
      );
    }
    await finder.spawn(exe, ['--profile-directory=${choice.directory}']);
  }

  /// `Local State` di [flavor]; una mappa vuota se non si legge.
  Map<Object?, Object?> _localState(ChromeFlavor flavor) {
    try {
      final json = jsonDecode(
        _profiles.localStateFile(flavor).readAsStringSync(),
      );
      return json is Map ? json : const {};
    } on FileSystemException {
      return const {};
    } on FormatException {
      return const {};
    }
  }

  static Object? _at(Object? json, List<String> path) {
    for (final key in path) {
      if (json is! Map) return null;
      json = json[key];
    }
    return json;
  }

  /// Vero se la persona ha acceso il debug remoto in [flavor].
  bool switchedOn(ChromeFlavor flavor) =>
      _at(_localState(flavor), const [
        'devtools',
        'remote_debugging',
        'user-enabled',
      ]) ==
      true;

  Future<Uri> _endpoint(ChromeFlavor flavor) =>
      everydayChromeEndpoint(_home, flavor, probe: probe, platform: _platform);

  /// Com'è il collegamento adesso. Guarda i file di Chrome e se la porta
  /// accetta: non apre il WebSocket, quindi Chrome non chiede niente.
  Future<ChromeLinkState> state(ChromeFlavor flavor) async {
    try {
      await _endpoint(flavor);
      return ChromeLinkState.ready;
    } on EverydayChromeUnavailable {
      if (executable(flavor) == null) return ChromeLinkState.missing;
      return switchedOn(flavor) ? ChromeLinkState.asleep : ChromeLinkState.off;
    }
  }

  /// L'indirizzo del Chrome di [choice], aperto se serve ed entro [patience],
  /// con davanti il profilo scelto: le schede nuove di chi si collega nascono
  /// nell'ultimo profilo usato.
  ///
  /// Lancia [EverydayChromeUnavailable] se il debug remoto è spento, o
  /// [DedicatedChromeException] se Chrome non c'è.
  Future<Uri> connect(
    EverydayChrome choice, {
    Duration patience = const Duration(seconds: 20),
    Duration step = const Duration(milliseconds: 300),
    Duration settle = const Duration(milliseconds: 1200),
  }) async {
    final flavor = choice.flavor;
    if (await state(flavor) == ChromeLinkState.asleep) {
      await open(choice);
      final end = DateTime.now().add(patience);
      while (await state(flavor) != ChromeLinkState.ready &&
          DateTime.now().isBefore(end)) {
        await Future<void>.delayed(step);
      }
      return _endpoint(flavor);
    }
    final endpoint = await _endpoint(flavor);
    final last = _at(_localState(flavor), const ['profile', 'last_used']);
    // Un Chrome appena nato non l'ha ancora scritto: si porta davanti.
    if (last != choice.directory) {
      await open(choice);
      await Future<void>.delayed(settle);
    }
    return endpoint;
  }
}
