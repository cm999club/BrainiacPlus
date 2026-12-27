import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app_update/app_update.dart';
import '../app_update/app_update_controller.dart';
import '../l10n/l10n.dart';
import '../navigation/leave_guards.dart';
import '../window/close_app_dialog.dart';
import 'close_reminder.dart';
import 'notification_service.dart' show navigatorKey;

/// Risponde a `closeRequested` (invocato dal lato nativo quando l'utente
/// clicca la X — vedi linux/runner/my_application.cc) mostrando la scelta
/// invece di lasciare che il processo termini in silenzio: «Minimizza
/// nella tray» o «Esci davvero», sempre chiesta, mai una spunta "non
/// chiedere più" (deciso nello spec).
///
/// Se non c'è un context a cui chiedere (nessuna finestra Flutter ancora
/// montata), non lascia la finestra nativa bloccata senza risposta —
/// `delete-event` è sincrono lato GTK e aspetta comunque una risposta
/// asincrona su questo stesso canale: si richiama `quit` direttamente,
/// lo stesso comportamento che avrebbe una X in un'app Linux qualunque.
///
/// «Esci davvero» butta via ciò che una pagina tiene non salvato (la pagina
/// del progetto con un pannello in modifica): prima di `quit` chiede alle
/// [LeaveGuards], come ogni salto di `NavigationService`, e un «no» annulla
/// l'uscita (la finestra resta, niente va nella tray). «Minimizza nella
/// tray» lascia l'app viva e non perde niente: non chiede a nessuno. La
/// voce «Esci» del menu della tray è nativa (linux/runner) e non passa da
/// qui.
///
/// Se qualcosa è in corso (un agente in background, la risposta della chat) il
/// dialogo lo elenca e dice cosa fa ciascun pulsante: «Minimizza nella
/// tray» lo lascia andare avanti, «Esci e interrompi» (il nome di «Esci
/// davvero» quando c'è lavoro in corso) lo interrompe — e lo ricorda al
/// prossimo avvio ([CloseReminder]).
///
/// Il collegamento coi telefoni vive dentro quest'app (`DeviceLinkServer`):
/// nascosta nella tray il telefono la raggiunge ancora, dopo «Esci» no. Se
/// un telefono è collegato il dialogo lo dice ([linkedPhonesTitle]), prima
/// del lavoro in corso. Un telefono collegato non è lavoro in
/// corso: non cambia né il nome né il colore del pulsante d'uscita, e non
/// lascia promemoria. Il disegno è [CloseAppDialog] (vetro «Neon cosmico»).
///
/// Se [AppUpdateController] conosce una versione nuova, il dialogo ha in
/// cima la card «Aggiorna e riavvia»: prima chiede alle [LeaveGuards] (come
/// «Esci davvero»), poi scarica, controlla l'impronta e installa dentro il
/// dialogo; installata, ricorda il lavoro interrotto, lancia il riavvio
/// staccato e chiude l'app ([CloseChoice.update]).
///
/// Aprendosi il dialogo chiede a GitHub, se l'ultima risposta ha più di
/// [updateFreshness]: una versione o una pull request uscita da poco si vede
/// subito, senza aspettare il controllo periodico.
class LinuxWindowLifecycleService {
  /// Sotto questa età la risposta di GitHub vale ancora: chi apre e chiude il
  /// dialogo non consuma le 60 richieste l'ora dell'API anonima.
  static const updateFreshness = Duration(minutes: 3);

  final MethodChannel _channel;

  /// The pages with something to lose, asked before «Esci davvero» quits.
  /// Null: nobody to ask (quits at once, as before).
  final LeaveGuards? _leaveGuards;

  /// What is going on right now, read when the X is clicked and again when
  /// «Esci davvero» is chosen. Null: nothing to list.
  final List<RunningWorkItem> Function()? _runningWork;

  /// The names of the linked phones, read when the X is clicked. Null or a
  /// source that throws: no phone, and the dialog says nothing about them.
  final List<String> Function()? _linkedPhones;

  /// The names of the gateway clients seen in the last 10 minutes while the
  /// gateway runs (Claude Code, Claude Desktop…), read when the X is clicked.
  /// Null or a source that throws: none, and the dialog says nothing.
  final List<String> Function()? _connectedClients;

  /// Where what a quit cut short waits for the next launch. Null: no memory.
  final CloseReminderStore? _reminders;

  final DateTime Function() _now;

  /// What the app knows about a new version. Null: no update card.
  final AppUpdateController? _updates;

  /// Opens a release page in the browser.
  final Future<void> Function(Uri url)? _openUrl;

  /// Sceglie il canale beta («Passa alla Beta»). Null: niente pulsante.
  final Future<void> Function()? _chooseBeta;

  /// Ends what would outlive the app: the servers of the projects.
  final void Function()? _beforeQuit;

  LinuxWindowLifecycleService({
    AppUpdateController? updates,
    Future<void> Function(Uri url)? openUrl,
    Future<void> Function()? chooseBeta,
    MethodChannel? channel,
    LeaveGuards? leaveGuards,
    List<RunningWorkItem> Function()? runningWork,
    List<String> Function()? linkedPhones,
    List<String> Function()? connectedClients,
    CloseReminderStore? reminders,
    DateTime Function()? now,
    void Function()? beforeQuit,
  }) : _channel = channel ?? const MethodChannel('brainiac/window'),
       _leaveGuards = leaveGuards,
       _runningWork = runningWork,
       _linkedPhones = linkedPhones,
       _connectedClients = connectedClients,
       _reminders = reminders,
       _now = now ?? DateTime.now,
       _updates = updates,
       _openUrl = openUrl,
       _chooseBeta = chooseBeta,
       _beforeQuit = beforeQuit;

  List<RunningWorkItem> _work() {
    try {
      return _runningWork?.call() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  List<String> _phones() {
    try {
      return _linkedPhones?.call() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  List<String> _clients() {
    try {
      return _connectedClients?.call() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// True from the X to the end of its answer — the guards' question
  /// included, so a second X never opens the close dialog over it.
  bool _asking = false;

  void start() {
    _channel.setMethodCallHandler(_handle);
  }

  Future<void> _quit() async {
    try {
      _beforeQuit?.call();
    } catch (_) {
      // Who asked to leave leaves.
    }
    await _channel.invokeMethod('quit');
  }

  Future<void> _handle(MethodCall call) async {
    switch (call.method) {
      case 'closeRequested':
        await askToClose();
      // «Esci» of the tray asks nothing: it is already said clearly.
      case 'quitRequested':
        await quitFromControlCenter();
    }
  }

  /// La domanda della X. La apre anche «Aggiorna e riavvia…» di Impostazioni
  /// → Sistema: il riavvio passa dallo stesso dialogo, che elenca il lavoro
  /// in corso e chiede alle pagine.
  Future<void> askToClose() async {
    final context = navigatorKey.currentContext;
    if (context == null) {
      await _quit();
      return;
    }

    // A second X while the question is open would stack a second dialog.
    if (_asking) return;
    _asking = true;
    try {
      final choice = await _askHowToClose(context);
      switch (choice) {
        case CloseChoice.hide:
          await _channel.invokeMethod('hideToTray');
        case CloseChoice.update:
          // Installed inside the dialog, after the guards said yes.
          await _rememberWhatQuitCuts();
          await _updates?.relaunchAfterExit();
          await _quit();
        case CloseChoice.quit:
          // A page that wants to stay is «Annulla»: the window stays as it is.
          if (await _pagesMayLeave()) {
            await _rememberWhatQuitCuts();
            await _quit();
          }
        case null:
          // Annulla: the window stays as it is.
          break;
      }
    } finally {
      _asking = false;
    }
  }

  /// «Esci» of the control center the tray opens: an explicit choice, like
  /// «Esci» of the tray's own menu, so it asks nothing — the panel showed
  /// what is running and asked twice when something was. Unlike the native
  /// row it leaves the reminder of what it cut for the next launch.
  Future<void> quitFromControlCenter() async {
    await _rememberWhatQuitCuts();
    await _quit();
  }

  Future<void> _rememberWhatQuitCuts() async {
    final work = _work();
    final store = _reminders;
    if (work.isEmpty || store == null) return;
    await store.save(
      CloseReminder(at: _now(), labels: [for (final w in work) w.label]),
    );
  }

  Future<bool> _pagesMayLeave() async {
    final guards = _leaveGuards;
    if (guards == null || guards.isEmpty) return true;
    return guards.mayLeave();
  }

  Future<CloseChoice?> _askHowToClose(BuildContext context) {
    final phones = _phones();
    final clients = _clients();
    final work = _work();
    final t = context.l10n;
    CloseAppDialog dialogFor(BuildContext dialogContext, AppUpdateState? u) {
      final updates = _updates;
      final release = u?.release;
      final news = u?.main;
      return CloseAppDialog(
        phonesTitle: linkedPhonesTitle(phones, l10n: t),
        phoneCount: phones.length,
        clientsTitle: connectedClientsTitle(clients, l10n: t),
        clientCount: clients.length,
        work: work,
        update: u,
        currentVersion: updates?.currentVersion ?? '',
        onUpdate: updates == null
            ? null
            : () async {
                if (!await _pagesMayLeave()) return;
                final installed = await updates.apply();
                if (installed && dialogContext.mounted) {
                  Navigator.of(dialogContext).pop(CloseChoice.update);
                }
              },
        onStopUpdate: updates?.cancel,
        onOpenRelease: release == null || _openUrl == null
            ? null
            : () => _openUrl(release.page),
        channel: updates?.channel ?? UpdateChannel.stable,
        onChooseBeta: _chooseBeta,
        onOpenMain: news == null || _openUrl == null
            ? null
            : () => _openUrl(news.page),
      );
    }

    final updates = _updates;
    if (updates != null) unawaited(updates.checkIfOlderThan(updateFreshness));
    return showDialog<CloseChoice>(
      context: context,
      // Esc or a click outside = «Annulla»: the X was often a misclick,
      // and the dialog used to force either quitting or hiding.
      builder: (dialogContext) => updates == null
          ? dialogFor(dialogContext, null)
          : ValueListenableBuilder<AppUpdateState>(
              valueListenable: updates,
              builder: (_, u, _) => dialogFor(dialogContext, u),
            ),
    );
  }
}

/// The longest phone name the close dialog shows: a name is whatever the
/// phone called itself, and a long one would push the buttons off a small
/// window.
const maxPhoneName = 28;

/// The title of the phones' row in the close dialog: which one ([names]
/// are theirs, in the order of the settings; with two or more, the first
/// that has a name and how many others). Its caption says that a quit cuts
/// them off until the app is opened again. Null with no phone: no row.
String? linkedPhonesTitle(List<String> names, {AppLocalizations? l10n}) {
  if (names.isEmpty) return null;
  final t = l10n ?? italianL10n;
  final name = names
      .map(_shortPhoneName)
      .firstWhere((n) => n.isNotEmpty, orElse: () => '');
  final others = names.length - 1;
  return switch ((name.isEmpty, others)) {
    (true, 0) => t.clPhoneYours,
    (true, _) => t.clPhonesN(names.length),
    (false, 0) => t.clPhoneNamed(name),
    (false, 1) => t.clPhoneNamedOne(name),
    (false, _) => t.clPhoneNamedMany(name, others),
  };
}

/// The title of the row of the programs connected to the gateway in the
/// close dialog ([names]: Claude Code, Claude Desktop… the ones seen in the
/// last 10 minutes). Its caption says that quitting disconnects them. Null
/// with none: no row.
String? connectedClientsTitle(List<String> names, {AppLocalizations? l10n}) {
  if (names.isEmpty) return null;
  final t = l10n ?? italianL10n;
  final shown = [
    for (final n in names)
      if (_shortPhoneName(n).isNotEmpty) _shortPhoneName(n),
  ];
  if (shown.isEmpty) {
    return names.length == 1 ? t.clClientOne : t.clClientsN(names.length);
  }
  if (names.length == 1) return shown.first;
  if (names.length == 2 && shown.length == 2) {
    return t.clClientsTwo(shown[0], shown[1]);
  }
  return t.clClientsMore(shown.first, names.length - 1);
}

/// One line, trimmed, cut at [maxPhoneName] characters (as the eye counts
/// them: an emoji is never split) with an ellipsis.
String _shortPhoneName(String raw) {
  final name = raw.replaceAll(RegExp(r'\s+'), ' ').trim().characters;
  return name.length <= maxPhoneName
      ? name.string
      : '${name.take(maxPhoneName - 1)}…';
}
