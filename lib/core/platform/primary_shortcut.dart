import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'host_os.dart';

/// The OS a shortcut is built for: [os] when given, else Flutter's target
/// platform (which tests switch with `debugDefaultTargetPlatformOverride`).
HostOs _shortcutOs(HostOs? os) =>
    os ??
    switch (defaultTargetPlatform) {
      TargetPlatform.macOS => HostOs.macos,
      TargetPlatform.linux => HostOs.linux,
      TargetPlatform.windows => HostOs.windows,
      TargetPlatform.android => HostOs.android,
      _ => HostOs.other,
    };

/// Keys whose ⌘ binding belongs to the macOS menu (minimise, hide, quit,
/// close): on a Mac these shortcuts stay on Ctrl, so the app neither
/// steals them nor loses its own.
final Set<LogicalKeyboardKey> macSystemCommandKeys = {
  LogicalKeyboardKey.keyM,
  LogicalKeyboardKey.keyH,
  LogicalKeyboardKey.keyQ,
  LogicalKeyboardKey.keyW,
};

bool _useCmd(HostOs os, LogicalKeyboardKey? key, bool shift) =>
    os == HostOs.macos &&
    !(key != null && !shift && macSystemCommandKeys.contains(key));

/// A shortcut on the primary modifier: ⌘ on macOS, Ctrl everywhere else
/// (and on a Mac for [macSystemCommandKeys] without Shift).
SingleActivator primaryActivator(
  LogicalKeyboardKey key, {
  bool shift = false,
  bool includeRepeats = true,
  HostOs? os,
}) {
  final mac = _useCmd(_shortcutOs(os), key, shift);
  return SingleActivator(
    key,
    control: !mac,
    meta: mac,
    shift: shift,
    includeRepeats: includeRepeats,
  );
}

/// How the primary modifier is written in a hint: `⌘` or `Ctrl`. Pass
/// the shortcut's [key] (and [shift]) so a system-reserved key reads Ctrl.
String primaryLabel({
  HostOs? os,
  LogicalKeyboardKey? key,
  bool shift = false,
}) => _useCmd(_shortcutOs(os), key, shift) ? '⌘' : 'Ctrl';
