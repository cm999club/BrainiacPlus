import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers/app_update_provider.dart';
import '../ai_assistant/controllers/background_agents_provider.dart';
import '../ai_assistant/controllers/interaction_broker_provider.dart';
import '../ai_assistant/services/outgoing_scrub.dart' show scrubSecretValues;
import '../settings/providers/extended_settings_provider.dart';
import 'core_notices.dart';
import 'window/core_window_frame.dart';

/// The Core outside the window has said it is there and that it is the only
/// one: the GNOME extension with its first frame, the Core's own window on
/// macOS and Windows. An extension installed before 29/12/2026 never says it:
/// it still steps aside while the app's window is in sight, and an app that
/// hid its own Core too would leave none at all.
final coreAliveProvider = StateProvider<bool>((ref) => false);

/// There is one Core and it is out there: nothing in the app draws another
/// (the user's rule of 2026-12-29). False where it cannot live, or is turned
/// off: there the app's own is the one.
final coreOutsideProvider = Provider<bool>(
  (ref) =>
      ref.watch(coreAliveProvider) &&
      ref.watch(extendedSettingsProvider.select((s) => s.coreOnScreen)),
);

/// The systems where the Core has a window of its own, made by the runner:
/// their desktops cannot be drawn in, as GNOME's can.
bool get coreHasOwnWindow => Platform.isMacOS || Platform.isWindows;

const kCorePlacePrefsKey = 'core_place_v1';

/// Where the person left that window, and how they keep it. Null until the
/// disk has answered: a frame sent before would put her in the usual corner
/// and then move her.
class CorePlaceNotifier extends StateNotifier<Map<String, Object?>?> {
  CorePlaceNotifier() : super(null) {
    _load();
  }

  Future<void> _load() async {
    Map<String, Object?> saved = const {};
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kCorePlacePrefsKey);
      final json = raw == null ? null : jsonDecode(raw);
      if (json is Map) saved = CoreFramePlace.of(json).toJson();
    } on Object {
      // Unreadable: the usual corner, closed.
    }
    if (mounted && state == null) state = saved;
  }

  Future<void> save(Map<Object?, Object?> raw) async {
    final place = CoreFramePlace.of(raw).toJson();
    state = place;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kCorePlacePrefsKey, jsonEncode(place));
    } on Object {
      // A Core that cannot remember its place still works.
    }
  }
}

final corePlaceProvider =
    StateNotifierProvider<CorePlaceNotifier, Map<String, Object?>?>(
      (ref) => CorePlaceNotifier(),
    );

const kCoreSeenPrefsKey = 'core_notices_seen_v1';

/// Which notices were read. Until the disk answers nothing is news: a Core
/// that counts yesterday's work again at every start is noise.
class CoreSeenNotifier extends StateNotifier<CoreSeen> {
  CoreSeenNotifier() : super(CoreSeen(since: DateTime.now())) {
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kCoreSeenPrefsKey);
      final saved = raw == null ? null : CoreSeen.fromJson(jsonDecode(raw));
      if (!mounted) return;
      if (saved == null) {
        await _save();
      } else {
        state = saved.reading(state.ids);
      }
    } on Object {
      // Unreadable: what ends from now on is news.
    }
  }

  void read(Iterable<String> ids) {
    if (ids.every(state.ids.contains)) return;
    state = state.reading(ids);
    _save();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kCoreSeenPrefsKey, jsonEncode(state.toJson()));
    } on Object {
      // Not saved: read again at the next start, nothing worse.
    }
  }
}

final coreSeenProvider = StateNotifierProvider<CoreSeenNotifier, CoreSeen>(
  (ref) => CoreSeenNotifier(),
);

/// Everything the Core has to tell, what waits for the person first.
final coreNoticesProvider = Provider<List<CoreNotice>>(
  (ref) => coreNoticesOf(
    tasks: ref.watch(backgroundAgentQueueProvider.select((s) => s.tasks)),
    asks: ref.watch(pendingInteractionsProvider).valueOrNull ?? const [],
    update: ref.watch(appUpdateStateProvider),
    seen: ref.watch(coreSeenProvider),
    now: DateTime.now(),
    isClean: (text) => scrubSecretValues(text) == text,
  ),
);
