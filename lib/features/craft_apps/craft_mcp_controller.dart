import 'dart:async';
import 'dart:developer' show log;
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dashboard/controllers/projects_provider.dart'
    show effectiveProjectRoots;
import '../settings/providers/extended_settings_provider.dart';
import 'craft_mcp.dart';
import 'craft_suite.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Accende o spegne il server MCP di un'app della suite («Usa con
/// l'agente») e salva la lista dei server nelle impostazioni.
///
/// Prende un `read` (`WidgetRef.read` dalla pagina, `ProviderContainer.read`
/// nei test), come `listCraftAppsForAgent`. Le radici sono quelle della
/// scansione dei progetti ([effectiveProjectRoots]); [home] c'è per i test,
/// di norma è la HOME vera.
///
/// Tocca solo il server di [appId] ([withCraftServer]): ogni altro server
/// della suite, anche uno spento in Impostazioni, resta com'è, fiducia
/// compresa.
///
/// Restituisce i conflitti: l'id di un'app che non si è potuta accendere
/// perché un server dell'utente porta già quel nome (e resta com'è).
///
/// Lancia [ArgumentError] per un id che non è un'app della suite con un
/// server MCP (il launcher, un nome ignoto), e [StateError] finché le
/// impostazioni non sono lette dal disco: la lista sarebbe fatta dai valori
/// di default, e salvarla cancellerebbe i server dell'utente.
Future<List<String>> setCraftAgentEnabled(
  T Function<T>(ProviderListenable<T>) read,
  String appId,
  bool enabled, {
  String? home,
}) async {
  final app = craftAppById(appId);
  if (app == null || app.mcp == null) {
    throw ArgumentError.value(
      appId,
      'appId',
      'non è un\'app della suite con un server MCP',
    );
  }
  final settings = read(extendedSettingsProvider);
  if (!read(extendedSettingsProvider.notifier).isLoaded) {
    throw StateError(
      'le impostazioni non sono ancora caricate, riprova tra un attimo',
    );
  }
  final current = settings.mcpServers;
  final roots = effectiveProjectRoots(
    home: home ?? _home(),
    extra: settings.projectRoots,
  );
  final result = withCraftServer(current, app, enabled, roots);
  // Salva solo se la lista è cambiata: una lista nuova ma uguale
  // riavvierebbe il giro di connessione dei server per niente.
  if (!listEquals(result.servers, current)) {
    await read(
      extendedSettingsProvider.notifier,
    ).setSettings(settings.copyWith(mcpServers: result.servers));
  }
  return result.clash ? [app.id] : const [];
}

/// Tiene i server della suite allineati alle radici dei progetti: quando
/// l'utente aggiunge o toglie una cartella, i `--filesystem` (e l'avviso
/// nelle descrizioni) di ogni server della suite si riscrivono. Senza, un'app
/// accesa prima continuerebbe a vedere solo le cartelle di allora, e un file
/// salvato nella nuova si perderebbe nel sandbox.
///
/// Rifà i server della suite dal preset ([rebuildCraftServers]: argv e
/// avviso per le radici nuove, allowlist, timeout ed env del preset), ma non
/// accende, non spegne e non toglie nessun server, e tiene la fiducia data.
/// Quello è compito dell'interruttore della pagina.
///
/// Vive finché qualcuno la guarda: la shell della dashboard, l'unico widget
/// vivo su tutte le schede. Le radici sono la HOME vera, come la scansione.
final craftMcpRootsSyncProvider = Provider<void>((ref) {
  ref.listen<List<String>>(
    extendedSettingsProvider.select((s) => s.projectRoots),
    (previous, next) {
      // Leggere le impostazioni dal disco cambia l'istanza della lista, e se
      // sul disco le radici erano altre anche il suo valore: non è l'utente
      // che le ha cambiate, e i server salvati hanno già le loro. Il
      // controller imposta lo stato prima di dirsi caricato.
      if (!ref.read(extendedSettingsProvider.notifier).isLoaded) return;
      // Una lista nuova con le stesse radici non cambia niente.
      if (previous != null && listEquals(previous, next)) return;
      if (!ref.read(extendedSettingsProvider).mcpServers.any(isCraftServer)) {
        return;
      }
      // Dopo la notifica, non dentro: un salvataggio durante l'avviso dello
      // stesso provider farebbe arrivare ai listener successivi lo stato
      // vecchio dopo quello nuovo. Staccato, quindi il suo errore va preso
      // qui: nessuno lo aspetta, e non c'è una pagina a cui dirlo.
      unawaited(
        Future.microtask(
          () => _syncRoots(ref.read, home: _home()),
        ).catchError(_logSyncFailure),
      );
    },
  );
});

void _logSyncFailure(Object error, StackTrace stackTrace) => log(
  'riscrittura dei server della suite non salvata',
  name: 'craft_apps',
  error: error,
  stackTrace: stackTrace,
);

String _home() => userHomeDir() ?? Directory.current.path;

/// Riscrive i server della suite per le radici di oggi e salva, ma solo se la
/// lista è cambiata.
Future<void> _syncRoots(
  T Function<T>(ProviderListenable<T>) read, {
  required String home,
}) async {
  final settings = read(extendedSettingsProvider);
  final current = settings.mcpServers;
  final roots = effectiveProjectRoots(home: home, extra: settings.projectRoots);
  final rebuilt = rebuildCraftServers(current, roots);
  if (listEquals(rebuilt, current)) return;
  await read(
    extendedSettingsProvider.notifier,
  ).setSettings(settings.copyWith(mcpServers: rebuilt));
}
