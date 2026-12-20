import 'dart:io';

import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/linux_desktop_integration.dart';
import '../services/macos_login_item.dart';
import '../../features/settings/providers/extended_settings_provider.dart';

final linuxDesktopIntegrationProvider = Provider<LinuxDesktopIntegration>(
  (ref) => LinuxDesktopIntegration(),
);

/// L'ultimo esito reale di sync() — null finché non è mai girato. La UI
/// legge questo, non l'impostazione: l'impostazione è ciò che l'utente ha
/// chiesto, questo è ciò che è successo davvero (vedi
/// LinuxDesktopIntegration per perché possono differire).
class LinuxAutostartController extends StateNotifier<LinuxAutostartResult?> {
  final LinuxDesktopIntegration _integration;
  final bool _isLinux;
  final MacLoginItem? _mac;
  final bool _isMac;

  /// Il nome passato a `--flavor`, null per la build normale. Iniettabile:
  /// `appFlavor` è una costante di compilazione, un test non la cambia.
  final String? Function() _flavor;

  LinuxAutostartController(
    this._integration, {
    bool? isLinux,
    MacLoginItem? mac,
    bool? isMac,
    String? Function()? flavor,
  }) : _mac = mac,
       _flavor = flavor ?? (() => appFlavor),
       // Stessa guardia di FLUTTER_TEST del ramo Linux: un test non scrive
       // un LaunchAgent vero.
       _isMac =
           isMac ??
           (Platform.isMacOS && Platform.environment['FLUTTER_TEST'] != 'true'),
       _isLinux =
           isLinux ??
           // FLUTTER_TEST=true è settato dal test runner stesso (verificato
           // empiricamente, non un'ipotesi): senza questo controllo, OGNI
           // widget test che monta DashboardScreen senza override scrive
           // DAVVERO un file in ~/.config/autostart/ sulla macchina che fa
           // girare i test — successo, verificato che è successo (il file
           // conteneva Exec="...flutter_tester").
           (Platform.isLinux && Platform.environment['FLUTTER_TEST'] != 'true'),
       super(null);

  void sync(bool desired) {
    // Su macOS l'avvio al login è un LaunchAgent; niente icona nel dock da
    // scrivere: la dà il bundle .app.
    final mac = _mac;
    if (_isMac && mac != null) {
      state = mac.sync(desired);
      return;
    }
    // L'autostart via .desktop è un concetto XDG/Linux: su Android non
    // c'è niente da riconciliare, e niente deve toccare il filesystem.
    if (!_isLinux) return;
    // Una build con `--flavor` (es. `flutter run -d linux --flavor dev`) vive
    // in build/linux/x64/<flavor>/…: se scrivesse le due voci col proprio
    // eseguibile, l'icona del dock e l'avvio al login passerebbero a lei, e
    // con l'interruttore spento cancellerebbe l'autostart dell'app
    // installata. Non tocca niente, e lo pubblica: restando null la riga di
    // stato direbbe «Verifica in corso…» per sempre.
    final flavor = _flavor();
    if (flavor != null) {
      state = LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.untouched,
        message:
            'Build «$flavor»: icona nel dock e avvio automatico restano '
            'come sono, questa build non li riscrive.',
      );
      return;
    }
    // Il launcher NON dipende dall'interruttore: è l'identità dell'app
    // nel desktop (icona e nome nel dock, voce nella griglia delle app).
    // Un suo fallimento non sparisce in silenzio: contamina l'esito
    // pubblicato, così la riga di stato nelle impostazioni lo dice — con
    // «Icona nel dock», non «Launcher», gergo inglese in una riga italiana.
    final launcher = _integration.syncLauncher();
    final autostart = _integration.sync(desired);
    state = launcher.failed
        ? LinuxAutostartResult(
            outcome: LinuxAutostartOutcome.failed,
            message: '${autostart.message} Icona nel dock: ${launcher.message}',
          )
        : autostart;
  }
}

final linuxAutostartControllerProvider =
    StateNotifierProvider<LinuxAutostartController, LinuxAutostartResult?>(
      (ref) => LinuxAutostartController(
        ref.watch(linuxDesktopIntegrationProvider),
        mac: Platform.isMacOS ? MacLoginItem.forThisUser() : null,
      ),
    );

/// Eager-init: stessa forma di automationSchedulerProvider — tenuto vivo
/// dalla shell (DashboardScreen), riconcilia ogni volta che l'impostazione
/// cambia, e a ogni avvio dell'app.
///
/// Future.microtask: Riverpod vieta di modificare un altro provider
/// (LinuxAutostartController) mentre questo è ancora nel proprio build —
/// stesso vincolo, stesso rimedio già trovato per SystemHealthNotifier.
final linuxAutostartSyncProvider = Provider<void>((ref) {
  final desired = ref.watch(
    extendedSettingsProvider.select((s) => s.linuxAutostartEnabled),
  );
  Future.microtask(
    () => ref.read(linuxAutostartControllerProvider.notifier).sync(desired),
  );
});
