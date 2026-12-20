import 'dart:io';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/ds4_model.dart';
import '../../../core/services/local_ai_presets.dart';
import 'ds4_providers.dart';
import 'engines_live_provider.dart';
import 'extended_settings_provider.dart';

/// A GGUF in DS4's `gguf/` folder.
class Ds4DiskModel {
  /// The file name, what `DS4_MODEL` gets (under `gguf/`).
  final String file;
  final int bytes;

  const Ds4DiskModel({required this.file, required this.bytes});

  /// The catalog's entry for it; null for a file the catalog does not know.
  Ds4Model? get model => Ds4Model.fromFile(file);
}

/// Lists DS4's GGUFs in a folder; a test hands its own.
typedef Ds4DiskLister = Future<List<Ds4DiskModel>> Function(String dir);

/// Files in `gguf/` that are not a model to load: vision encoders, the
/// DSpark draft, mmproj files, the pieces of a split model.
final _notAModel = RegExp(
  r'encoder|mmproj|dspark|layers\d',
  caseSensitive: false,
);

/// The GGUFs in [dir], by name, with their size; none when the folder is
/// not there. Encoders and drafts are left out: DS4 cannot load them as its
/// model.
Future<List<Ds4DiskModel>> listDs4DiskModels(String dir) async {
  final folder = Directory(dir);
  if (!await folder.exists()) return const [];
  final out = <Ds4DiskModel>[];
  await for (final e in folder.list(followLinks: true)) {
    final name = e.path.split('/').last;
    if (e is! File || !name.toLowerCase().endsWith('.gguf')) continue;
    if (_notAModel.hasMatch(name)) continue;
    out.add(Ds4DiskModel(file: name, bytes: await e.length()));
  }
  out.sort((a, b) => a.file.compareTo(b.file));
  return out;
}

final ds4DiskListerProvider = Provider<Ds4DiskLister>(
  (ref) => listDs4DiskModels,
);

/// The models DS4 has on disk, read when the menu asks.
final ds4DiskModelsProvider = FutureProvider.autoDispose<List<Ds4DiskModel>>((
  ref,
) {
  final dir = ref.watch(ds4ControlServiceProvider).modelsDir;
  return ref.watch(ds4DiskListerProvider)(dir);
});

/// The model DS4 holds (`/v1/models`), read only while DS4 answers — the
/// engines' probe says so — and again each time it comes up; null otherwise.
final ds4LoadedModelProvider =
    FutureProvider.autoDispose<({String id, String? name})?>((ref) async {
      final up = ref.watch(
        enginesLiveProvider.select(
          (live) => live.valueOrNull?.isUp(LocalAiBackend.ds4) ?? false,
        ),
      );
      if (!up) return null;
      return ref.watch(ds4ControlServiceProvider).loadedModel();
    });

/// The model DS4 is about, wherever its card and its tile name it: the one
/// it holds while it is up (`/v1/models`: it may have been started from a
/// terminal with another GGUF), else the one chosen in the card's menu,
/// loaded at the next start. Its maker's logo goes beside the model's name
/// (the tile's «Modello» row, the card's model line); the engine itself
/// shows DwarfStar's symbol (the user's choice, 2026-11-20 afternoon).
final ds4ShownModelProvider = Provider.autoDispose<String>((ref) {
  final held = ref.watch(ds4LoadedModelProvider).valueOrNull;
  return held?.id ??
      ref.watch(extendedSettingsProvider.select((s) => s.ds4ModelId));
});

/// The families of the catalog the DS4 build at [path] can load
/// ([Ds4Model.loadableArchs]), read off its binary in an isolate; null
/// when there is no binary there.
Future<Set<String>?> readDs4BuildArchs(String path) async {
  if (!await File(path).exists()) return null;
  return Isolate.run(
    () => Ds4Model.loadableArchs(File(path).readAsBytesSync()),
  );
}

/// Reads a DS4 build's families; tests hand it a fake.
final ds4BuildReaderProvider =
    Provider<Future<Set<String>?> Function(String path)>(
      (ref) => readDs4BuildArchs,
    );

/// The families the installed DS4 build loads, read when the menu or the
/// note asks: the July build in ~/ai/ds4 loads only DeepSeek V4, and a
/// GLM picked there failed after a three-minute start (review,
/// 2026-11-20). Null while unread, or without a binary: nothing is ruled
/// out then.
final ds4BuildArchsProvider = FutureProvider.autoDispose<Set<String>?>((ref) {
  final service = ref.watch(ds4ControlServiceProvider);
  return ref.watch(ds4BuildReaderProvider)(service.binaryPath);
});
