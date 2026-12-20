import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:marionette_flutter/marionette_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/l10n/app_language.dart';
import 'core/l10n/l10n.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/text_size.dart';
import 'core/platform/panel_windows.dart' show supportsPanelWindows;
import 'features/dashboard/screens/panel_window.dart';
import 'routes/home_for_platform.dart';
import 'routes/route_generator.dart';
import 'core/debug/error_reporter.dart';
import 'core/debug/error_overlay.dart';
import 'core/window/window_corners.dart';
import 'core/services/notification_service.dart';

void main(List<String> args) {
  // A detached panel re-launches this same executable as a sub-window with
  // ['multi_window', <windowId>, <jsonArgument>]. That argument says WHICH
  // panel to be, so one entry point serves every detachable view instead of
  // growing a branch per window type.
  //
  // The sub-window boots only its panel: no dashboard, no scheduler, no
  // error overlay. It is a separate process with a separate Flutter engine,
  // and pretending otherwise would start a second copy of the whole app
  // every time the user tears off a terminal.
  //
  // Only where panel windows exist: on Android the arguments can come from
  // whoever launches the app, and a panel there would be a desktop screen
  // on the phone.
  if (supportsPanelWindows && args.isNotEmpty && args.first == 'multi_window') {
    WidgetsFlutterBinding.ensureInitialized();
    final argument = args.length > 2 ? args[2] : '{}';
    runApp(PanelWindowApp.fromArgument(argument));
    return;
  }

  runWithErrorReporting(() async {
    // Debug builds install Marionette's binding so a coding agent can tap,
    // type, scroll and screenshot the running app over the VM service
    // (marionette_mcp). Release builds never carry it: the agent hook is a
    // development tool, not a feature of the assistant.
    if (kDebugMode) {
      MarionetteBinding.ensureInitialized();
    } else {
      WidgetsFlutterBinding.ensureInitialized();
    }

    // Best-effort: system notifications are optional infrastructure.
    try {
      await LocalSystemNotifier().init();
    } catch (_) {}

    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      // `details`, not `details.exception`: the exception alone says "A
      // RenderFlex overflowed by 9.5 pixels on the right" and nothing about
      // WHICH one — a message that costs an afternoon of guessing. The full
      // details carry the offending widget and where it was created.
      ErrorReporter.instance.report(details, details.stack, context: 'flutter');
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      ErrorReporter.instance.report(error, stack, context: 'platform');
      return true;
    };

    runApp(const ProviderScope(child: BrainiacPlusApp()));
  });
}

class BrainiacPlusApp extends ConsumerStatefulWidget {
  const BrainiacPlusApp({super.key});

  @override
  ConsumerState<BrainiacPlusApp> createState() => _BrainiacPlusAppState();
}

class _BrainiacPlusAppState extends ConsumerState<BrainiacPlusApp> {
  bool _isSetupComplete = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _checkSetupStatus();
  }

  Future<void> _checkSetupStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final isComplete = prefs.getBool('setup_completed') ?? false;
    setState(() {
      _isSetupComplete = isComplete;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // La lingua scelta in Impostazioni → Sistema → LINGUA; quella «del
    // sistema» è null e la risolve resolveSystemLocale.
    final locale = ref.watch(appLanguageProvider).locale;
    if (_isLoading) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }

    return MaterialApp(
      title: 'BrainiacPlus',
      locale: locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      localeListResolutionCallback: (systemLocales, _) =>
          resolveSystemLocale(systemLocales),
      scaffoldMessengerKey: scaffoldMessengerKey,
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeModeForPlatform(),
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        // La grandezza del testo scelta in Impostazioni → Sistema → ASPETTO.
        return WindowCorners(
          child: ErrorOverlay(child: AppTextScale(child: child)),
        );
      },

      // Quale faccia dell'app si apre: la plancia sul desktop, il microfono
      // sul telefono. La decisione vive in home_for_platform.dart, dove si
      // può testare — qui resta una riga.
      home: homeScreenForPlatform(setupComplete: _isSetupComplete),

      // Advanced route generator for parametric routes and error handling
      onGenerateRoute: RouteGenerator.generateRoute,

      // Route observer for analytics and debugging
      navigatorObservers: [AppRouteObserver()],

      // Fallback for unknown routes
      onUnknownRoute: (settings) {
        // La casa della piattaforma, non la plancia: sul telefono la plancia
        // non deve essere raggiungibile da nessun nome di rotta.
        return MaterialPageRoute(
          builder: (context) =>
              homeScreenForPlatform(setupComplete: _isSetupComplete),
        );
      },
    );
  }
}
