import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/services/cron_schedule.dart';
import 'package:brainiac_plus/features/automation/services/automation_draft.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:brainiac_plus/features/devices/phone_api/automation_rows.dart';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';

Automation _auto({
  String id = 'a1',
  bool active = true,
  AutomationStatus status = AutomationStatus.idle,
}) => Automation(
  id: id,
  name: 'Riepilogo',
  description: '',
  category: AutomationCategory.values.first,
  service: ServiceProvider.values.first,
  status: status,
  cronSchedule: '0 8 * * *',
  config: const {'prompt': 'Riassumi.'},
  createdAt: DateTime.utc(2026, 11, 1),
  updatedAt: DateTime.utc(2026, 11, 1),
  isActive: active,
);

void main() {
  final now = DateTime(2026, 11, 15, 7);

  test(
    'la prossima esecuzione è quella che il PC calcola dal cron, non null',
    () {
      final row = phoneAutomationRow(
        _auto(),
        gate: AutomationGate.open,
        now: now,
      );
      expect(
        row['nextRun'],
        nextFireAfter('0 8 * * *', now)!.toUtc().toIso8601String(),
      );
      expect(row['nextRun'], isNotNull);
    },
  );

  test('la pianificazione arriva anche in parole', () {
    final row = phoneAutomationRow(
      _auto(),
      gate: AutomationGate.open,
      now: now,
    );
    expect(row['when'], 'ogni giorno alle 08:00');
  });

  test(
    'in pausa come sul PC: spenta se isActive è falso o lo stato è paused',
    () {
      expect(
        phoneAutomationRow(
          _auto(active: false),
          gate: AutomationGate.open,
          now: now,
        )['active'],
        isFalse,
      );
      expect(
        phoneAutomationRow(
          _auto(status: AutomationStatus.paused),
          gate: AutomationGate.open,
          now: now,
        )['active'],
        isFalse,
      );
    },
  );

  test('un\'attività del telefono che il PC non ha confermato: nessuna '
      'prossima, e il blocco per nome', () {
    // Accesa prima della conferma: il PC non la pianifica, e il telefono non
    // deve leggere una prossima esecuzione che non ci sarà.
    final row = phoneAutomationRow(
      _auto().copyWith(tags: [phoneOriginTag('7f3a9c1e')]),
      gate: AutomationGate.open,
      now: now,
    );
    expect(row['nextRun'], isNull);
    expect(row['blocked'], 'unconfirmed');
    expect(row['status'], 'unconfirmed');
  });

  test('un blocco del PC (area spenta) si vede nella riga', () {
    const off = AutomationGate(
      featureEnabled: false,
      autonomyAllows: true,
      switchOn: true,
    );
    final row = phoneAutomationRow(_auto(), gate: off, now: now);
    expect(row['blocked'], isNotNull);
  });

  test('due creazioni nello stesso istante hanno id diversi', () {
    final r = Random(1);
    final t = DateTime(2026, 11, 16, 8);
    final a = newPhoneAutomationId(t, r);
    final b = newPhoneAutomationId(t, r);
    expect(a, isNot(b));
  });

  test('un\'attività con lo stesso nome e orario già c\'è: rifiutata', () {
    final existing = [_auto()];
    final draft = AutomationDraft(
      name: 'Riepilogo',
      instruction: 'Riassumi.',
      schedule: '0 8 * * *',
    );
    expect(phoneCreateRefusal(existing, draft), contains('stesso nome'));
  });

  test('oltre il tetto di attività: rifiutata con il perché', () {
    final many = List.generate(maxPhoneAutomations, (i) => _auto(id: 'x$i'));
    final draft = AutomationDraft(
      name: 'Nuova',
      instruction: 'Fai.',
      schedule: '0 9 * * *',
    );
    expect(phoneCreateRefusal(many, draft), contains('$maxPhoneAutomations'));
  });

  test('una bozza diversa e sotto il tetto: nessun rifiuto', () {
    final draft = AutomationDraft(
      name: 'Altra',
      instruction: 'Fai.',
      schedule: '0 9 * * *',
    );
    expect(phoneCreateRefusal([_auto()], draft), isNull);
  });

  group('un\'attività creata dal telefono', () {
    final pixel = LinkedDevice(
      id: '7f3a9c1e',
      name: 'Pixel 8',
      platform: DevicePlatform.android,
      token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
      pairedAt: DateTime(2026, 11, 22),
      canRunAgent: true,
    );
    const draft = AutomationDraft(
      name: 'Pulizia',
      instruction: 'Cancella la cartella build.',
      schedule: '0 3 * * *',
      isActive: false,
    );

    test('dice da quale telefono viene, in parole e nei tag, e resta in '
        'pausa', () {
      final a = phoneCreatedAutomation(draft, by: pixel, now: now, id: 'p1');
      expect(a.id, 'p1');
      expect(a.name, 'Pulizia');
      expect(a.config['prompt'], 'Cancella la cartella build.');
      expect(a.isActive, isFalse);
      expect(a.status, AutomationStatus.paused);
      expect(a.description, 'Creata dal telefono «Pixel 8».');
      expect(a.tags, [phoneOriginTag(pixel.id)]);
      expect(phoneOriginTag(pixel.id), 'phone:7f3a9c1e');
    });

    test('qualunque cosa dica la bozza: in pausa, da confermare, e col solo '
        'tag del suo telefono', () {
      // La bozza la scrive il PC con quello che il telefono manda; questa
      // regola non si fida di come arriva.
      final a = phoneCreatedAutomation(
        draft.copyWith(isActive: true),
        by: pixel,
        now: now,
        id: 'p3',
      );
      expect(a.isActive, isFalse);
      expect(a.status, AutomationStatus.paused);
      expect(a.tags, [phoneOriginTag(pixel.id)]);
      expect(a.config.containsKey(phoneConfirmedKey), isFalse);
      expect(awaitsPhoneConfirmation(a), isTrue);
    });

    test('il nome del telefono entra su una riga, e tagliato', () {
      final a = phoneCreatedAutomation(
        draft,
        by: pixel.copyWith(name: 'Telefono\n di ${'x' * 200}'),
        now: now,
        id: 'p2',
      );
      expect(a.description, isNot(contains('\n')));
      expect(a.description.length, lessThan(80));
      expect(a.description, startsWith('Creata dal telefono «Telefono di x'));
    });
  });
}
