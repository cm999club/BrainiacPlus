import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/providers/extended_settings_provider.dart';

import '../../features/activity/controllers/activity_log_controller.dart';
import '../../features/activity/models/activity_entry.dart';
import '../../features/ai_assistant/models/background_task.dart';
import '../../features/companion/core_providers.dart';

/// Global messenger so completion snackbars reach the user on whatever screen
/// they are currently on. Registered on the [MaterialApp] in main.dart.
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Global navigator access for dialogs shown from outside the widget tree
/// (e.g. a MethodChannel callback, not a widget's build). Registered on the
/// same [MaterialApp] in main.dart, alongside [scaffoldMessengerKey].
///
/// Not the same key: `MaterialApp` builds `ScaffoldMessenger` OUTSIDE its
/// `Navigator` — `scaffoldMessengerKey.currentContext` has no Navigator
/// ancestor, and `showDialog` with it throws "Navigator operation requested
/// with a context that does not include a Navigator" (verified — this is
/// why confirmPackageActionDialog needed this key too, not just new code).
final navigatorKey = GlobalKey<NavigatorState>();

/// OS-level notification transport, kept minimal so tests can fake it.
/// The plugin's settings for every OS BrainiacPlus runs on. On macOS they ask
/// for no permission: the plugin would answer only once the person has decided,
/// and `main` waits for it before drawing, so the first window stayed black
/// until then. The first notification asks ([LocalSystemNotifier]).
InitializationSettings notificationInitSettings() =>
    const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      linux: LinuxInitializationSettings(defaultActionName: 'Apri'),
      macOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );

abstract class SystemNotifier {
  Future<void> init();
  Future<void> show({required String title, required String body});
}

/// flutter_local_notifications-backed notifier. Only Linux and Android are
/// initialized (the app's platforms); everywhere else it is a silent no-op.
class LocalSystemNotifier implements SystemNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static bool get _supported =>
      Platform.isLinux || Platform.isAndroid || Platform.isMacOS;

  /// Il canale Android degli esiti. L'id resta quello di sempre. Il nome nei
  /// dettagli della notifica non rinomina un canale già creato (il plugin lo
  /// crea solo se manca); createNotificationChannel all'avvio sì: crea il
  /// canale o ne aggiorna nome e descrizione.
  static const androidChannel = AndroidNotificationChannel(
    'background_agents',
    'Agenti in background',
    description: 'Esiti degli agenti AI in background',
    importance: Importance.defaultImportance,
  );

  @override
  Future<void> init() async {
    if (!_supported || _ready) return;
    await _plugin.initialize(notificationInitSettings());
    // Su Linux non c'è un'implementazione Android: null, e non fa niente.
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(androidChannel);
    _ready = true;
  }

  @override
  Future<void> show({required String title, required String body}) async {
    if (!_supported) return;
    // Un avviso del desktop è sempre facoltativo: su un desktop senza
    // servizio di notifiche (org.freedesktop.Notifications assente, come in
    // un window manager essenziale) il plugin lancia, e prima l'errore
    // risaliva fino al toast rosso della plancia al primo avvio.
    try {
      await _show(title: title, body: body);
    } catch (_) {}
  }

  Future<void> _show({required String title, required String body}) async {
    if (!_ready) await init();
    // Solo macOS, qui e non all'avvio: torna quando la persona ha risposto (la
    // prima volta) o subito. Niente badge, niente suono.
    await _plugin
        .resolvePlatformSpecificImplementation<
          MacOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true);
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        androidChannel.id,
        androidChannel.name,
        channelDescription: androidChannel.description,
        importance: androidChannel.importance,
      ),
      linux: const LinuxNotificationDetails(),
    );
    await _plugin.show(
      DateTime.now().millisecondsSinceEpoch & 0x7fffffff,
      title,
      body,
      details,
    );
  }
}

/// Fans a finished background task out to every notification surface:
/// activity feed + snackbar (in-app) and the OS notification center. All
/// best-effort — a notification failure never touches task state.
class NotificationService {
  final SystemNotifier system;
  final void Function(ActivityEntry entry)? onActivity;
  final void Function(String message, {bool isError})? onSnack;

  /// L'interruttore «Notifiche di sistema» in Impostazioni → Sistema.
  /// Da spento tace solo l'avviso del sistema operativo: il registro
  /// attività continua a ricevere tutto, perché è una traccia di controllo
  /// e non un avviso.
  ///
  /// È una funzione, non un bool: così il valore si legge quando c'è una
  /// notifica da mandare, e costruire il servizio non tira dentro le
  /// impostazioni (e con loro SharedPreferences) di chi non notifica.
  final bool Function() systemNotificationsEnabled;

  /// The Core on the desktop is there and tells it itself: the system's own
  /// notice and the snack would say the same thing twice.
  final bool Function() coreTells;

  NotificationService({
    required this.system,
    this.onActivity,
    this.onSnack,
    bool Function()? systemNotificationsEnabled,
    bool Function()? coreTells,
  }) : systemNotificationsEnabled = systemNotificationsEnabled ?? _alwaysNotify,
       coreTells = coreTells ?? _noCore;

  static bool _alwaysNotify() => true;
  static bool _noCore() => false;

  /// A background job waits for the person's yes or answer. The Core on the
  /// desktop shows it by itself.
  Future<void> notifyAsked(String what, {required String job}) async {
    if (coreTells()) return;
    try {
      onSnack?.call('Serve il tuo sì: $what');
      if (systemNotificationsEnabled()) {
        await system.show(title: 'Serve il tuo sì: $what', body: job);
      }
    } catch (_) {
      // Best-effort, like the rest: the card waits all the same.
    }
  }

  Future<void> notifyTaskFinished(BackgroundTask task) async {
    // Cancelled/interrupted are user-driven or already surfaced — no noise.
    final failed = task.status == TaskStatus.failed;
    final needsYou = task.status == TaskStatus.needsInput;
    if (task.status != TaskStatus.completed && !failed && !needsYou) return;

    // Prima in inglese, e lo stesso titolo finisce sul desktop, nello snack
    // su qualunque schermata e nel registro attività.
    final title = failed
        ? 'Agente in background: non riuscito'
        : needsYou
        ? 'Agente in background: serve te'
        : 'Agente in background: completato';
    final detail = needsYou
        ? needsInputLine(task.summary)
        : task.summary ?? task.error ?? task.prompt;
    final body = detail.length > 140 ? '${detail.substring(0, 140)}…' : detail;

    try {
      onActivity?.call(
        ActivityEntry(
          type: ActivityType.ai,
          title: title,
          description: body,
          timestamp: task.finishedAt ?? DateTime.now(),
        ),
      );
      if (coreTells()) return;
      onSnack?.call('$title — $body', isError: failed);
      if (systemNotificationsEnabled()) {
        await system.show(title: title, body: body);
      }
    } catch (_) {
      // Best-effort by contract: never let a notification error propagate.
    }
  }
}

/// Default snackbar sink using the global messenger key.
void showGlobalSnack(String message, {bool isError = false}) {
  scaffoldMessengerKey.currentState?.showSnackBar(
    SnackBar(
      content: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
      backgroundColor: isError ? Colors.red.shade700 : null,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 5),
    ),
  );
}

final systemNotifierProvider = Provider<SystemNotifier>((ref) {
  return LocalSystemNotifier();
});

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService(
    system: ref.watch(systemNotifierProvider),
    onActivity: (entry) => ref.read(activityLogProvider.notifier).log(entry),
    onSnack: showGlobalSnack,
    // read differita: il flag si guarda al momento della notifica.
    systemNotificationsEnabled: () =>
        ref.read(extendedSettingsProvider).notificationsEnabled,
    coreTells: () => ref.read(coreOutsideProvider),
  );
});

/// «Serve te: {fatto} — {cosa}», dalla riga con cui l'autopilota si è
/// fermato («⏸ **Mi fermo.** {fatto}. **Mi serve:** {cosa}»): una notifica
/// non ha il markdown della chat.
String needsInputLine(String? askText) {
  final text = (askText ?? '')
      .replaceFirst('⏸ **Mi fermo.** ', '')
      .replaceFirst('. **Mi serve:** ', ' — ')
      .replaceAll('**', '')
      .trim();
  return 'Serve te: $text';
}
