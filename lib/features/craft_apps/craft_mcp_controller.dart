import 'dart:async';
import 'dart:developer' show log;
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dashboard/controllers/projects_provider.dart'
    show effectiveProjectRoots;
import '../settings/providers/extended_settings_provider.dart';
import 'craft_appimage_cli.dart';
import 'craft_mcp.dart';
import 'craft_suite.dart';
import 'craft_suite_provider.dart';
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
  if (!read(extendedSettingsProvider.notifier).isLoaded) {
    throw StateError(
      'le impostazioni non sono ancora caricate, riprova tra un attimo',
    );
  }
  final launch = enabled
      ? await _launchOf(read, app, home: home ?? _home())
      : null;
  // Letta dopo l'attesa: intanto un altro interruttore può averla cambiata.
  final settings = read(extendedSettingsProvider);
  final current = settings.mcpServers;
  final roots = effectiveProjectRoots(
    home: home ?? _home(),
    extra: settings.projectRoots,
  );
  final result = withCraftServer(
    current,
    app,
    enabled,
    roots,
    launch: launch ?? const CraftLaunch.flatpak(),
  );
  // Salva solo se la lista è cambiata: una lista nuova ma uguale
  // riavvierebbe il giro di connessione dei server per niente.
  if (!listEquals(result.servers, current)) {
    await read(
      extendedSettingsProvider.notifier,
    ).setSettings(settings.copyWith(mcpServers: result.servers));
  }
  return result.clash ? [app.id] : const [];
}

/// Come si avvia oggi [app]: dalla sua AppImage se il Launcher l'ha
/// installata così, altrimenti dal Flatpak (anche quando non si sa).
Future<CraftLaunch?> _launchOf(
  T Function<T>(ProviderListenable<T>) read,
  CraftApp app, {
  required String home,
}) async {
  if (!read(craftSuiteProvider).loaded) {
    await read(craftSuiteProvider.notifier).refresh();
  }
  final install = read(craftSuiteProvider).installed[app.id];
  if (install == null) return null;
  return install.kind == CraftInstallKind.appImage && install.path != null
      ? read(craftAppImageCliProvider)(home).prepare(app, install)
      : CraftLaunch.flatpak(version: install.version);
}

/// Dalla home all'attrezzo che tira la riga di comando fuori dalle
/// AppImage: qui per i test.
final craftAppImageCliProvider = Provider<CraftAppImageCli Function(String)>(
  (ref) =>
      (home) => CraftAppImageCli(home: home),
);

/// Tiene i server della suite allineati a quello che c'è: quando il Launcher
/// aggiorna un'app o la passa da Flatpak ad AppImage il suo server si rifà
/// (così anche un server acceso con una versione vecchia dell'app prende il
/// preset di oggi), e lo stesso alle radici dei progetti: quando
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
  // Dopo la notifica, come sotto.
  void sync({bool installedOnly = false}) => unawaited(
    Future.microtask(
      () => _syncRoots(ref.read, home: _home(), installedOnly: installedOnly),
    ).catchError(_logSyncFailure),
  );
  // Le app installate si leggono da sole solo se un server della suite c'è:
  // chi non usa ArtCraft non avvia flatpak.
  ref.listen<bool>(
    extendedSettingsProvider.select((s) => s.mcpServers.any(isCraftServer)),
    (_, any) {
      if (!any || ref.read(craftSuiteProvider).loaded) return;
      unawaited(
        Future.microtask(() => ref.read(craftSuiteProvider.notifier).refresh()),
      );
    },
    fireImmediately: true,
  );
  ref.listen<Map<String, CraftInstall>?>(
    craftSuiteProvider.select((s) => s.loaded ? s.installed : null),
    (_, installed) {
      if (installed != null) sync(installedOnly: true);
    },
  );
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
      sync();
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
/// lista è cambiata. Con [installedOnly] solo quelli delle app che ci sono.
Future<void> _syncRoots(
  T Function<T>(ProviderListenable<T>) read, {
  required String home,
  bool installedOnly = false,
}) async {
  if (!read(extendedSettingsProvider.notifier).isLoaded) return;
  final launches = <String, CraftLaunch>{};
  for (final server in read(extendedSettingsProvider).mcpServers) {
    if (!server.enabled || !isCraftServer(server)) continue;
    final app = craftAppById(server.name)!;
    try {
      if (await _launchOf(read, app, home: home) case final launch?) {
        launches[app.id] = launch;
      }
    } on StateError catch (e, st) {
      // Un'app che non si lascia preparare non ferma le altre.
      _logSyncFailure(e, st);
    }
  }
  final settings = read(extendedSettingsProvider);
  final current = settings.mcpServers;
  final roots = effectiveProjectRoots(home: home, extra: settings.projectRoots);
  final rebuilt = rebuildCraftServers(
    current,
    roots,
    launches: launches,
    launchedOnly: installedOnly,
  );
  if (listEquals(rebuilt, current)) return;
  await read(
    extendedSettingsProvider.notifier,
  ).setSettings(settings.copyWith(mcpServers: rebuilt));
}
