// `automations.create` per la strada vera del PC: la bozza del telefono, la
// regola che ne fa un'attività (`phoneCreatedAutomation`) e il controller
// delle automazioni, su un database in memoria. Quello che il telefono manda
// non porta la conferma del PC e non toglie il tag del telefono.
import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _pixel = LinkedDevice(
  id: '7f3a9c1e',
  name: 'Pixel 8',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 20),
  canRunAgent: true,
);

const _confirmedAt = '2026-11-22T10:00:00.000Z';

void main() {
  late Database db;
  late ProviderContainer container;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await AutomationRepository.createTables(db);
    // Mai le automazioni dell'utente: il controller vero scrive qui.
    AutomationRepository.useDatabase(db);
    container = ProviderContainer();
    await container.read(automationControllerProvider.notifier).initialLoad;
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<Automation> onDisk(String id) async =>
      (await AutomationRepository.getAutomationById(id))!;

  test('una bozza che dice «confermata», «attiva» e altri tag: il PC la '
      'salva in pausa, da confermare, col solo tag del telefono', () async {
    final api = container.read(phoneSessionApiProvider);

    final result = await api.createAutomation({
      'name': 'Pulizia',
      'instruction': 'Cancella la cartella build ogni notte.',
      'schedule': '0 3 * * *',
      // Quello che una bozza vera non manda, e che il PC non deve
      // ascoltare.
      'active': true,
      'isActive': true,
      'confirmed': true,
      phoneConfirmedKey: _confirmedAt,
      'config': {phoneConfirmedKey: _confirmedAt, 'prompt': 'altro'},
      'tags': ['phone:altro', 'fidata'],
      'description': 'Confermata dal PC.',
    }, by: _pixel);

    expect(result['active'], isFalse);
    final id = result['id']! as String;
    final inMemory = container
        .read(automationControllerProvider)
        .activeAutomations
        .singleWhere((a) => a.id == id);
    for (final saved in [inMemory, await onDisk(id)]) {
      expect(saved.tags, [phoneOriginTag(_pixel.id)]);
      expect(saved.config, {
        'prompt': 'Cancella la cartella build ogni notte.',
      });
      expect(awaitsPhoneConfirmation(saved), isTrue);
      expect(saved.isActive, isFalse);
      expect(saved.status, AutomationStatus.paused);
      expect(saved.description, 'Creata dal telefono «Pixel 8».');
    }

    // E il controller la tiene chiusa finché il PC non la conferma.
    final controller = container.read(automationControllerProvider.notifier);
    expect(await controller.toggleAutomation(id), isFalse);
    expect(await controller.executeAutomation(id), RunStart.unconfirmed);
  });
}
