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

/// Whether the primary modifier is held: Ctrl, and on a Mac ⌘ too. For the
/// handlers that read the keyboard themselves instead of an activator.
bool primaryPressed() =>
    HardwareKeyboard.instance.isControlPressed ||
    (_shortcutOs(null) == HostOs.macos &&
        HardwareKeyboard.instance.isMetaPressed);

/// `Ctrl+N`, `Ctrl+Maiusc+N`, `Ctrl+Invio` as the interface writes them, in
/// its five languages.
final RegExp _writtenShortcut = RegExp(
  r'Ctrl\+(?:(?:Shift|Maiusc|Mayús)\+)?'
  r'(Invio|Intro|Enter|[A-Za-z](?![A-Za-zÀ-ÿ])|[,/])',
);

extension ShortcutWords on String {
  /// The shortcuts written in this text as this computer's keyboard has
  /// them: «Ctrl+N» becomes «⌘N» on a Mac and stays as it is elsewhere.
  /// Every text that names a shortcut goes through here before the screen
  /// (guard: `test/core/platform/shortcut_words_guard_test.dart`).
  String get withKeys => withKeysFor(_shortcutOs(null));

  /// [withKeys] for [os]. The keys the Mac's own menu holds stay on Ctrl,
  /// as in [primaryActivator]; M does not, because the voice key listens to
  /// ⌘M (`features/voice/voice_key.dart`).
  String withKeysFor(HostOs os) {
    if (os != HostOs.macos) return this;
    return replaceAllMapped(_writtenShortcut, (match) {
      final written = match[0]!;
      final key = match[1]!;
      final shift = written.split('+').length == 3;
      if (!shift && const {'H', 'Q', 'W'}.contains(key.toUpperCase())) {
        return written;
      }
      return '${shift ? '⇧' : ''}⌘${key.length > 1 ? '+' : ''}$key';
    });
  }
}
