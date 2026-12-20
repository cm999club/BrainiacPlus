import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/extended_settings.dart';
import '../services/extended_settings_storage.dart';

final extendedSettingsStorageProvider = Provider<ExtendedSettingsStorage>(
  (ref) => ExtendedSettingsStorage(),
);

final extendedSettingsProvider =
    StateNotifierProvider<ExtendedSettingsController, ExtendedAppSettings>(
      (ref) =>
          ExtendedSettingsController(ref.read(extendedSettingsStorageProvider)),
    );

class ExtendedSettingsController extends StateNotifier<ExtendedAppSettings> {
  ExtendedSettingsController(this._storage)
    : super(const ExtendedAppSettings()) {
    _load();
  }

  final ExtendedSettingsStorage _storage;
  bool _loaded = false;

  bool get isLoaded => _loaded;

  final Completer<void> _ready = Completer<void>();

  /// Completes once the saved settings are read (or found missing). For a
  /// choice made at startup that must not use the defaults by mistake, such
  /// as Bram's first wizard phrase after the person turned it off.
  Future<void> get ready => _ready.future;

  Future<void> _load() async {
    try {
      final stored = await _storage.load();
      if (stored != null) {
        state = stored;
      }
    } finally {
      _loaded = true;
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<void> setSettings(ExtendedAppSettings settings) async {
    state = settings;
    await _storage.save(settings);
  }

  Future<void> clear() async {
    state = const ExtendedAppSettings();
    await _storage.clear();
  }
}
