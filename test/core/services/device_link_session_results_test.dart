import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/phone/projects/phone_session_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Le fixture dei risultati di projects.list e chats.list: le leggono anche i
/// test Swift dell'app iPhone (`SessionResults.swift`). Se divergono, ha ragione
/// la fixture.
const _dir = 'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures';

Map<String, dynamic> _read(String name) =>
    jsonDecode(File('$_dir/$name.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  test(
    'projects.list: la fixture dà l\'elenco che dice, senza i progetti senza percorso',
    () {
      final fixture = _read('session_projects_list');
      final result = (fixture['message'] as Map)['result'] as Map;
      final expected = ((fixture['expect'] as Map)['projects'] as List)
          .cast<Map>();

      final projects = [
        for (final p in result['projects'] as List) ?PhoneProject.fromJson(p),
      ];
      expect(projects.length, expected.length);
      for (var i = 0; i < expected.length; i++) {
        final want = expected[i];
        expect(projects[i].path, want['path']);
        expect(projects[i].name, want['name']);
        expect(projects[i].kind, want['kind']);
        expect(projects[i].description, want['description']);
      }
    },
  );

  test(
    'chats.list: la fixture dà l\'elenco che dice, data sconosciuta compresa',
    () {
      final fixture = _read('session_chats_list');
      final result = (fixture['message'] as Map)['result'] as Map;
      final expected = ((fixture['expect'] as Map)['chats'] as List)
          .cast<Map>();

      final chats = [
        for (final c in result['sessions'] as List) ?PhoneChat.fromJson(c),
      ];
      expect(chats.length, expected.length);
      for (var i = 0; i < expected.length; i++) {
        final want = expected[i];
        expect(chats[i].id, want['id']);
        expect(chats[i].title, want['title']);
        final text = want['updatedAt'] as String?;
        if (text == null) {
          expect(chats[i].updatedAt, isNull);
        } else {
          expect(chats[i].updatedAt, DateTime.parse(text));
        }
      }
    },
  );

  test('machine.get: la fixture dà la lettura che dice', () {
    final fixture = _read('session_machine_get');
    final result = (fixture['message'] as Map)['result'] as Map;
    final want = (fixture['expect'] as Map).cast<String, dynamic>();

    final reading = PhoneMachineReading.fromJson(result);
    expect(reading, isNotNull);
    expect(reading!.part, want['part']);
    expect(reading.title, want['title']);
    final sections = (want['sections'] as List).cast<Map>();
    expect(reading.sections.length, sections.length);
    for (var i = 0; i < sections.length; i++) {
      expect(reading.sections[i].title, sections[i]['title']);
      expect(reading.sections[i].lines, sections[i]['lines']);
    }
  });

  test(
    'machine.get: le figure (barre, dati, serie) arrivano come dice la fixture',
    () {
      final fixture = _read('session_machine_get');
      final result = (fixture['message'] as Map)['result'] as Map;
      final want = (fixture['expect'] as Map)['figures'] as Map;

      final reading = PhoneMachineReading.fromJson(result)!;
      final gauge = reading.gauges.single;
      expect(gauge.label, (want['gauges'] as List).single['label']);
      expect(gauge.percent, (want['gauges'] as List).single['percent']);
      expect(gauge.text, (want['gauges'] as List).single['text']);
      expect(reading.facts.map((x) => x.value), ['16', '58 °C']);
      expect(reading.series.single.values, [10.0, 12.3]);
      expect(reading.series.single.unit, '%');
    },
  );

  test(
    'automations.list: l\'elenco della fixture, senza le attività senza id',
    () {
      final fixture = _read('session_automations_list');
      final result = (fixture['message'] as Map)['result'] as Map;
      final want = ((fixture['expect'] as Map)['automations'] as List)
          .cast<Map>();

      final list = [
        for (final a in result['automations'] as List)
          ?PhoneAutomation.fromJson(a),
      ];
      expect(list.length, want.length);
      expect(result['canCreate'], (fixture['expect'] as Map)['canCreate']);
      for (var i = 0; i < want.length; i++) {
        expect(list[i].id, want[i]['id']);
        expect(list[i].name, want[i]['name']);
        expect(list[i].active, want[i]['active']);
        expect(list[i].status, want[i]['status']);
        expect(list[i].blocked, want[i]['blocked']);
        expect(list[i].cron, want[i]['cron']);
        expect(list[i].successCount, want[i]['successCount']);
        expect(list[i].failureCount, want[i]['failureCount']);
        final next = want[i]['nextRun'] as String?;
        expect(list[i].nextRun, next == null ? isNull : DateTime.parse(next));
      }
    },
  );
}
