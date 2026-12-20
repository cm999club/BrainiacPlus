import 'dart:convert';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/settings/providers/last_failover_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

FailoverEvent _event(DateTime at, {String model = 'qwen3:32b'}) =>
    FailoverEvent(
      at: at,
      fromUrl: 'http://127.0.0.1:8081',
      fromModel: 'qwen3.8-27b',
      toUrl: 'http://127.0.0.1:11434',
      toModel: model,
      cause: 'connessione rifiutata: il server non era acceso',
      outcome: FailoverOutcome.failed,
      failure: 'non ha il modello $model',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The 2026-10-11 hand-over happened a day before anyone looked: the last
  // one must outlive the app, or the routing view only knows about failures
  // nobody has asked about yet.
  test('the last hand-over is kept across restarts', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    first
        .read(lastFailoverProvider.notifier)
        .record(_event(DateTime(2026, 10, 11, 17, 24)));
    await first.read(lastFailoverProvider.notifier).saved;
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    await second.read(lastFailoverProvider.notifier).loaded;
    final back = second.read(lastFailoverProvider)!;
    expect(back.at, DateTime(2026, 10, 11, 17, 24));
    expect(back.failure, 'non ha il modello qwen3:32b');
  });

  test('a hand-over recorded before the stored one loads is not '
      'overwritten by the older one', () async {
    SharedPreferences.setMockInitialValues({
      LastFailoverNotifier.prefsKey: jsonEncode(
        _event(DateTime(2026, 10, 1), model: 'old').toJson(),
      ),
    });
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c
        .read(lastFailoverProvider.notifier)
        .record(_event(DateTime(2026, 10, 12), model: 'new'));
    await c.read(lastFailoverProvider.notifier).loaded;
    expect(c.read(lastFailoverProvider)!.toModel, 'new');
  });

  test('a corrupt stored entry reads as none', () async {
    SharedPreferences.setMockInitialValues({
      LastFailoverNotifier.prefsKey: '{not json',
    });
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await c.read(lastFailoverProvider.notifier).loaded;
    expect(c.read(lastFailoverProvider), isNull);
  });
}
