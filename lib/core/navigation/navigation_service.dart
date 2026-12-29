import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/notification_service.dart' show navigatorKey;
import 'leave_guards.dart';

/// What a shell shows: its main tab, and whether the conversation is open
/// over the dashboard. The Binario lights its place from this.
typedef ShellView = ({int tab, bool chat});

/// What a dashboard shell (DashboardScreen) offers to the rest of the app.
class ShellHandle {
  /// Shows a main tab (constants below); [settingsTab] picks the settings
  /// sub-tab when [tabIndex] is [NavigationService.tabSettings].
  final void Function(int tabIndex, {int? settingsTab}) selectTab;

  /// The dashboard itself: tab 0 with the chat closed.
  final VoidCallback goHome;

  /// The conversation, at the centre of the shell.
  final VoidCallback? openChat;

  /// The route the shell lives in, so «home» can pop exactly down to it.
  final ModalRoute<dynamic>? Function() route;

  /// What it shows now.
  final ValueNotifier<ShellView> view = ValueNotifier((
    tab: NavigationService.tabDashboard,
    chat: false,
  ));

  ShellHandle({
    required this.selectTab,
    required this.goHome,
    required this.route,
    this.openChat,
  });
}

/// Global navigation service to handle dashboard tab changes
/// without creating duplicate navigation stacks.
///
/// Shells register as a stack. It used to be one callback slot that every
/// DashboardScreen overwrote in initState and set to null in dispose: when
/// a second shell pushed by a route (/settings, /dashboard from a chat
/// chip) was popped, it wiped the slot of the shell below, and from then
/// on «torna alla plancia», Esc and voice navigation did nothing until the
/// app was restarted.
class NavigationService {
  static final NavigationService _instance = NavigationService._internal();
  factory NavigationService() => _instance;
  NavigationService._internal();

  final List<ShellHandle> _shells = [];

  /// The context to navigate from when the caller has none (voice, the
  /// phone link): the app's root navigator. Replaceable in tests.
  BuildContext? Function()? rootContext = () => navigatorKey.currentContext;

  /// The shell on top, if any. Detached panel windows have none.
  ShellHandle? get shell => _shells.isEmpty ? null : _shells.last;

  /// [shell], for who is drawn from it (the Binario).
  final ValueNotifier<ShellHandle?> shellOnTop = ValueNotifier(null);

  void attachShell(ShellHandle handle) {
    _shells.add(handle);
    _tellShell();
  }

  /// Removes [handle] only: a shell never unregisters another one.
  void detachShell(ShellHandle handle) {
    _shells.remove(handle);
    _tellShell();
  }

  /// Now, or after the frame when one is being built: a shell comes and goes
  /// in `initState` and `dispose`, where nobody may rebuild.
  void _tellShell() {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.idle) {
      shellOnTop.value = shell;
    } else {
      scheduler.addPostFrameCallback((_) => shellOnTop.value = shell);
    }
  }

  /// Shows [tabIndex] in the shell, closing whatever page, sheet or dialog
  /// sits above it first. Popping goes down to the shell's own route, not
  /// to the first route: on Android the first route is the phone screen
  /// and the shell is pushed above it.
  ///
  /// The pages that go away hear no `PopScope`, so the ones with something
  /// to lose are asked first ([LeaveGuards], from [context]'s provider
  /// scope): one that says no keeps everything where it was. With nobody to
  /// ask, the jump is done before this returns.
  Future<void> navigateToTab(
    BuildContext context,
    int tabIndex, {
    int? settingsTab,
  }) => _askThenNavigate(context, tabIndex, settingsTab: settingsTab);

  /// [navigateToTab], saying whether the jump was done: false when a page
  /// wanted to stay (or [context] went away while it was being asked).
  Future<bool> _askThenNavigate(
    BuildContext context,
    int tabIndex, {
    int? settingsTab,
  }) async {
    final guards = _leaveGuardsOf(context);
    if (guards != null && !guards.isEmpty) {
      if (!await guards.mayLeave() || !context.mounted) return false;
    }
    _navigate(context, tabIndex, settingsTab: settingsTab);
    return true;
  }

  /// The app's leave guards, when [context] sits under a provider scope.
  static LeaveGuards? _leaveGuardsOf(BuildContext context) {
    try {
      return ProviderScope.containerOf(
        context,
        listen: false,
      ).read(leaveGuardsProvider);
    } catch (_) {
      return null;
    }
  }

  void _navigate(BuildContext context, int tabIndex, {int? settingsTab}) {
    final s = shell;
    if (s == null) {
      // No shell in this window: the best «home» is the bottom of the stack.
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    _popToShell(context, s);
    if (tabIndex == tabDashboard) {
      s.goHome();
    } else {
      s.selectTab(tabIndex, settingsTab: settingsTab);
    }
  }

  /// Back to the dashboard: tab 0, chat closed, nothing on top. True when
  /// the jump was done, false when a page wanted to stay (see
  /// [navigateToTab]).
  Future<bool> goHome(BuildContext context) =>
      _askThenNavigate(context, tabDashboard);

  /// The conversation, from wherever you are. False when a page wanted to
  /// stay.
  Future<bool> openChat(BuildContext context) async {
    if (!await goHome(context)) return false;
    shell?.openChat?.call();
    return true;
  }

  /// [navigateToTab] for callers without a BuildContext (voice commands,
  /// the phone link), from the app's root navigator ([rootContext]). It asks
  /// the leave guards the same way: each one shows its question on its own
  /// page, so these callers need no screen of their own; a second call while
  /// a question is open waits for that answer instead of opening another
  /// dialog ([LeaveGuards.mayLeave]). True when the jump was done, false
  /// when a page said no or there is no shell to switch.
  ///
  /// With no root navigator it falls back to switching the tab in place,
  /// which pops nothing and so has nothing to ask.
  Future<bool> navigateFromAnywhere(int tabIndex) async {
    final context = rootContext?.call();
    if (context != null && context.mounted) {
      return _askThenNavigate(context, tabIndex);
    }
    final s = shell;
    if (s == null) return false;
    tabIndex == tabDashboard ? s.goHome() : s.selectTab(tabIndex);
    return true;
  }

  void _popToShell(BuildContext context, ShellHandle s) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final shellRoute = s.route();
    if (shellRoute == null || !shellRoute.isActive) {
      navigator.popUntil((route) => route.isFirst);
      return;
    }
    navigator.popUntil((route) => route == shellRoute);
  }

  /// Tab indices for easy reference
  static const int tabDashboard = 0;
  static const int tabTerminal = 1;
  static const int tabAutomation = 2;
  static const int tabFiles = 3;
  static const int tabSettings = 4;
}
