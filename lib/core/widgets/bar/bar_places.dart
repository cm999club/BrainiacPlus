import 'package:material_ui/material_ui.dart';

import '../../../features/ai_assistant/widgets/agents/background_agents_panel.dart'
    show showAgentsSheet;
import '../../../routes/app_routes.dart';
import '../../navigation/navigation_service.dart';
import 'bar_agents.dart';

/// Where the bar takes you, for the Binario, the open Isola and the Core's
/// panel. Every road leaves the panel it was taken from behind.
abstract final class BarPlaces {
  /// The name of a project's page, which has no route of its own in
  /// `AppRoutes`: it is opened with the project in hand.
  static const String projectRoute = '/project';

  /// Closes the panel around [context], if it is one, and returns the
  /// navigator to go on with.
  ///
  /// By reference, never with a blind `pop()`: a confirmation of an agent may
  /// have opened above, and dropping it is a «no» said in silence.
  static NavigatorState leavePanel(BuildContext context) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = ModalRoute.of(context);
    if (route is PopupRoute && route.isActive) navigator.removeRoute(route);
    return navigator;
  }

  static Future<void> board(BuildContext context) =>
      NavigationService().goHome(context);

  static Future<void> chat(BuildContext context) =>
      NavigationService().openChat(context);

  static Future<void> projects(BuildContext context) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    if (!await NavigationService().goHome(context)) return;
    if (navigator.mounted) navigator.pushNamed(AppRoutes.projects);
  }

  static Future<void> agents(BuildContext context) =>
      showAgentsSheet(leavePanel(context).context);

  static Future<void> settings(BuildContext context, int tab) =>
      NavigationService().navigateToTab(
        context,
        NavigationService.tabSettings,
        settingsTab: tab,
      );

  static void push(BuildContext context, String route) =>
      leavePanel(context).pushNamed(route);

  /// Where [question] is answered. On a project's page the conversation is
  /// already there, under the panel.
  static Future<void> answer(
    BuildContext context,
    BarQuestion question, {
    ModalRoute<dynamic>? page,
  }) async {
    if (!question.inChat) return agents(context);
    if (page?.settings.name == projectRoute) {
      leavePanel(context);
      return;
    }
    await chat(context);
  }
}
