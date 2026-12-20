import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Seeds the settings state without touching real storage.
class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// Il binding dei test risponde 400 a ogni richiesta HTTP: qui serve un
/// client vero, verso un server vero che non risponde.
class _RealHttp extends HttpOverrides {}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Un server che non risponde lasciava la spia su «Controllo…» per
  // sempre, e ogni rinfresco di 3 s apriva un'altra richiesta.
  group('le sonde di raggiungibilità si arrendono dopo 2 s', () {
    testWidgets('Ollama che non risponde è spento, non «in controllo»', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          ollamaProbeProvider.overrideWithValue(() => Completer<bool>().future),
        ],
      );
      final sub = container.listen(ollamaReachableProvider, (_, _) {});

      await tester.pump(const Duration(seconds: 3));

      expect(container.read(ollamaReachableProvider).valueOrNull, isFalse);
      sub.close();
      container.dispose();
      // Lo smaltimento di Riverpod passa da un timer a durata zero.
      await tester.pump(Duration.zero);
    });

    testWidgets('una sonda alla volta: il rinfresco parte quando la sonda '
        'finisce', (tester) async {
      var probes = 0;
      final container = ProviderContainer(
        overrides: [
          ollamaProbeProvider.overrideWithValue(() {
            probes++;
            return Completer<bool>().future;
          }),
        ],
      );
      final sub = container.listen(ollamaReachableProvider, (_, _) {});

      // 2 s di sonda + 3 s di attesa, e di nuovo: due sonde in 9 s, non tre.
      await tester.pump(const Duration(seconds: 9));

      expect(probes, 2);
      sub.close();
      container.dispose();
      // Lo smaltimento di Riverpod passa da un timer a durata zero.
      await tester.pump(Duration.zero);
    });

    test('il motore scelto che non risponde è «Spento», e la richiesta si '
        'chiude', () async {
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = <Socket>[];
      final hungUp = Completer<void>();
      void hangUp() {
        if (!hungUp.isCompleted) hungUp.complete();
      }

      silent.listen((socket) {
        accepted.add(socket);
        socket.listen((_) {}, onDone: hangUp, onError: (_) => hangUp());
      });
      addTearDown(() async {
        for (final s in accepted) {
          s.destroy();
        }
        await silent.close();
      });
      final container = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _SeedSettings(
              ExtendedAppSettings(
                aiBackendPreset: 'custom',
                ollamaEndpoint: 'http://127.0.0.1:${silent.port}',
                customModelName: 'qwen3:32b',
              ),
            ),
          ),
          // Una sonda sola: il rinfresco ne aprirebbe un'altra mentre si
          // aspetta che il client chiuda la prima.
          backendLiveRefreshProvider.overrideWithValue(
            const Duration(hours: 1),
          ),
        ],
      );
      addTearDown(container.dispose);

      // La sonda parte al primo ascolto: anche quello dentro la zona.
      final status = await HttpOverrides.runWithHttpOverrides(() {
        final sub = container.listen(backendLiveStatusProvider, (_, _) {});
        addTearDown(sub.close);
        return container
            .read(backendLiveStatusProvider.future)
            .timeout(const Duration(seconds: 10));
      }, _RealHttp());

      expect(status, BackendLiveStatus.offline);
      // Dire «Spento» non bastava: la richiesta restava aperta fino a 20
      // minuti, e la spia ne apre un'altra ogni 3 s. Il server non risponde
      // mai, quindi a chiudere è il client.
      await hungUp.future.timeout(const Duration(seconds: 3));
    });
  });

  // La spia del motore scelto la ripeteva solo la testata del motore, con un
  // timer suo, e la testata sta solo nella scheda Motore: chi la leggeva
  // altrove (la riga del registro in Sistema, la pagina del registro aperta
  // da lì) restava al valore letto all'apertura.
  group('la spia del motore scelto si ri-sonda da sé', () {
    ProviderContainer container(Future<bool> Function(String url) probe) =>
        ProviderContainer(
          overrides: [
            extendedSettingsProvider.overrideWith(
              (ref) => _SeedSettings(
                const ExtendedAppSettings(aiBackendPreset: 'ds4'),
              ),
            ),
            backendLiveProbeProvider.overrideWithValue(probe),
            backendLiveRefreshProvider.overrideWithValue(
              const Duration(seconds: 3),
            ),
          ],
        );

    testWidgets('ogni 3 s finché qualcuno la legge, sull\'indirizzo del '
        'motore scelto', (tester) async {
      var up = true;
      final asked = <String>[];
      final c = container((url) async {
        asked.add(url);
        return up;
      });
      final sub = c.listen(backendLiveStatusProvider, (_, _) {});
      await tester.pump();
      expect(
        c.read(backendLiveStatusProvider).valueOrNull,
        BackendLiveStatus.online,
      );
      expect(asked, [LocalAiPresets.ds4BaseUrl]);

      up = false;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(
        c.read(backendLiveStatusProvider).valueOrNull,
        BackendLiveStatus.offline,
      );
      expect(asked, hasLength(2));

      // Nessuno la legge più: nessuna sonda.
      sub.close();
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(seconds: 9));
      expect(asked, hasLength(2));
      c.dispose();
      await tester.pump(Duration.zero);
    });

    testWidgets('una sonda alla volta: il rinfresco parte quando la sonda '
        'finisce', (tester) async {
      var probes = 0;
      final c = container((_) {
        probes++;
        return Completer<bool>().future;
      });
      final sub = c.listen(backendLiveStatusProvider, (_, _) {});

      // 2 s di sonda + 3 s di attesa, e di nuovo: due sonde in 9 s, non tre.
      await tester.pump(const Duration(seconds: 9));

      expect(probes, 2);
      sub.close();
      c.dispose();
      await tester.pump(Duration.zero);
    });

    // Chi legge dice «spento» per un errore; la spia però non si fermava
    // più, se il rinfresco partiva solo da una sonda riuscita.
    testWidgets('una sonda che fallisce non ferma la spia', (tester) async {
      var probes = 0;
      final c = container((_) async {
        probes++;
        if (probes == 1) throw const SocketException('rifiutata');
        return true;
      });
      final sub = c.listen(backendLiveStatusProvider, (_, _) {});
      await tester.pump();
      expect(c.read(backendLiveStatusProvider).hasError, isTrue);

      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(probes, 2);
      expect(
        c.read(backendLiveStatusProvider).valueOrNull,
        BackendLiveStatus.online,
      );
      sub.close();
      c.dispose();
      await tester.pump(Duration.zero);
    });
  });
}
