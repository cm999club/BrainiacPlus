import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How the person likes to read the output: kept from one project, and one
/// start of the app, to the next.
class ConsoleView {
  /// The column with the time of every line.
  final bool times;
  final double textSize;

  const ConsoleView({this.times = true, this.textSize = normalSize});

  static const normalSize = 12.5;
  static const minSize = 9.5;
  static const maxSize = 22.0;
}

class ConsoleViewController extends StateNotifier<ConsoleView> {
  ConsoleViewController() : super(const ConsoleView()) {
    unawaited(_load());
  }

  static const _timesKey = 'project_console_times';
  static const _sizeKey = 'project_console_text';
  bool _touched = false;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || _touched) return;
      state = ConsoleView(
        times: prefs.getBool(_timesKey) ?? true,
        textSize: (prefs.getDouble(_sizeKey) ?? ConsoleView.normalSize).clamp(
          ConsoleView.minSize,
          ConsoleView.maxSize,
        ),
      );
    } catch (_) {
      // Without its memory the console opens as it is the first time.
    }
  }

  void toggleTimes() =>
      _set(ConsoleView(times: !state.times, textSize: state.textSize));

  /// [steps] up (positive) or down; 0 goes back to the normal size.
  void resizeText(int steps) => _set(
    ConsoleView(
      times: state.times,
      textSize: steps == 0
          ? ConsoleView.normalSize
          : (state.textSize + steps).clamp(
              ConsoleView.minSize,
              ConsoleView.maxSize,
            ),
    ),
  );

  void _set(ConsoleView view) {
    _touched = true;
    state = view;
    unawaited(_save(view));
  }

  Future<void> _save(ConsoleView view) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_timesKey, view.times);
      await prefs.setDouble(_sizeKey, view.textSize);
    } catch (_) {
      // It stays as chosen until the app closes.
    }
  }
}

final consoleViewProvider =
    StateNotifierProvider<ConsoleViewController, ConsoleView>(
      (ref) => ConsoleViewController(),
    );
