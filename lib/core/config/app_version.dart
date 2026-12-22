/// La versione dell'app, da una fonte sola: `version:` in pubspec.yaml.
///
/// Il tool di Flutter (dalla 3.50) passa a ogni build, run e test le due
/// metà di `version:` come define di compilazione, e l'SDK le espone come
/// `appBuildName` / `appBuildNumber` in `package:flutter/services.dart`.
/// Qui si leggono **le stesse due define senza importare Flutter**: questo
/// file lo leggono anche `metrics_registry.dart` e `mcp_client.dart`, che
/// sono Dart puro e devono restarlo. Che le costanti qui sotto valgano
/// quanto quelle dell'SDK, e quanto il pubspec, lo fissa
/// `test/core/config/app_version_test.dart`.
///
/// Il ripiego conta solo dove il tool di Flutter non c'è (`dart run`,
/// `dart compile`): lì le define mancano. È l'unico altro posto da
/// aggiornare quando cambia `version:`, e lo stesso test fallisce se resta
/// indietro.
///
/// I due nomi sono riservati al tool: metterli nell'ambiente o in
/// `--dart-define` lo fa uscire con errore. Per cambiare versione si cambia
/// il pubspec (o `--build-name` / `--build-number` su `flutter build`).
library;

/// Quello che [kAppVersion] vale senza il tool di Flutter.
const String kAppVersionFallback = '2.2.1';

/// Quello che [kAppBuildNumber] vale senza il tool di Flutter.
const String kAppBuildNumberFallback = '24';

/// La parte di `version:` prima del `+` («2.0.0»): quella che dicono
/// Impostazioni → Sistema, `brainiacplus_build_info` su `/metrics` e
/// `clientInfo` nell'handshake MCP.
const String kAppVersion = bool.hasEnvironment('FLUTTER_BUILD_NAME')
    ? String.fromEnvironment('FLUTTER_BUILD_NAME')
    : kAppVersionFallback;

/// La parte di `version:` dopo il `+` («1»). Oggi nessuna schermata la
/// mostra: finché il pubspec non cambia a ogni build non distingue una
/// build vecchia da una nuova.
const String kAppBuildNumber = bool.hasEnvironment('FLUTTER_BUILD_NUMBER')
    ? String.fromEnvironment('FLUTTER_BUILD_NUMBER')
    : kAppBuildNumberFallback;

/// Il commit pubblico da cui è costruito il pacchetto (40 cifre hex), dato da
/// `tool/packaging/linux/build-in-docker.sh` e dal workflow `beta-release`;
/// vuoto per una build a mano. Serve a dire cosa ha il main in più.
const String kAppCommit = String.fromEnvironment('BRAINIAC_COMMIT');
