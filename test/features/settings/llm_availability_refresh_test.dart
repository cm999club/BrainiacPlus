import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A backend that is down at first and comes up later — exactly what a
/// ds4ctl-managed server does.
class _LateBackend extends OllamaService {
  int probes = 0;
  _LateBackend() : super(baseUrl: 'http://127.0.0.1:1');

  @override
  Future<bool> isAnyBackendAvailable() async => ++probes >= 2;
}

void main() {
  test('availability heals itself: a backend that comes up later re-enables '
      'the composer without an app restart', () async {
    final backend = _LateBackend();
    final container = ProviderContainer(
      overrides: [
        llmClientProvider.overrideWithValue(backend),
        // Fast refresh so the test does not wait 8 real seconds.
        llmAvailabilityRefreshProvider.overrideWithValue(
          const Duration(milliseconds: 40),
        ),
      ],
    );
    addTearDown(container.dispose);

    // First probe: down — the historical frozen state.
    expect(await container.read(llmAvailabilityProvider.future), isFalse);

    // Wait past the refresh window: the provider must re-probe by itself.
    // Recomputation after invalidateSelf is lazy — awaiting .future forces
    // and awaits the fresh probe, exactly like a watching widget would.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(
      await container.read(llmAvailabilityProvider.future),
      isTrue,
      reason: 'the probe never re-ran: a late backend stays "down" forever',
    );
    expect(backend.probes, greaterThanOrEqualTo(2));
  });
}
