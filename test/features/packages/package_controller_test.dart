import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/packages/controllers/package_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class FakePackageService extends PackageService {
  List<PackageInfo> aptPackages = [];
  PackageActionResult installResult = const PackageActionResult(
    ok: true,
    message: 'htop installato.',
  );
  PackageActionResult removeResult = const PackageActionResult(
    ok: true,
    message: 'htop rimosso.',
  );
  PackageActionResult updateResult = const PackageActionResult(
    ok: true,
    message: 'Elenco pacchetti aggiornato.',
  );
  PackageActionResult upgradeResult = const PackageActionResult(
    ok: true,
    message: 'Pacchetti aggiornati.',
  );
  int listCalls = 0;
  String? blockedReason;

  @override
  String? get unavailableReason => blockedReason;

  @override
  Future<List<PackageInfo>> listAptPackages() async {
    listCalls++;
    return aptPackages;
  }

  @override
  Future<List<PackageInfo>> listSnapPackages() async => [];

  @override
  Future<PackageActionResult> installPackage(
    String packageName,
    String source,
  ) async => installResult;

  @override
  Future<PackageActionResult> removePackage(
    String packageName,
    String source,
  ) async => removeResult;

  @override
  Future<PackageActionResult> updatePackageLists() async => updateResult;

  @override
  Future<PackageActionResult> upgradePackages() async => upgradeResult;
}

PackageInfo pkg(String name) =>
    PackageInfo(name: name, version: '1.0', isInstalled: true, source: 'apt');

void main() {
  late FakePackageService service;
  late PackageController controller;

  setUp(() async {
    service = FakePackageService();
    controller = PackageController(packageService: service);
    // Let the initial loadPackages() from the constructor settle.
    await Future<void>.delayed(Duration.zero);
  });

  test(
    'successful install reloads the list and surfaces the message',
    () async {
      service.aptPackages = [pkg('htop')];
      final listCallsBefore = service.listCalls;

      await controller.installPackage('htop', 'apt');

      expect(service.listCalls, listCallsBefore + 1);
      expect(controller.state.packages.map((p) => p.name), contains('htop'));
      expect(controller.state.lastOperationMessage, 'htop installato.');
      expect(controller.state.error, isNull);
      expect(controller.state.isLoading, isFalse);
    },
  );

  test('failed install surfaces the error and does not reload', () async {
    service.installResult = const PackageActionResult(
      ok: false,
      message: 'Installazione di ghost-pkg non riuscita: no candidate',
    );
    final listCallsBefore = service.listCalls;

    await controller.installPackage('ghost-pkg', 'apt');

    expect(service.listCalls, listCallsBefore);
    expect(controller.state.error, contains('non riuscita'));
    expect(controller.state.isLoading, isFalse);
  });

  test('failed removal surfaces the error', () async {
    service.removeResult = const PackageActionResult(
      ok: false,
      message: 'Rimozione di libfoo non riuscita: dependency issue',
    );

    await controller.removePackage('libfoo', 'apt');

    expect(controller.state.error, contains('non riuscita'));
    expect(controller.state.isLoading, isFalse);
  });

  test('clearError resets the error', () async {
    service.installResult = const PackageActionResult(
      ok: false,
      message: 'boom',
    );
    await controller.installPackage('x', 'apt');
    expect(controller.state.error, isNotNull);

    controller.clearError();

    expect(controller.state.error, isNull);
  });

  test('failed list update surfaces the error', () async {
    service.updateResult = const PackageActionResult(
      ok: false,
      message: 'Aggiornamento non riuscito: mirror unreachable',
    );

    await controller.updateLists();

    expect(controller.state.error, contains('non riuscito'));
    expect(controller.state.isLoading, isFalse);
  });

  test('successful upgrade surfaces the message and logs activity', () async {
    final logged = <ActivityEntry>[];
    final c = PackageController(
      packageService: service,
      onActivity: logged.add,
    );
    await Future<void>.delayed(Duration.zero);

    await c.upgradeAll();

    expect(c.state.lastOperationMessage, 'Pacchetti aggiornati.');
    expect(c.state.error, isNull);
    expect(logged.map((e) => e.title), contains('Package upgrade'));

    c.dispose();
  });

  test(
    'install and remove operations are reported to the activity log',
    () async {
      final logged = <ActivityEntry>[];
      final c = PackageController(
        packageService: service,
        onActivity: logged.add,
      );
      await Future<void>.delayed(Duration.zero);

      await c.installPackage('htop', 'apt');
      service.removeResult = const PackageActionResult(
        ok: false,
        message: 'Rimozione di libfoo non riuscita: dependency issue',
      );
      await c.removePackage('libfoo', 'apt');

      expect(logged, hasLength(2));
      expect(logged[0].type, ActivityType.packages);
      expect(logged[0].description, contains('htop'));
      // Failures are logged too — the log is an audit trail.
      expect(logged[1].description, contains('libfoo'));

      c.dispose();
    },
  );

  test('un annullamento non diventa un errore rosso', () async {
    service.installResult = const PackageActionResult(
      ok: false,
      cancelled: true,
      message: 'Autenticazione annullata: non ho fatto niente.',
    );
    final listCallsBefore = service.listCalls;

    await controller.installPackage('htop', 'apt');

    // Chiudere il dialogo della password è una risposta, non un guasto:
    // niente rosso, niente ricarica, e lo stato torna com'era.
    expect(controller.state.error, isNull);
    expect(controller.state.lastOperationMessage, contains('annullata'));
    expect(controller.state.isLoading, isFalse);
    expect(service.listCalls, listCallsBefore);
  });

  test('la ragione del blocco arriva alla schermata', () async {
    expect(controller.privilegedUnavailableReason, isNull);

    service.blockedReason = 'pkexec non è installato.';

    expect(controller.privilegedUnavailableReason, 'pkexec non è installato.');
  });

  test('lo stato non viene scritto dopo dispose', () async {
    final c = PackageController(packageService: service);
    await Future<void>.delayed(Duration.zero);

    final pending = c.installPackage('htop', 'apt');
    c.dispose();

    // Senza la guardia su mounted questo lanciava «Tried to use
    // PackageController after dispose»: un'installazione lunga sopravvive
    // alla schermata che l'ha avviata.
    await expectLater(pending, completes);
  });
}
