import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/ai_assistant/controllers/background_agents_provider.dart';
import '../../features/ai_assistant/controllers/chat_scope.dart';
import '../../features/ai_assistant/models/background_task.dart';
import '../../features/ai_assistant/research/research_controller.dart';
import '../../features/dashboard/controllers/project_run_controller.dart';
import '../../features/settings/providers/engine_controller.dart';
import '../../features/connections/gateway/gateway_providers.dart';
import '../../features/connections/instagram/instagram_publisher.dart';
import '../../features/settings/providers/extended_settings_provider.dart';
import '../../features/settings/providers/lophius_controller.dart';
import '../../features/settings/widgets/ai/model_params/model_params_text.dart'
    show engineShortName;
import '../l10n/l10n.dart';
import 'app_update_provider.dart';
import '../navigation/leave_guards.dart';
import '../services/close_reminder.dart';
import '../services/device_link/linked_device.dart';
import '../services/inference_scope.dart';
import '../services/linux_window_lifecycle_service.dart';
import '../services/notification_service.dart' show scaffoldMessengerKey;
import '../../features/onboarding/providers/setup_installs_provider.dart';
import 'inference_activity_provider.dart';

final closeReminderStoreProvider = Provider<CloseReminderStore>(
  (_) => PrefsCloseReminderStore(),
);

/// What is going on right now, for the close dialog: the background agents
/// (queued or running) and the model answering the chat, a chat task or a
/// research. Background calls are not listed twice: the queue already has them.
/// A chat task and a research count also between two calls of the model (a
/// task running a command, a research reading pages): they have no open
/// call then, and quitting cuts them all the same.
List<RunningWorkItem> collectRunningWork(Ref ref) {
  final l10n = ref.read(appL10nProvider);
  return [
    for (final t in ref.read(backgroundAgentQueueProvider).tasks)
      if (t.isActive)
        RunningWorkItem(
          label: RunningWorkItem.shorten(t.prompt),
          state: t.status == TaskStatus.running
              ? l10n.clRunning
              : l10n.clQueued,
        ),
    ...collectScopeWork(ref),
  ];
}

/// The part of [collectRunningWork] that is not in the queue: the model
/// answering the chat, a chat task, a research. The control center lists
/// the queue's tasks itself (with their project and a way to stop them)
/// and these under them.
List<RunningWorkItem> collectScopeWork(Ref ref) {
  final l10n = ref.read(appL10nProvider);
  final items = <RunningWorkItem>[];
  final kinds = <ScopeKind>{};
  void add(ScopeKind kind) {
    if (!kinds.add(kind)) return;
    final label = switch (kind) {
      ScopeKind.chat ||
      ScopeKind.task ||
      ScopeKind.research => l10n.clScope(kind.name),
      ScopeKind.background || ScopeKind.news => null,
    };
    if (label != null) {
      items.add(RunningWorkItem(label: label, state: l10n.clRunning));
    }
  }

  for (final call in ref.read(inferenceActivityProvider).value.open) {
    final kind = call.scope?.kind;
    if (kind != null) add(kind);
  }
  if (ref.read(chatTaskRunningProvider)) add(ScopeKind.task);
  // Not built for the asking: one nobody started runs nothing.
  if (ref.exists(researchControllerProvider) &&
      ref.read(researchControllerProvider).running) {
    add(ScopeKind.research);
  }
  return items;
}

/// What the engine controller is doing, for the close dialog: one line per
/// engine it starts, stops or restarts. Each is an async chain inside the
/// app with nothing saved: quit between a restart's stop and its start and
/// the engine in use stays off, with nobody to start it again. Listed, the
/// dialog offers «Minimizza nella tray» to let it finish, and the next
/// launch says what was cut. Not built for the asking: a controller nobody
/// used acts on nothing.
///
/// Not part of [collectRunningWork]: «Usa questo motore» changes the
/// engine in use, which cuts none of this.
List<RunningWorkItem> collectEngineActions(Ref ref) {
  if (!ref.exists(engineControllerProvider)) return const [];
  final l10n = ref.read(appL10nProvider);
  return [
    for (final MapEntry(key: engine, value: activity)
        in ref.read(engineControllerProvider).activity.entries)
      RunningWorkItem(
        label: l10n.clEngineAction(activity.name, engineShortName(engine)),
        state: l10n.clRunning,
      ),
  ];
}

/// Lophius, installing or open: it ends with the app, and with it what the
/// notebook holds in memory. Not built for the asking.
List<RunningWorkItem> collectWorkbench(Ref ref) => [
  if (ref.exists(lophiusControllerProvider) &&
      ref.read(lophiusControllerProvider).busy)
    RunningWorkItem(
      label: 'Lophius',
      state: ref.read(appL10nProvider).clRunning,
    ),
];

/// A post on its way to Instagram: quit in the middle, the file has to go up
/// again, and quit at the very last step nobody here learns whether it came
/// out. Not built for the asking.
List<RunningWorkItem> collectInstagram(Ref ref) => [
  if (ref.exists(instagramPublisherProvider) &&
      (ref.read(instagramPublisherProvider)?.running ?? false))
    RunningWorkItem(
      label: ref.read(appL10nProvider).igClosing,
      state: ref.read(appL10nProvider).clRunning,
    ),
];

/// The services the first run is installing: quit now, and what was coming
/// down has to be asked for again. Not built for the asking.
List<RunningWorkItem> collectSetupInstalls(Ref ref) => [
  if (ref.exists(setupInstallsProvider))
    for (final e in ref.read(setupInstallsProvider).entries)
      if (e.value.active)
        RunningWorkItem(
          label: ref
              .read(appL10nProvider)
              .suClosing(setupServiceName(ref.read(appL10nProvider), e.key)),
          state: ref.read(appL10nProvider).clRunning,
        ),
];

/// The names of the linked phones, for the close dialog: the device link
/// lives in this app, so quitting cuts them off. Every linked device counts,
/// online or not: one that is away now comes back to a closed door. A legacy
/// row does not: it no longer connects, so quitting cuts nothing off.
List<String> collectLinkedPhones(Ref ref) => [
  for (final d in ref.read(extendedSettingsProvider).linkedDevices.linkable)
    d.name,
];

/// «Esci davvero» asks the app's leave guards — the same list the pages
/// register in — before quitting.
final linuxWindowLifecycleServiceProvider =
    Provider<LinuxWindowLifecycleService>(
      (ref) => LinuxWindowLifecycleService(
        leaveGuards: ref.read(leaveGuardsProvider),
        runningWork: () => [
          ...collectRunningWork(ref),
          ...collectEngineActions(ref),
          ...collectWorkbench(ref),
          ...collectInstagram(ref),
          ...collectSetupInstalls(ref),
          for (final name in ProjectRunController.runningLabels)
            RunningWorkItem(
              label: RunningWorkItem.shorten(name),
              state: ref.read(appL10nProvider).clRunning,
            ),
        ],
        beforeQuit: ProjectRunController.stopAll,
        linkedPhones: () => collectLinkedPhones(ref),
        connectedClients: () => collectConnectedGatewayClients(ref),
        reminders: ref.read(closeReminderStoreProvider),
        updates: ref.read(appUpdateControllerProvider),
        chooseBeta: () => chooseBetaChannel(ref.read),
        openUrl: (url) async {
          await launchUrl(url, mode: LaunchMode.externalApplication);
        },
      ),
    );

/// Eager-init: stesso schema di ambientListeningSyncProvider e
/// linuxAutostartSyncProvider — tenuto vivo dalla shell (DashboardScreen),
/// registra l'handler del canale una volta all'avvio dell'app.
///
/// A differenza di linuxAutostartSyncProvider, qui non serve una guardia
/// FLUTTER_TEST: registrare un handler su un MethodChannel non tocca mai
/// il filesystem né alcuno stato persistente, e in un widget test nessun
/// messaggio nativo reale arriva su questo canale a meno che il test non
/// lo simuli esplicitamente (vedi linux_window_lifecycle_service_test.dart).
final linuxWindowLifecycleStartProvider = Provider<void>((ref) {
  ref.read(linuxWindowLifecycleServiceProvider).start();
});

/// Says once, at launch, what the last «Esci davvero» cut short. Kept alive
/// by the shell next to [linuxWindowLifecycleStartProvider].
final closeReminderStartProvider = Provider<void>((ref) {
  if (Platform.environment['FLUTTER_TEST'] == 'true') return;
  final store = ref.read(closeReminderStoreProvider);
  Future<void>(() async {
    final reminder = await store.take();
    if (reminder == null) return;
    showCloseReminder(reminder, DateTime.now());
  });
});

/// The reminder as a snack bar on the app's messenger; waits for the first
/// frame if the messenger is not mounted yet.
void showCloseReminder(CloseReminder reminder, DateTime now) {
  void show() {
    scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(reminder.message(now)),
        duration: const Duration(seconds: 20),
        behavior: SnackBarBehavior.floating,
        showCloseIcon: true,
      ),
    );
  }

  if (scaffoldMessengerKey.currentState != null) {
    show();
  } else {
    WidgetsBinding.instance.addPostFrameCallback((_) => show());
  }
}
