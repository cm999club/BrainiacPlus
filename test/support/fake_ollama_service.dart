import 'package:brainiac_plus/core/services/ollama_service.dart';

/// The client «Prova la connessione» talks to, faked: it says whether the
/// server is reachable and how the test token went, and keeps the model
/// each token asked for. No socket opens.
class FakeOllamaService extends OllamaService {
  FakeOllamaService({required bool reachable, GenerationProbe? generation})
    : this.later(Future.value(reachable), generation: generation);

  /// La risposta arriva quando la si completa: una prova ancora in corso.
  FakeOllamaService.later(this.reachable, {this.generation})
    : super(baseUrl: 'http://fake');

  final Future<bool> reachable;

  /// Com'è andato il token di prova; null = generato.
  final GenerationProbe? generation;

  /// Il modello chiesto a ogni token di prova, nell'ordine; null = quello
  /// del server.
  final probedModels = <String?>[];

  @override
  Future<bool> isAvailable() => reachable;

  @override
  Future<GenerationProbe> probeGeneration({
    Duration timeout = const Duration(seconds: 120),
    String? modelOverride,
  }) async {
    probedModels.add(modelOverride);
    return generation ??
        GenerationProbe.ok(
          model: modelOverride ?? 'qwen3:32b',
          elapsed: const Duration(milliseconds: 300),
        );
  }
}
