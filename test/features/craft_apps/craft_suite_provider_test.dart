import 'dart:async';

import 'package:brainiac_plus/features/activity/controllers/activity_log_controller.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// One launch request as the service received it.
class LaunchCall {
  const LaunchCall(
    this.app,
    this.file,
    this.installed, [
    this.files = const [],
  ]);
  final CraftApp app;
  final String? file;

  /// The files opened together in one window.
  final List<String> files;
  final Map<String, CraftInstall>? installed;
}

class FakeCraftSuiteService extends CraftSuiteService {
  Map<String, CraftInstall> installs = const {};

  /// When set, installed() throws it instead of answering.
  Object? installedError;

  /// When set, installed() waits on it: lets a test look at the state while
  /// the read is in flight, or dispose in the middle of it.
  Completer<Map<String, CraftInstall>>? installedGate;

  CraftLaunchResult launchResult = const CraftLaunchResult.ok(
    'Aperta PhotoCraft',
  );
  Completer<CraftLaunchResult>? launchGate;

  int installedCalls = 0;
  final launches = <LaunchCall>[];

  /// Why the suite cannot run here; null (the default) = it can. Fixed, so
  /// the tests do not depend on this machine's flatpak.
  String? unavailable;

  @override
  String? get unavailableReason => unavailable;

  @override
  Future<Map<String, CraftInstall>> installed() async {
    installedCalls++;
    final gate = installedGate;
    if (gate != null) return gate.future;
    final error = installedError;
    if (error != null) throw error;
    return installs;
  }

  @override
  Future<CraftLaunchResult> launch(
    CraftApp app, {
    String? file,
    List<String> files = const [],
    Map<String, CraftInstall>? installed,
  }) async {
    launches.add(LaunchCall(app, file, installed, files));
    final gate = launchGate;
    if (gate != null) return gate.future;
    return launchResult;
  }
}

const photoInstall = CraftInstall(version: '0.8.2', installation: 'user');
const gridInstall = CraftInstall(version: '0.5.0', installation: 'user');

void main() {
  final photocraft = craftAppById('photocraft')!;
  late FakeCraftSuiteService service;

  setUp(() => service = FakeCraftSuiteService());

  CraftSuiteController controllerWith({List<ActivityEntry>? log}) {
    final c = CraftSuiteController(service, onActivity: log?.add);
    addTearDown(c.dispose);
    return c;
  }

  group('CraftSuiteState', () {
    test('parte vuoto, fermo e mai caricato', () {
      const s = CraftSuiteState();

      expect(s.installed, isEmpty);
      expect(s.loading, isFalse);
      expect(s.loaded, isFalse);
      expect(s.error, isNull);
      expect(s.isInstalled(photocraft), isFalse);
    });

    test('isInstalled guarda l\'id dell\'app', () {
      const s = CraftSuiteState(installed: {'photocraft': photoInstall});

      expect(s.isInstalled(photocraft), isTrue);
    });

    test('copyWith tiene l\'errore finché non lo si pulisce', () {
      const s = CraftSuiteState(error: 'flatpak non risponde');

      expect(s.copyWith(loading: true).error, 'flatpak non risponde');
      expect(s.copyWith(clearError: true).error, isNull);
      expect(s.copyWith(error: 'altro').error, 'altro');
    });
  });

  group('refresh', () {
    test('il costruttore non carica: decide la schermata quando', () async {
      final c = controllerWith();
      await Future<void>.delayed(Duration.zero);

      expect(service.installedCalls, 0);
      expect(c.state.loaded, isFalse);
      expect(c.state.loading, isFalse);
    });

    test('riuscito: installed e loaded, errore pulito', () async {
      final c = controllerWith();
      service.installedError = const CraftSuiteException('flatpak: boom');
      await c.refresh();
      expect(c.state.error, isNotNull);

      service.installedError = null;
      service.installs = {'photocraft': photoInstall, 'gridcraft': gridInstall};
      await c.refresh();

      expect(c.state.installed, {
        'photocraft': photoInstall,
        'gridcraft': gridInstall,
      });
      expect(c.state.loaded, isTrue);
      expect(c.state.loading, isFalse);
      expect(c.state.error, isNull);
    });

    test(
      'fallito: testo dell\'errore, loaded, la lista di prima resta',
      () async {
        final c = controllerWith();
        service.installs = {'photocraft': photoInstall};
        await c.refresh();

        service.installedError = const CraftSuiteException(
          'flatpak list non riuscito: error: permission denied',
        );
        await c.refresh();

        expect(
          c.state.error,
          'flatpak list non riuscito: error: permission denied',
        );
        expect(c.state.loaded, isTrue);
        expect(c.state.loading, isFalse);
        // Un guasto di lettura non disinstalla niente: la lista buona resta.
        expect(c.state.installed, {'photocraft': photoInstall});
      },
    );

    test('un errore inatteso diventa comunque un testo', () async {
      final c = controllerWith();
      service.installedError = StateError('timeout');

      await c.refresh();

      expect(c.state.error, startsWith('Non riesco a leggere'));
      expect(c.state.error, contains('timeout'));
      expect(c.state.loaded, isTrue);
      expect(c.state.loading, isFalse);
    });

    test('loading è vero solo mentre la lettura è in volo', () async {
      final gate = Completer<Map<String, CraftInstall>>();
      service.installedGate = gate;
      final c = controllerWith();
      final seen = <bool>[];
      c.addListener((s) => seen.add(s.loading), fireImmediately: false);

      final pending = c.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(c.state.loading, isTrue);
      expect(c.state.loaded, isFalse);

      gate.complete({'photocraft': photoInstall});
      await pending;

      expect(c.state.loading, isFalse);
      expect(c.state.loaded, isTrue);
      expect(seen, [true, false]);
    });

    group('due letture insieme: vince l\'ultima partita', () {
      late Completer<Map<String, CraftInstall>> older;
      late Completer<Map<String, CraftInstall>> newer;
      late CraftSuiteController c;
      late Future<void> first;
      late Future<void> second;

      setUp(() {
        c = controllerWith();
        // installed() legge il cancello quando parte: ognuna ha il suo.
        older = Completer();
        service.installedGate = older;
        first = c.refresh();
        newer = Completer();
        service.installedGate = newer;
        second = c.refresh();
        expect(service.installedCalls, 2);
      });

      test(
        'la vecchia che finisce dopo non rimette l\'elenco vecchio',
        () async {
          newer.complete({
            'photocraft': photoInstall,
            'gridcraft': gridInstall,
          });
          await second;
          // Prima dell'installazione: flatpak list partito prima, finito dopo.
          older.complete(const {});
          await first;

          expect(c.state.installed, {
            'photocraft': photoInstall,
            'gridcraft': gridInstall,
          });
          expect(c.state.loading, isFalse);
          expect(c.state.error, isNull);
        },
      );

      test('la vecchia che fallisce dopo non rimette un errore', () async {
        newer.complete({'photocraft': photoInstall});
        await second;
        older.completeError(const CraftSuiteException('flatpak: timeout'));
        await first;

        expect(c.state.error, isNull);
        expect(c.state.installed, {'photocraft': photoInstall});
      });

      test(
        'la vecchia che finisce prima non scrive niente: la nuova è ancora '
        'in volo, e chi aspetta la vecchia trova lo stato della nuova',
        () async {
          var firstDone = false;
          unawaited(first.then((_) => firstDone = true));

          older.complete(const {});
          await Future<void>.delayed(Duration.zero);
          expect(c.state.loading, isTrue);
          expect(c.state.loaded, isFalse);
          // Chi legge lo stato dopo l'await (l'agente, i controlli) non deve
          // trovarlo a metà: aspetta la lettura più nuova.
          expect(firstDone, isFalse);

          newer.complete({'photocraft': photoInstall});
          await first;
          expect(c.state.installed, {'photocraft': photoInstall});
          expect(c.state.loading, isFalse);
          expect(c.state.loaded, isTrue);
          await second;
        },
      );
    });
  });

  group('launch', () {
    test(
      'prima del primo caricamento legge, poi passa la lista letta '
      '(un\'AppImage del Launcher non si sa da dove aprirla senza)',
      () async {
        final c = controllerWith();
        service.installs = {'photocraft': photoInstall};

        await c.launch(photocraft);

        expect(service.installedCalls, 1);
        expect(service.launches.single.installed, {'photocraft': photoInstall});
      },
    );

    test('dopo un caricamento passa la lista che ha già', () async {
      final c = controllerWith();
      service.installs = {'photocraft': photoInstall};
      await c.refresh();

      await c.launch(photocraft);

      expect(service.launches.single.installed, {'photocraft': photoInstall});
      // Niente seconda lettura di flatpak per un clic su «Apri».
      expect(service.installedCalls, 1);
    });

    test('dopo un caricamento fallito non si fida della lista', () async {
      final c = controllerWith();
      service.installedError = const CraftSuiteException('flatpak: boom');
      await c.refresh();

      await c.launch(photocraft);

      // La lista vuota di un errore direbbe «non installata» a torto:
      // meglio che il servizio guardi da sé.
      expect(service.launches.single.installed, isNull);
    });

    test('riuscito: passa il file e lascia una voce nel registro', () async {
      final logged = <ActivityEntry>[];
      final c = controllerWith(log: logged);
      service.launchResult = const CraftLaunchResult.ok(
        'Aperta PhotoCraft con foto.png',
      );

      final result = await c.launch(
        photocraft,
        file: '/home/u/Immagini/foto.png',
      );

      expect(result.ok, isTrue);
      expect(service.launches.single.app.id, 'photocraft');
      expect(service.launches.single.file, '/home/u/Immagini/foto.png');
      expect(logged, hasLength(1));
      expect(logged.single.type, ActivityType.packages);
      expect(logged.single.title, 'App creativa aperta');
      expect(logged.single.description, 'Aperta PhotoCraft con foto.png');
    });

    test(
      'rifiutato: il motivo torna a chi ha chiesto, niente registro',
      () async {
        final logged = <ActivityEntry>[];
        final c = controllerWith(log: logged);
        service.launchResult = const CraftLaunchResult.failed(
          'PhotoCraft non è installata.',
        );

        final result = await c.launch(photocraft);

        expect(result.ok, isFalse);
        expect(result.message, 'PhotoCraft non è installata.');
        expect(logged, isEmpty);
      },
    );
  });

  group('dopo dispose', () {
    test('una lettura in volo non scrive lo stato', () async {
      final gate = Completer<Map<String, CraftInstall>>();
      service.installedGate = gate;
      final c = CraftSuiteController(service);

      final pending = c.refresh();
      c.dispose();
      gate.complete({'photocraft': photoInstall});

      // Senza la guardia su mounted questo lanciava «Tried to use
      // CraftSuiteController after dispose»: flatpak list può durare più
      // della schermata che l'ha chiesto.
      await expectLater(pending, completes);
    });

    test('un avvio in volo finisce e non tocca il registro', () async {
      final gate = Completer<CraftLaunchResult>();
      service.launchGate = gate;
      final logged = <ActivityEntry>[];
      final c = CraftSuiteController(service, onActivity: logged.add);

      final pending = c.launch(photocraft);
      c.dispose();
      gate.complete(const CraftLaunchResult.ok('Aperta PhotoCraft'));

      final result = await pending;
      expect(result.ok, isTrue);
      expect(logged, isEmpty);
    });
  });

  group('provider', () {
    test(
      'craftSuiteProvider usa il servizio del container e registra',
      () async {
        service.installs = {'photocraft': photoInstall};
        final container = ProviderContainer(
          overrides: [craftSuiteServiceProvider.overrideWithValue(service)],
        );
        addTearDown(container.dispose);

        final controller = container.read(craftSuiteProvider.notifier);
        // Leggere il provider non lancia flatpak: lo fa la schermata.
        expect(service.installedCalls, 0);

        await controller.refresh();
        expect(
          container.read(craftSuiteProvider).isInstalled(photocraft),
          isTrue,
        );

        await controller.launch(photocraft);

        final log = container.read(activityLogProvider);
        expect(log, hasLength(1));
        expect(log.single.type, ActivityType.packages);
        expect(log.single.description, 'Aperta PhotoCraft');
      },
    );

    group('l\'agente legge e apre da un elenco fresco', () {
      late ProviderContainer container;

      setUp(() {
        container = ProviderContainer(
          overrides: [craftSuiteServiceProvider.overrideWithValue(service)],
        );
        addTearDown(container.dispose);
      });

      CraftSuiteState state() => container.read(craftSuiteProvider);

      test('list rilegge flatpak e aggiorna lo stato della pagina', () async {
        // La pagina ha letto prima che PhotoCraft fosse installata.
        await container.read(craftSuiteProvider.notifier).refresh();
        expect(state().installed, isEmpty);

        // Installata dal Launcher, a pagina chiusa.
        service.installs = {'photocraft': photoInstall};
        final listed = await listCraftAppsForAgent(container.read);

        expect(listed, {'photocraft': photoInstall});
        expect(service.installedCalls, 2);
        // Una verità sola: la pagina vede quello che ha visto l'agente.
        expect(state().installed, {'photocraft': photoInstall});
      });

      test('list: una lettura fallita è il suo errore, non un elenco vecchio '
          'presentato come buono', () async {
        service.installs = {'photocraft': photoInstall};
        await container.read(craftSuiteProvider.notifier).refresh();

        service.installedError = const CraftSuiteException(
          'flatpak list è uscito con codice 1',
        );

        await expectLater(
          listCraftAppsForAgent(container.read),
          throwsA(
            isA<CraftSuiteException>().having(
              (e) => e.message,
              'message',
              'flatpak list è uscito con codice 1',
            ),
          ),
        );
      });

      test('list: non disponibile è il motivo, e flatpak non parte', () async {
        service.unavailable = 'Le app creative funzionano solo su Linux.';

        await expectLater(
          listCraftAppsForAgent(container.read),
          throwsA(
            isA<CraftSuiteException>().having(
              (e) => e.message,
              'message',
              'Le app creative funzionano solo su Linux.',
            ),
          ),
        );
        expect(service.installedCalls, 0);
      });

      test('open dopo un\'installazione che la pagina non ha visto passa '
          'l\'elenco nuovo, e lascia la voce nel registro', () async {
        await container.read(craftSuiteProvider.notifier).refresh();
        expect(state().isInstalled(photocraft), isFalse);

        service.installs = {'photocraft': photoInstall};
        final result = await launchCraftAppForAgent(
          container.read,
          photocraft,
          file: '/home/u/foto.png',
        );

        expect(result.ok, isTrue);
        final call = service.launches.single;
        expect(call.installed, {'photocraft': photoInstall});
        expect(call.file, '/home/u/foto.png');
        final log = container.read(activityLogProvider);
        expect(log, hasLength(1));
        expect(log.single.title, 'App creativa aperta');
      });

      test(
        'open dopo una disinstallazione non passa l\'elenco vecchio',
        () async {
          service.installs = {'photocraft': photoInstall};
          await container.read(craftSuiteProvider.notifier).refresh();

          service.installs = const {};
          await launchCraftAppForAgent(container.read, photocraft);

          // Il servizio vero rifiuta su questa mappa: niente `flatpak run` di
          // un'app che non c'è più.
          expect(service.launches.single.installed, isEmpty);
        },
      );
    });

    test('senza override il servizio è quello vero', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(craftSuiteServiceProvider).flatpakPath,
        '/usr/bin/flatpak',
      );
    });
  });
}
