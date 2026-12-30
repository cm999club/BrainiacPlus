import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:desktop_multi_window/desktop_multi_window.dart';

/// Whether this platform can open panel windows at all: desktop_multi_window
/// has no mobile implementation.
bool get supportsPanelWindows =>
    Platform.isLinux || Platform.isMacOS || Platform.isWindows;

/// Whether the person can tear a panel off into a window of its own. Not on
/// Windows: desktop_multi_window puts a second Flutter engine in the app's
/// process, and two engines there draw through one ANGLE renderer from two
/// threads, which kills the app (seen on a real PC, 2026-12-30). The Core
/// has a process of its own instead (windows/runner/core_process.h).
bool get canDetachPanels => supportsPanelWindows && !Platform.isWindows;

/// A view that can be torn off into its own OS window.
///
/// Each detached window runs a **separate Flutter engine in a separate
/// process**: nothing is shared with the main app — not providers, not the
/// database connection, not the model client. That is the whole constraint
/// of this feature, and it decides what can be detached: a panel qualifies
/// only if it can do its job from its own arguments plus the filesystem.
/// A panel that genuinely needs the running app's state — the agent queue —
/// can still be detached, but only because it mirrors that state over the
/// window bus and never pretends to own it.
enum DetachablePanel {
  /// Edits one file, reading and writing it directly.
  document('document', 'Documento', Size(780, 640)),

  /// A shell. It spawns its own process, so it needs nothing from the app.
  terminal('terminal', 'Terminale', Size(860, 540)),

  /// CPU / memory / disk, read from the kernel on its own schedule.
  monitor('monitor', 'Monitor di sistema', Size(520, 620)),

  /// The agent queue. It owns no state: it mirrors the main window over the
  /// window bus and sends its buttons back there as requests.
  agents('agents', 'Agenti', Size(560, 700)),

  /// The project list. It scans the disk itself; opening a project is sent
  /// back to the main window, which owns the chat and the run controller.
  projects('projects', 'Progetti', Size(480, 640)),

  /// The control center the tray opens. Not opened by [openPanelWindow]:
  /// the runner owns its window (linux/runner/control_center.cc) and starts
  /// it with this panel's id. It mirrors the app over a channel of its own.
  control('control', 'Centro di controllo', Size(452, 712)),

  /// The Core on the desktop of macOS and Windows. The runner owns its
  /// window too (macos/Runner/CoreWindow.swift, windows/runner/
  /// core_window.cpp); its size is kCoreWindowSize.
  core('core', 'Core', Size(620, 460));

  const DetachablePanel(this.id, this.title, this.defaultSize);

  final String id;
  final String title;
  final Size defaultSize;

  static DetachablePanel? byId(String? id) {
    for (final panel in values) {
      if (panel.id == id) return panel;
    }
    return null;
  }
}

/// What a detached window is told at launch. Deliberately a flat JSON map:
/// it crosses a process boundary as a command-line argument.
class PanelWindowArgs {
  final DetachablePanel panel;

  /// Free-form extras the panel needs — a file path, a working directory.
  final Map<String, String> extras;

  const PanelWindowArgs(this.panel, {this.extras = const {}});

  String get title =>
      extras['title']?.isNotEmpty == true ? extras['title']! : panel.title;

  String encode() => jsonEncode({'panel': panel.id, ...extras});

  /// Reads the launch argument back.
  ///
  /// Returns null when the payload names no panel we know — an unknown id
  /// must open nothing rather than a blank window the user has to guess at.
  /// A payload with a `path` and no `panel` is the original document-window
  /// format, from before panels existed: still honoured, so windows opened
  /// by an older build keep working.
  static PanelWindowArgs? decode(String argument) {
    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(argument);
      data = decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return null;
    }

    final extras = <String, String>{
      for (final entry in data.entries)
        if (entry.key != 'panel' && entry.value != null)
          entry.key: entry.value.toString(),
    };

    final panel = DetachablePanel.byId(data['panel']?.toString());
    if (panel != null) return PanelWindowArgs(panel, extras: extras);

    if (extras['path']?.isNotEmpty == true) {
      return PanelWindowArgs(DetachablePanel.document, extras: extras);
    }
    return null;
  }
}

/// Opens [args] in a new OS window and returns its id.
///
/// Throws whatever the platform throws: callers show the reason instead of
/// leaving the user tapping a button that silently does nothing.
Future<int> openPanelWindow(
  PanelWindowArgs args, {
  Offset at = const Offset(140, 140),
}) async {
  if (Platform.isWindows) {
    throw UnsupportedError(
      'su Windows le finestre separate non ci sono ancora',
    );
  }
  final window = await DesktopMultiWindow.createWindow(args.encode());
  await window.setFrame(at & args.panel.defaultSize);
  await window.setTitle(args.title);
  await window.show();
  return window.windowId;
}

/// Hides a detached window (never closes it: see the runner). Best-effort.
Future<void> hidePanelWindow(int windowId) async {
  try {
    await WindowController.fromWindowId(windowId).hide();
  } catch (_) {}
}
