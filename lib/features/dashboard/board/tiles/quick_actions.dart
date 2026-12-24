// Le azioni che il widget «Azioni rapide» sa offrire (spec
// 2026-10-26-dashboard-board §6.3): il catalogo, quali sono disponibili,
// la scorciatoia di ognuna e cosa fa. Ogni voce chiama il punto d'ingresso
// che esiste già; nessuna ha una logica sua.
import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/config/feature_flags.dart';
import '../../../../core/navigation/navigation_service.dart';
import '../../../../core/platform/panel_windows.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../routes/app_routes.dart';
import '../../../ai_assistant/widgets/agents/background_agents_panel.dart'
    show showAgentsSheet;
import '../../widgets/hud/dashboard_shortcuts.dart';
import '../../widgets/hud/docked_composer.dart'
    show dockedComposerFocusProvider;
import '../../widgets/hud/project_roots_sheet.dart';
import '../../widgets/new_project/new_project_wizard.dart';
import '../board_controller.dart' show boardEditModeProvider;

/// Una voce del catalogo.
@immutable
class QuickAction {
  const QuickAction({
    required this.id,
    required this.label,
    required this.icon,
    this.helpAction,
    this.tab,
  });

  /// Quello che la `config` del widget salva.
  final String id;
  final String label;
  final IconData icon;

  /// Il testo di `action` in [dashboardShortcutList] che dice la scorciatoia
  /// di questa voce; null se non ne ha.
  final String? helpAction;

  /// La scheda dell'app che la voce apre: la voce si offre solo se la
  /// scheda è accesa ([isTabEnabled]).
  final int? tab;
}

/// Il nome di una voce nella lingua dell'interfaccia.
extension QuickActionLabel on QuickAction {
  String labelIn(BuildContext context) =>
      context.l10n.quickActionLabel(id, label);
}

/// Il catalogo, nell'ordine in cui il widget e le sue impostazioni lo
/// mostrano.
const List<QuickAction> kQuickActions = [
  QuickAction(
    id: 'newProject',
    label: 'Nuovo progetto',
    icon: AppIcons.add,
    helpAction: 'Nuovo progetto',
  ),
  QuickAction(
    id: 'askCore',
    label: 'Scrivi al Core',
    icon: AppIcons.ai,
    helpAction: 'Scrivi al Core',
  ),
  QuickAction(
    id: 'agents',
    label: 'Agenti in background',
    icon: AppIcons.agents,
    helpAction: 'Agenti in background',
  ),
  QuickAction(
    id: 'projectRoots',
    label: 'Cartelle dei progetti',
    icon: AppIcons.createFolder,
  ),
  QuickAction(
    id: 'customize',
    label: 'Personalizza plancia',
    icon: AppIcons.dashboard,
    helpAction: 'Personalizza plancia',
  ),
  QuickAction(
    id: 'shortcuts',
    label: 'Scorciatoie',
    icon: AppIcons.keyboard,
    helpAction: 'Queste scorciatoie',
  ),
  QuickAction(
    id: 'systemMonitor',
    label: 'Monitor di sistema',
    icon: AppIcons.activity,
  ),
  QuickAction(
    id: 'agentRuns',
    label: 'Esecuzioni degli agenti',
    icon: AppIcons.history,
  ),
  QuickAction(
    id: 'terminal',
    label: 'Terminale',
    icon: AppIcons.terminal,
    tab: NavigationService.tabTerminal,
  ),
  QuickAction(
    id: 'files',
    label: 'File',
    icon: AppIcons.folder,
    tab: NavigationService.tabFiles,
  ),
  // Ctrl+J: il chip del tasto compare con lei, perché la voce e la riga del
  // foglio d'aiuto ci sono solo con l'area accesa.
  QuickAction(
    id: 'automations',
    label: 'Automazioni',
    icon: AppIcons.scheduledWork,
    helpAction: 'Automazioni',
    tab: NavigationService.tabAutomation,
  ),
];

/// Quelle che il widget mostra finché l'utente non ne sceglie altre.
const List<String> kDefaultQuickActionIds = [
  'newProject',
  'askCore',
  'agents',
  'customize',
  'shortcuts',
];

/// Il catalogo senza le voci di una scheda messa da parte
/// ([isTabEnabled]): non si offre un tasto che porta a una schermata spenta.
/// [tabEnabled] è per i test, che chiedono le due strade qualunque cosa
/// dicano i flag.
List<QuickAction> availableQuickActions({
  bool Function(int tab) tabEnabled = isTabEnabled,
}) => [
  for (final action in kQuickActions)
    if (action.tab == null || tabEnabled(action.tab!)) action,
];

/// I tasti di [helpAction] come li dice il foglio d'aiuto
/// ([dashboardShortcutList], o [entries] nei test), scritti come li ha la
/// tastiera di questo computer (⌘ sul Mac), o null: widget e foglio
/// non possono dire cose diverse perché i tasti stanno in un posto solo.
String? shortcutFor(String? helpAction, {List<ShortcutEntry>? entries}) {
  if (helpAction == null) return null;
  for (final entry in entries ?? dashboardShortcutList) {
    if (entry.action == helpAction) return entry.keys.withKeys;
  }
  return null;
}

/// Fa [action]. Una voce che apre una scheda passa dal servizio di
/// navigazione (che prima chiede alle pagine che hanno qualcosa da
/// perdere); le altre chiamano lo stesso punto d'ingresso della loro
/// scorciatoia o del loro bottone di sempre.
void runQuickAction(BuildContext context, WidgetRef ref, QuickAction action) {
  final tab = action.tab;
  if (tab != null) {
    unawaited(NavigationService().navigateToTab(context, tab));
    return;
  }
  switch (action.id) {
    case 'newProject':
      unawaited(NewProjectWizard.show(context));
    case 'askCore':
      ref.read(dockedComposerFocusProvider).requestFocus();
    case 'agents':
      unawaited(showAgentsSheet(context));
    case 'projectRoots':
      unawaited(ProjectRootsSheet.show(context));
    case 'customize':
      // La shell ascolta questo stato: chiude la chat e torna alla plancia.
      ref.read(boardEditModeProvider.notifier).state = true;
    case 'shortcuts':
      unawaited(showShortcutsHelp(context));
    case 'systemMonitor':
      if (supportsPanelWindows) {
        unawaited(_openMonitorWindow(context));
      } else {
        unawaited(Navigator.of(context).pushNamed(AppRoutes.cpuDetail));
      }
    case 'agentRuns':
      unawaited(Navigator.of(context).pushNamed(AppRoutes.agentRuns));
  }
}

/// Il monitor di sistema in una finestra a parte; se non si apre, il
/// perché: mai un bottone che non fa nulla.
Future<void> _openMonitorWindow(BuildContext context) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l10n = context.l10n;
  try {
    await openPanelWindow(PanelWindowArgs(DetachablePanel.monitor));
  } catch (e) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.quickActionOpenFailed('$e'))),
    );
  }
}
