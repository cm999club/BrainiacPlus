import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Asked before a jump that takes the open pages away all at once — every
/// `NavigationService.navigateToTab`, which pops each route above the shell:
/// the sidebar's destinations, the brands (`goToDashboard`), the chat's
/// «Impostazioni del motore», the model-down banner and the agent's chips
/// (`AppRoutes.navigateTo`) — and which no page's `PopScope` hears about. A
/// page with something to lose (the project page, with a panel holding
/// unsaved edits) registers here while it is on screen; the jump asks first
/// and stays when it says no.
///
/// Voice commands and the phone link (`NavigationService.navigateFromAnywhere`)
/// ask too, and so does «Esci davvero» when the window is closed
/// (`LinuxWindowLifecycleService`): a guard shows its question on its own
/// page, so the caller needs no screen of its own to ask on. The tray menu's
/// «Esci» is native (linux/runner) and quits without asking anybody.
///
/// «Indietro» and Esc need none of this: they pop through `maybePop`, which
/// the page's own `PopScope` answers.
class LeaveGuards {
  final List<Future<bool> Function()> _guards = [];

  /// The question being asked right now, if any (see [mayLeave]).
  Future<bool>? _asking;

  /// Adds [guard] — true lets the jump go, false keeps the page — and
  /// returns what removes it again (for the page's `dispose`).
  VoidCallback register(Future<bool> Function() guard) {
    _guards.add(guard);
    return () => _guards.remove(guard);
  }

  /// No page has registered: a jump has nobody to ask.
  bool get isEmpty => _guards.isEmpty;

  /// Asks every registered page, the one on top first: false as soon as one
  /// wants to stay, true when none does (or none is registered). A guard
  /// that throws has nothing to defend: it counts as a yes, so a broken page
  /// never traps the user on itself.
  ///
  /// One question at a time: a jump that comes while one is open (a second
  /// voice command, «Esci davvero» over a voice command) gets the same
  /// answer instead of stacking a second «Scartare le modifiche?». A question
  /// a page opened without this (its Esc, a panel's «Riaggancia») is the
  /// page's to share: its guard waits for that answer too.
  Future<bool> mayLeave() =>
      _asking ??= _askEach().whenComplete(() => _asking = null);

  Future<bool> _askEach() async {
    for (final guard in _guards.reversed.toList()) {
      bool stay;
      try {
        stay = !await guard();
      } catch (_) {
        stay = false;
      }
      if (stay) return false;
    }
    return true;
  }
}

/// The app's guards: one list, shared by the pages and the sidebar.
final leaveGuardsProvider = Provider<LeaveGuards>((ref) => LeaveGuards());
