import 'browser_choice.dart';

/// Il motore del browser dello strumento `browser` (scelta personale, in
/// Impostazioni → Strumenti → Browser). Dart puro: lo leggono le
/// impostazioni, il collegamento e i test senza portarsi dietro Flutter.
///
/// Playwright è il default di sempre (`@playwright/mcp`). Chrome DevTools è
/// l'alternativa di Google (`chrome-devtools-mcp`): nomi di strumenti e
/// argomenti diversi, tradotti in `browserRequestFor`.
const kBrowserBackendPlaywright = 'playwright';
const kBrowserBackendChromeDevtools = 'chromeDevtools';

/// Il tetto dello snapshot di Playwright, in secondi (DEV B+, 2026-11-23).
///
/// Playwright cerca il documento di ogni iframe della pagina e riprova fino
/// al tetto della chiamata; `browser_snapshot` non ne passa uno, quindi
/// valeva il default di Playwright, 30 s. Un iframe `loading="lazy"` fuori
/// dalla vista non si carica finché la pagina non scorre fino a lui: su
/// club.example ogni lettura durava 30,0 s. Una pagina normale risponde in
/// millisecondi, quindi 8 s sono già un margine largo. Si dà come tetto di
/// default delle pagine del motore (`--init-page`): le azioni del motore
/// (5 s), la navigazione (60 s) e gli script di BrainiacPlus hanno tetti
/// loro, quindi cambia solo lo snapshot.
const kPlaywrightSnapshotSeconds = 8;

/// [kPlaywrightSnapshotSeconds] come durata.
const kPlaywrightSnapshotTimeout = Duration(
  seconds: kPlaywrightSnapshotSeconds,
);

/// I valori ammessi, nell'ordine in cui la sezione li mostra.
const kBrowserBackends = [
  kBrowserBackendPlaywright,
  kBrowserBackendChromeDevtools,
];

/// Un valore sconosciuto (una build più nuova, un file rovinato) torna il
/// default: il motore di sempre, mai un errore al caricamento.
String browserBackendOrDefault(Object? raw) =>
    raw is String && kBrowserBackends.contains(raw)
    ? raw
    : kBrowserBackendPlaywright;

/// Il profilo del Chrome di BrainiacPlus di default (come `kBrowserFallbackChoice`).
const kBrowserDefaultProfileName = 'profilo';

/// Un percorso del binario scelto a mano: testo pulito, vuoto = automatico.
String browserExecutablePathOrDefault(Object? raw) =>
    raw is String ? raw.trim() : '';

/// Un nome di profilo valido (come un id di `BrainiacChrome`), o il default.
String browserProfileNameOrDefault(Object? raw) =>
    raw is String && BrainiacChrome.isValidId(raw)
    ? raw
    : kBrowserDefaultProfileName;

/// Una porta di debug fissa tra 1 e 65535, o 0 = la sceglie Chrome.
int browserDebugPortOrDefault(Object? raw) {
  if (raw is! int) return 0;
  return raw >= 1 && raw <= 65535 ? raw : 0;
}

/// Le scelte del browser che il collegamento legge a ogni apertura.
class BrowserBackendSettings {
  /// [kBrowserBackendPlaywright] o [kBrowserBackendChromeDevtools].
  final String backend;

  /// Solo Chrome DevTools: se la pagina e il modello possono far girare
  /// JavaScript con `evaluate_script`. Spento di default; acceso toglie il
  /// flag `--no-javascript-evaluation`.
  final bool allowScripts;

  /// Il binario di Chrome scelto a mano; vuoto = si cerca da soli.
  final String executablePath;

  /// Chrome senza finestra. Spento di default.
  final bool headless;

  /// Porta di debug fissa; 0 = la sceglie Chrome.
  final int debugPort;

  /// Il profilo del Chrome di BrainiacPlus di default.
  final String profileName;

  /// Acceso di default: telemetria e statistiche di Chrome spente.
  final bool telemetryOff;

  const BrowserBackendSettings({
    this.backend = kBrowserBackendPlaywright,
    this.allowScripts = false,
    this.executablePath = '',
    this.headless = false,
    this.debugPort = 0,
    this.profileName = kBrowserDefaultProfileName,
    this.telemetryOff = true,
  });

  @override
  bool operator ==(Object other) =>
      other is BrowserBackendSettings &&
      other.backend == backend &&
      other.allowScripts == allowScripts &&
      other.executablePath == executablePath &&
      other.headless == headless &&
      other.debugPort == debugPort &&
      other.profileName == profileName &&
      other.telemetryOff == telemetryOff;

  @override
  int get hashCode => Object.hash(
    backend,
    allowScripts,
    executablePath,
    headless,
    debugPort,
    profileName,
    telemetryOff,
  );
}
