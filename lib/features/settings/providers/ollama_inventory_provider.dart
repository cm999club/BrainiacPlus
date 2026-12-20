import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/ollama_admin.dart';

/// Ollama's own API. Overridable in tests, so no widget test finds this
/// machine's models.
final ollamaAdminProvider = Provider<OllamaAdmin>((ref) => OllamaAdmin());

/// How often the inventory is read again; null = once. What is loaded
/// changes by itself (Ollama drops idle models), so it is re-read.
final ollamaInventoryRefreshProvider = Provider<Duration?>(
  (ref) => const Duration(seconds: 10),
);

/// Every installed Ollama model with its details; null when Ollama does not
/// answer. autoDispose: read only while the AI tab shows it, and the next
/// round starts when this one ends.
final ollamaInventoryProvider =
    FutureProvider.autoDispose<List<OllamaInstalledModel>?>((ref) async {
      final admin = ref.watch(ollamaAdminProvider);
      final refresh = ref.watch(ollamaInventoryRefreshProvider);
      var disposed = false;
      Timer? timer;
      ref.onDispose(() {
        disposed = true;
        timer?.cancel();
      });
      final models = await admin.installed();
      if (!disposed && refresh != null) {
        timer = Timer(refresh, ref.invalidateSelf);
      }
      return models;
    });
