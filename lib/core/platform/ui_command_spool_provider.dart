import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext, WidgetsBinding;
import 'package:material_ui/material_ui.dart' show Navigator;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/ai_assistant/controllers/chat_sessions_controller.dart'
    show chatSessionsDirProvider;
import '../../features/dashboard/controllers/chat_overlay_request_provider.dart';
import '../../routes/app_routes.dart';
import '../navigation/navigation_service.dart';
import '../services/notification_service.dart' show navigatorKey;
import '../widgets/bar/island_bar.dart' show IslandBar;
import '../../features/dashboard/widgets/new_project/new_project_wizard.dart'
    show NewProjectWizard;
import '../../features/devices/widgets/link_device_sheet.dart'
    show showLinkDeviceSheet;
import '../../features/settings/settings_tabs.dart';
import 'ui_command_spool.dart';

/// La cartella dove un processo esterno deposita i comandi per
/// l'interfaccia. Accanto allo stato dell'app, come la buca MCP.
final uiCommandSpoolDirProvider = Provider<Future<Directory> Function()>((ref) {
  final resolveDir = ref.watch(chatSessionsDirProvider);
  return () async => Directory('${(await resolveDir()).path}/ui-commands');
});

/// Esegue un comando usando le stesse strade della UI, non scorciatoie
/// parallele: il menu è l'Isola della pagina a schermo (`IslandBar.openCurrent`), le destinazioni
/// passano da `NavigationService`. Così un comando da fuori non può
/// finire in uno stato che un dito non potrebbe raggiungere.
///
/// Serve il context della radice (`navigatorKey`), non quello del
/// messenger: `showDialog` vuole un `Navigator` sopra di sé, e il
/// `ScaffoldMessenger` non ne ha uno — trappola già pagata in questo
/// progetto.
void executeUiCommand(Ref ref, UiAction action) {
  final context = navigatorKey.currentContext;
  if (context == null) {
    debugPrint('[ui-spool] nessuna finestra montata: ${action.name} ignorato');
    return;
  }
  switch (action) {
    case UiAction.openSidebar:
      unawaited(IslandBar.openCurrent(context));
    case UiAction.goHome:
      NavigationService().goHome(context);
    case UiAction.openSettings:
      NavigationService().navigateToTab(context, NavigationService.tabSettings);
    case UiAction.openChat:
      // La chat la apre la shell, l'unica che ha il context giusto: si
      // passa dallo stesso contatore che usa la striscia del sentito,
      // invece di inventare una seconda strada per la stessa cosa.
      ref.read(chatOverlayRequestProvider.notifier).state++;
    case UiAction.openConnections:
      Navigator.of(context).pushNamed(AppRoutes.connections);
    case UiAction.openCraftApps:
      Navigator.of(context).pushNamed(AppRoutes.craftApps);
    case UiAction.newProject:
      NewProjectWizard.show(context);
    case UiAction.openPhones:
      unawaited(_openPhones(context));
    case UiAction.linkPhone:
      unawaited(_linkPhone(context));
  }
}

Future<void> _openPhones(BuildContext context) =>
    NavigationService().navigateToTab(
      context,
      NavigationService.tabSettings,
      settingsTab: SettingsTab.devices,
    );

/// Prima la scheda, poi il foglio, come farebbe un dito: chiuso il foglio,
/// si resta sui Telefoni e si vede il telefono appena collegato.
Future<void> _linkPhone(BuildContext context) async {
  await _openPhones(context);
  // Il foglio si apre sopra la scheda solo dopo che la shell l'ha montata.
  await WidgetsBinding.instance.endOfFrame;
  final root = navigatorKey.currentContext;
  if (root == null || !root.mounted) return;
  // Dritto al QR: chi manda il comando non può cliccare «mostra il QR».
  await showLinkDeviceSheet(root, showQr: true);
}

/// Svuota la buca all'avvio e a ogni comando che arriva.
///
/// Due inneschi come la buca MCP, e per la stessa ragione: all'avvio si
/// raccoglie ciò che è arrivato a finestra chiusa, il watch raccoglie ciò
/// che arriva mentre è aperta.
final uiCommandSpoolProvider = Provider<void>((ref) {
  if (Platform.environment['FLUTTER_TEST'] == 'true') return;

  StreamSubscription<FileSystemEvent>? watch;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    watch?.cancel();
  });

  void drain(Directory dir) {
    if (disposed) return;
    final result = UiCommandSpool(
      dir,
    ).drain((action) => executeUiCommand(ref, action));
    for (final reason in result.rejected) {
      debugPrint('[ui-spool] scartato $reason');
    }
  }

  unawaited(() async {
    final dir = await ref.read(uiCommandSpoolDirProvider)();
    if (disposed) return;
    try {
      dir.createSync(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('[ui-spool] cartella non creabile: $e');
      return;
    }

    drain(dir);
    try {
      // Un file appena creato può essere ancora a metà scrittura: si
      // ridrena dopo una pausa breve, come per la buca MCP.
      watch = dir.watch(events: FileSystemEvent.create).listen((_) {
        Timer(const Duration(milliseconds: 150), () => drain(dir));
      });
    } on FileSystemException catch (e) {
      // Senza inotify resta il drenaggio all'avvio: meno comodo, non rotto.
      debugPrint('[ui-spool] watch non disponibile: $e');
    }
  }());
});
