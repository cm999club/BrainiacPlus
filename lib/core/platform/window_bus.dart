import 'dart:async';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// How messages actually cross the process boundary.
///
/// Abstracted so the protocol above it can be tested by wiring two buses to
/// each other in memory. Without this seam the only way to exercise
/// cross-window messaging would be to launch real windows, which no test
/// can do.
abstract class WindowTransport {
  Future<void> send(int targetWindowId, String method, Object? arguments);

  /// Installs the single handler for messages arriving at this window.
  void listen(
    Future<Object?> Function(String method, Object? arguments, int from)?
    handler,
  );

  /// Ids of the currently open sub-windows. Meaningful in the main window.
  Future<List<int>> peers();
}

/// The real transport, on top of desktop_multi_window.
class DesktopWindowTransport implements WindowTransport {
  const DesktopWindowTransport();

  @override
  Future<void> send(int targetWindowId, String method, Object? arguments) =>
      DesktopMultiWindow.invokeMethod(targetWindowId, method, arguments);

  @override
  void listen(
    Future<Object?> Function(String method, Object? arguments, int from)?
    handler,
  ) {
    if (handler == null) {
      DesktopMultiWindow.setMethodHandler(null);
      return;
    }
    DesktopMultiWindow.setMethodHandler(
      (MethodCall call, int from) => handler(call.method, call.arguments, from),
    );
  }

  @override
  Future<List<int>> peers() => DesktopMultiWindow.getAllSubWindowIds();
}

/// Wire names. Small and fixed on purpose: this is a protocol between two
/// builds of the same app, and a typo here fails silently across a process
/// boundary where no stack trace will point at it.
abstract final class WindowWire {
  static const hello = 'panel.hello';
  static const bye = 'panel.bye';
  static const state = 'panel.state';
  static const action = 'panel.action';

  /// The main window's id in desktop_multi_window.
  static const mainWindowId = 0;
}

/// The main window's side: keeps track of live panels and pushes state to
/// them.
///
/// State flows one way — main publishes, panels render — and intent flows
/// back as named actions. A detached panel never owns state: there is one
/// queue, one chat, one truth, living in the main process.
class MainWindowBus {
  final WindowTransport _transport;

  MainWindowBus([this._transport = const DesktopWindowTransport()]);

  /// windowId → the panel id it declared.
  final Map<int, String> _panels = {};

  /// Last published payload per topic, so a panel that joins late is given
  /// the current state instead of an empty screen until something changes.
  final Map<String, Object?> _latest = {};

  final Map<String, void Function(Map<String, dynamic> args)> _actions = {};

  Iterable<int> get panelWindows => _panels.keys;
  String? panelOf(int windowId) => _panels[windowId];

  void start() {
    _transport.listen((method, arguments, from) async {
      final args = _asMap(arguments);
      switch (method) {
        case WindowWire.hello:
          _panels[from] = args['panel']?.toString() ?? '';
          // Hand over everything already known, immediately.
          for (final entry in _latest.entries) {
            unawaited(_sendState(from, entry.key, entry.value));
          }
        case WindowWire.bye:
          _panels.remove(from);
        case WindowWire.action:
          final name = args['name']?.toString();
          // The sender rides along, so a handler can act on the window that
          // asked (e.g. hide it when its panel docks back).
          if (name != null) {
            _actions[name]?.call({..._asMap(args['args']), 'fromWindow': from});
          }
      }
      return null;
    });
  }

  void stop() {
    _transport.listen(null);
    _panels.clear();
    _latest.clear();
  }

  /// Registers a handler for an action a panel can ask for.
  void onAction(String name, void Function(Map<String, dynamic> args) handler) {
    _actions[name] = handler;
  }

  /// Pushes [payload] to every open panel and remembers it for late joiners.
  Future<void> publish(String topic, Object? payload) async {
    _latest[topic] = payload;
    for (final windowId in _panels.keys.toList()) {
      await _sendState(windowId, topic, payload);
    }
  }

  Future<void> _sendState(int windowId, String topic, Object? payload) async {
    try {
      await _transport.send(windowId, WindowWire.state, {
        'topic': topic,
        'payload': payload,
      });
    } catch (e) {
      // A window closed between our last check and this send is normal, not
      // an error worth surfacing: drop it and stop talking to it.
      _panels.remove(windowId);
      debugPrint('finestra $windowId non raggiungibile, la dimentico: $e');
    }
  }
}

/// A detached panel's side: announces itself, receives state, sends intent.
class PanelWindowBus {
  final WindowTransport _transport;
  final String panelId;

  PanelWindowBus({
    required this.panelId,
    WindowTransport transport = const DesktopWindowTransport(),
  }) : _transport = transport;

  final Map<String, void Function(Object? payload)> _topics = {};

  /// Starts listening and tells the main window we exist. Call once.
  Future<void> join() async {
    _transport.listen((method, arguments, from) async {
      if (method != WindowWire.state) return null;
      final args = _asMap(arguments);
      final topic = args['topic']?.toString();
      if (topic != null) _topics[topic]?.call(args['payload']);
      return null;
    });
    await _transport.send(WindowWire.mainWindowId, WindowWire.hello, {
      'panel': panelId,
    });
  }

  void onState(String topic, void Function(Object? payload) handler) {
    _topics[topic] = handler;
  }

  /// Asks the main window to do something. Fire and forget: the result is
  /// the state that comes back, not a return value.
  Future<void> send(String action, [Map<String, dynamic> args = const {}]) =>
      _transport.send(WindowWire.mainWindowId, WindowWire.action, {
        'name': action,
        'args': args,
      });

  Future<void> leave() async {
    try {
      await _transport.send(WindowWire.mainWindowId, WindowWire.bye, null);
    } catch (_) {
      // The main window is gone; nothing left to tell.
    }
    _transport.listen(null);
  }
}

Map<String, dynamic> _asMap(Object? value) => switch (value) {
  Map<String, dynamic> m => m,
  Map m => m.map((k, v) => MapEntry(k.toString(), v)),
  _ => const {},
};
