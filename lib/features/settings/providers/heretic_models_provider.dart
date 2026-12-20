import 'dart:io';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/heretic/heretic_local_models.dart';
import '../../../core/heretic/io/heretic_model_scan.dart';
import '../../../core/services/bookkeeping_io.dart' show appHomeDir;

/// Where Heretic's card looks for models on this machine; a fake in tests.
final hereticScanRootsProvider = Provider<HereticScanRoots>(
  (ref) => HereticScanRoots.of(appHomeDir() ?? '/', Platform.environment),
);

/// The models already on this machine, usable ones first, read in an
/// isolate (a cache full of models is many folders). Read when the card's
/// model step shows, again on «Aggiorna» ([Ref.invalidate]).
final hereticLocalModelsProvider =
    FutureProvider.autoDispose<List<HereticLocalModel>>((ref) {
      final roots = ref.watch(hereticScanRootsProvider);
      return Isolate.run(() => scanHereticModels(roots));
    });

/// What one folder the person chose is, read off the UI thread; a fake in
/// tests.
final hereticFolderInspectorProvider =
    Provider<Future<HereticLocalModel?> Function(String path)>(
      (ref) => inspectHereticFolder,
    );
