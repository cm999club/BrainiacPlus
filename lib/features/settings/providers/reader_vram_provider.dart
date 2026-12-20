import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/ollama_admin.dart';

/// SharedPreferences key of the measures, apart from the settings JSON:
/// they are facts of this machine, not choices.
const kReaderVramPrefsKey = 'image_reader_vram_v1';

/// What an image reader took when Ollama had it loaded: in all, with its
/// context (`/api/ps` `size`), and the part of it on the GPU (`size_vram`).
class ReaderMeasure {
  const ReaderMeasure({required this.totalBytes, required this.gpuBytes});

  final int totalBytes;

  /// Less than [totalBytes] when part of it ran on the CPU.
  final int gpuBytes;

  Map<String, Object?> toJson() => {'total': totalBytes, 'gpu': gpuBytes};

  /// Null for anything that is not a measure.
  static ReaderMeasure? tryParse(Object? json) {
    if (json is! Map) return null;
    final total = json['total'];
    final gpu = json['gpu'];
    if (total is! int || gpu is! int || total <= 0 || gpu < 0) return null;
    return ReaderMeasure(totalBytes: total, gpuBytes: gpu);
  }

  @override
  bool operator ==(Object other) =>
      other is ReaderMeasure &&
      other.totalBytes == totalBytes &&
      other.gpuBytes == gpuBytes;

  @override
  int get hashCode => Object.hash(totalBytes, gpuBytes);

  @override
  String toString() => 'ReaderMeasure($totalBytes, gpu $gpuBytes)';
}

/// How much memory each image reader really takes on this machine (spec
/// 2026-11-20-images-settings, «Modello dei dati»): the catalog's peak is
/// an estimate, and the reader rows say «misurato su questa R9700» once
/// Ollama has had the model loaded.
///
/// Per model that reads images, the load with the largest total is kept,
/// with its GPU share: the worst case is the one that tells whether it
/// fits. Kept across restarts in SharedPreferences, read and written inside
/// try/catch (a missing prefs plugin leaves it empty). Not autoDispose: a
/// measure taken while the page was open must not be lost with it.
class ReaderVram extends Notifier<Map<String, ReaderMeasure>> {
  /// Completes when the saved measures have been read. Tests wait on it.
  late Future<void> loaded;

  /// Completes when the last [record] has been written. Tests wait on it.
  Future<void> saved = Future.value();

  @override
  Map<String, ReaderMeasure> build() {
    loaded = _load();
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kReaderVramPrefsKey);
      if (raw == null) return;
      final json = jsonDecode(raw);
      if (json is! Map) return;
      final saved = <String, ReaderMeasure>{
        for (final MapEntry(:key, :value) in json.entries)
          if (key is String && ReaderMeasure.tryParse(value) != null)
            key: ReaderMeasure.tryParse(value)!,
      };
      if (saved.isEmpty) return;
      // A measure taken while this was loading may be larger.
      state = {
        ...saved,
        for (final MapEntry(:key, :value) in state.entries)
          if (value.totalBytes > (saved[key]?.totalBytes ?? 0)) key: value,
      };
    } catch (_) {
      // A corrupt entry is no measure.
    }
  }

  /// One read of Ollama's inventory: every loaded model that reads images
  /// and is bigger than its last measure becomes the measure.
  void record(List<OllamaInstalledModel>? inventory) {
    if (inventory == null) return;
    var next = state;
    for (final m in inventory) {
      final total = m.loadedTotalBytes;
      if (!m.seesImages || !m.isLoaded || total == null || total <= 0) {
        continue;
      }
      final seen = next[m.name];
      if (seen != null && seen.totalBytes >= total) continue;
      next = {
        ...next,
        m.name: ReaderMeasure(
          totalBytes: total,
          gpuBytes: m.loadedVramBytes ?? 0,
        ),
      };
    }
    if (identical(next, state)) return;
    state = next;
    saved = _save(next);
  }

  Future<void> _save(Map<String, ReaderMeasure> measures) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kReaderVramPrefsKey,
        jsonEncode({
          for (final MapEntry(:key, :value) in measures.entries)
            key: value.toJson(),
        }),
      );
    } catch (_) {
      // A measure not saved is taken again at the next load.
    }
  }
}

final readerVramProvider =
    NotifierProvider<ReaderVram, Map<String, ReaderMeasure>>(ReaderVram.new);
