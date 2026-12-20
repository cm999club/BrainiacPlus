import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';
import 'app_routes.dart';
import 'home_for_platform.dart';
import '../core/navigation/go_home.dart';
import '../core/widgets/page_nav.dart';
import '../features/dashboard/widgets/hud/hud_theme.dart';
import '../core/window/app_title_bar.dart';
import '../core/window/page_title.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Advanced route generator with parameter support and error handling
class RouteGenerator {
  RouteGenerator._();

  /// Tab screens that live inside the dashboard and have custom headers with
  /// no back button. When one is *pushed* as a standalone route (e.g. from a
  /// chat suggested-action), it must gain a way back — otherwise the user is
  /// stranded. We wrap these with a titled bar + back button. Detail screens
  /// (cpu/ram/disk/gpu) already provide their own back, so they're excluded.
  static const _needsBackWrap = <String, String>{
    // Shelved tabs (feature_flags.dart): routes exist only when re-enabled.
    AppRoutes.fileManager: 'File manager',
    AppRoutes.terminal: 'Terminale',
    // Not here any more: packages and the assistant page have their own
    // back, and the settings their own top bar — wrapping them drew two
    // bars and two back arrows. Le automazioni nemmeno: la pagina ha la
    // barra delle impostazioni (menu, marchio, «Torna alla plancia (Esc)»),
    // e la barra «Automazioni» sopra ne faceva due.
  };

  /// Title to show on the wrapping back-bar for [name], or null when the route
  /// isn't a back-less tab (so it renders unwrapped). Exposed for tests.
  static String? backWrapTitle(String? name) => _needsBackWrap[name];

  /// [child] under the titled back-bar, as [generateRoute] builds it for a
  /// route of [backWrapTitle]. Exposed for tests: with those routes shelved
  /// no route reaches the bar, and its title must stay a heading.
  @visibleForTesting
  static Widget backWrapped({required String title, required Widget child}) =>
      _BackScaffold(title: title, child: child);

  /// True when [name] is not a route but un deep link finito nel posto
  /// sbagliato: Android usa i dati dell'intent VIEW come rotta iniziale, e
  /// «brainiacplus://pair?…» diventava «/?host=…» → schermata di errore
  /// (visto dal vivo al primo QR scansionato). `getInitialRoute` in
  /// MainActivity lo previene; questa è la cintura oltre alle bretelle.
  static bool isStrayDeepLink(String? name) =>
      name != null && (name.startsWith('/?') || name.contains('://'));

  /// Vero dove l'app mostra la faccia telefono (Android). Una funzione, così
  /// un test la sostituisce senza dipendere dalla macchina che lo esegue.
  @visibleForTesting
  static bool Function() isPhoneFace = () => Platform.isAndroid;

  /// Generate route with parameters support
  static Route<dynamic> generateRoute(RouteSettings settings) {
    final args = settings.arguments;

    // Sul telefono nessun nome di rotta costruisce una schermata del PC: la
    // faccia telefono non naviga per nome, quindi un nome arriva solo da
    // fuori (un intent). MainActivity spegne quella strada; questa è la
    // seconda porta, e regge anche se la prima un giorno si riapre.
    if (isPhoneFace()) {
      return MaterialPageRoute(
        settings: settings,
        builder: (_) => homeScreenForFace(HomeFace.phone),
      );
    }

    if (isStrayDeepLink(settings.name)) {
      // Il link vero viaggia sul canale brainiac/phone: qui basta portare
      // la persona a casa invece che su un errore.
      return MaterialPageRoute(
        settings: settings,
        builder: (_) => homeScreenForPlatform(setupComplete: true),
      );
    }

    // Get base routes
    final routes = AppRoutes.getRoutes();

    // Check if route exists in base routes
    if (routes.containsKey(settings.name)) {
      final builder = routes[settings.name]!;
      final wrapTitle = backWrapTitle(settings.name);
      return MaterialPageRoute(
        settings: settings,
        builder: wrapTitle == null
            ? builder
            : (context) =>
                  backWrapped(title: wrapTitle, child: builder(context)),
      );
    }

    // Handle parametric routes
    switch (settings.name) {
      // File Manager with path parameter
      case AppRoutes.fileManagerPath:
        final fileManagerBuilder = routes[AppRoutes.fileManager];
        // Il file manager può essere messo da parte: senza questa
        // guardia il `!` qui sotto sarebbe un crash su un deep link.
        if (args is String && fileManagerBuilder != null) {
          // TODO: Create FileManagerScreen with initialPath parameter
          return MaterialPageRoute(
            builder: fileManagerBuilder,
            settings: settings,
          );
        }
        return _errorRoute(settings);

      // La modifica non è più una schermata: è l'editor che si apre dalla
      // riga dell'automazione, dove si sta già guardando quella giusta.
      // Questa rotta porta all'elenco. Con l'area messa da parte l'elenco
      // non ha rotta: prima il `!` qui era un crash.
      case AppRoutes.automationEdit:
        final automationBuilder = routes[AppRoutes.automation];
        if (args is String && automationBuilder != null) {
          return MaterialPageRoute(
            builder: automationBuilder,
            settings: settings,
          );
        }
        return _errorRoute(settings);

      // Future routes placeholders. Le sottorotte delle impostazioni non
      // sono più qui: `/settings/appearance`, `/settings/automation` e
      // `/settings/api-keys` portano alla loro scheda come le altre
      // (AppRoutes.settingsSubRoutes), e la mappa le prende prima.
      case AppRoutes.automationCreate:
      case AppRoutes.about:
      case AppRoutes.help:
        return _comingSoonRoute(settings);

      // 404 - Route not found
      default:
        return _errorRoute(settings);
    }
  }

  /// A route that does not exist (an old link, a typo in a chat chip).
  static Route<dynamic> _errorRoute(RouteSettings settings) {
    return MaterialPageRoute(
      builder: (context) => _NoticePage(
        icon: Icons.explore_off_outlined,
        title: context.l10n.rgNotFound,
        text: context.l10n.rgDeadLink('${settings.name}'),
      ),
      settings: settings,
    );
  }

  /// A route reserved for something not built yet.
  static Route<dynamic> _comingSoonRoute(RouteSettings settings) {
    return MaterialPageRoute(
      builder: (context) => _NoticePage(
        icon: Icons.construction,
        title: context.l10n.rgNotYet,
        text: context.l10n.rgNotYetText,
      ),
      settings: settings,
    );
  }
}

/// The page for «not found» and «not yet»: the app's own look, Italian,
/// and the same ways out as every page (back, the brand, Esc, and a
/// button home). They were English pages with red and orange app bars.
class _NoticePage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;

  const _NoticePage({
    required this.icon,
    required this.title,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return PageEscapeScope(
      child: Scaffold(
        backgroundColor: HudTheme.background,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppTitleBar(
                child: const Padding(
                  padding: EdgeInsets.fromLTRB(12, 10, 12, 0),
                  child: PageNavCluster(),
                ),
              ),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, color: HudTheme.accent, size: 56),
                        const SizedBox(height: 16),
                        PageTitle(
                          child: Text(
                            title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          text,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                        const SizedBox(height: 24),
                        FilledButton.icon(
                          onPressed: () => goToDashboard(context),
                          icon: const Icon(Icons.space_dashboard_outlined),
                          label: Text(context.l10n.ctBackToBoard),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The app navigator's [RouteObserver], for pages that want to be told when
/// they are covered or uncovered ([RouteAware]).
///
/// It used to print «[PUSH] None → /» and «[POP] …» on every navigation, to
/// stdout in release builds too (debugPrint is not stripped there), for an
/// analytics service that never existed. It says nothing now; main.dart
/// still installs it.
class AppRouteObserver extends RouteObserver<PageRoute<dynamic>> {}

/// Route middleware for authentication, permissions, etc.
class RouteMiddleware {
  RouteMiddleware._();

  /// Check if user can access a route
  static bool canAccess(String routeName, {BuildContext? context}) {
    // TODO: Implement permission checks

    // Example: Some routes might require root access
    final restrictedRoutes = [
      AppRoutes.packages, // Might need sudo
      // Add more as needed
    ];

    if (restrictedRoutes.contains(routeName)) {
      // Check if user has permissions
      // For now, allow all
      return true;
    }

    return true;
  }

  /// Get redirect route if access is denied
  static String? getRedirectRoute(String routeName) {
    if (!canAccess(routeName)) {
      // Redirect to dashboard if denied
      return AppRoutes.dashboard;
    }
    return null;
  }
}

/// Route arguments helper classes
class FileManagerArguments {
  final String? initialPath;
  final bool showHidden;

  const FileManagerArguments({this.initialPath, this.showHidden = false});
}

class AutomationEditArguments {
  final String automationId;

  const AutomationEditArguments({required this.automationId});
}

/// Wraps a back-less tab screen in a titled bar with a back button so a pushed
/// route always has a way home.
class _BackScaffold extends StatelessWidget {
  final String title;
  final Widget child;

  const _BackScaffold({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return PageEscapeScope(
      child: Scaffold(
        // The bar of the page is the window's title bar too: − □ × at its
        // end, the drag on its empty stretch.
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: ColoredBox(
            color: HudTheme.background,
            child: AppTitleBar(
              child: AppBar(
                leading: const PageNavCluster(),
                // Tre figli ora: hamburger, «Indietro» e il marchio. AppBar
                // stringe leading in un tightFor(width:), quindi il terzo
                // verrebbe tagliato.
                leadingWidth: 144,
                // AppBar flags its title as a header by itself (what Orca
                // reads); this adds the level, which is what Android
                // reads. One node, read once.
                title: PageTitle.inAppBar(child: Text(title)),
                backgroundColor: HudTheme.background,
                foregroundColor: Colors.white,
                elevation: 0,
              ),
            ),
          ),
        ),
        body: child,
      ),
    );
  }
}
