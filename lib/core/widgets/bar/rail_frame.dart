import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../navigation/navigation_service.dart';
import '../../window/window_chrome.dart';
import 'app_rail.dart';
import 'bar_metrics.dart';

/// Marks the app's own window, where the Binario belongs: `WindowCorners`
/// puts it above the pages. A detached panel, the phone's face and a page
/// mounted by itself in a test have none, and so no Binario.
class BarHost extends InheritedWidget {
  const BarHost({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BarHost>() != null;

  /// The systems with a window of ours.
  static bool get desktop => switch (defaultTargetPlatform) {
    TargetPlatform.linux ||
    TargetPlatform.macOS ||
    TargetPlatform.windows => true,
    _ => false,
  };

  @override
  bool updateShouldNotify(BarHost oldWidget) => false;
}

/// How a page of the computer comes in: it fades, and the Binario, which
/// every page carries at the same place, seems never to move.
///
/// The Binario is here and not above the navigator because a dialog, a sheet
/// and a menu must cover it, and because `lib/main.dart` stays as it is.
class BarPageTransitionsBuilder extends PageTransitionsBuilder {
  const BarPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final page = RailFrame(route: route, child: child);
    return FadeTransition(
      opacity: MediaQuery.disableAnimationsOf(context)
          ? kAlwaysCompleteAnimation
          : animation.drive(CurveTween(curve: Curves.easeOut)),
      child: page,
    );
  }
}

/// A page with the Binario at its left: the page keeps the whole window for
/// its background and finds the Binario's room in the left padding of its
/// `MediaQuery`, so its `SafeArea` is enough.
class RailFrame extends StatelessWidget {
  final PageRoute<dynamic> route;
  final Widget child;

  const RailFrame({super.key, required this.route, required this.child});

  /// Whether the page around [context] has the Binario beside it.
  static bool isShown(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_RailScope>()?.shown ?? false;

  @override
  Widget build(BuildContext context) {
    final hosted = BarHost.of(context) && !route.fullscreenDialog;
    return ValueListenableBuilder<ShellHandle?>(
      valueListenable: NavigationService().shellOnTop,
      child: child,
      builder: (context, shell, child) {
        // No shell, nowhere to go: the setup wizard.
        final shown = hosted && shell != null;
        final media = MediaQuery.of(context);
        EdgeInsets room(EdgeInsets p) =>
            shown ? p.copyWith(left: p.left + BarMetrics.railInset) : p;
        // Always the same tree: the page keeps its state when the Binario
        // comes and goes.
        return _RailScope(
          shown: shown,
          child: Stack(
            fit: StackFit.expand,
            children: [
              MediaQuery(
                data: media.copyWith(
                  padding: room(media.padding),
                  viewPadding: room(media.viewPadding),
                ),
                child: child!,
              ),
              if (shown) RailPlace(route: route),
            ],
          ),
        );
      },
    );
  }
}

/// The Binario where it always is: at the left of a page, and above the
/// barrier of an open Isola or Core, which it must not lose.
class RailPlace extends StatelessWidget {
  final ModalRoute<dynamic>? route;

  const RailPlace({super.key, required this.route});

  @override
  Widget build(BuildContext context) => Positioned(
    left: BarMetrics.margin,
    top: BarMetrics.margin,
    bottom: BarMetrics.margin,
    width: BarMetrics.railWidth,
    child: AppRail(page: route),
  );
}

class _RailScope extends InheritedWidget {
  final bool shown;

  const _RailScope({required this.shown, required super.child});

  @override
  bool updateShouldNotify(_RailScope oldWidget) => oldWidget.shown != shown;
}

/// Keeps the traffic lights of a Mac at the top of the Binario for as long as
/// there is one; the setup wizard, which has none, leaves them to macOS. Says
/// nothing on the other systems ([WindowChrome.placeLights]).
class RailLights extends StatefulWidget {
  final WindowChrome chrome;
  final Widget child;

  const RailLights({super.key, required this.chrome, required this.child});

  @override
  State<RailLights> createState() => _RailLightsState();
}

class _RailLightsState extends State<RailLights> {
  final _shell = NavigationService().shellOnTop;

  void _place() => widget.chrome.placeLights(
    _shell.value == null
        ? null
        : const Offset(BarMetrics.lightsX, BarMetrics.lightsY),
  );

  @override
  void initState() {
    super.initState();
    _shell.addListener(_place);
    _place();
  }

  @override
  void didUpdateWidget(RailLights old) {
    super.didUpdateWidget(old);
    if (old.chrome != widget.chrome) _place();
  }

  @override
  void dispose() {
    _shell.removeListener(_place);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
