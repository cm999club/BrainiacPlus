// I box della chat come li riceve l'iPhone: la fixture che leggono anche i
// test Swift. Riscriverla, quando un box cambia:
//   PHONE_BOXES_WRITE=1 flutter test test/features/devices/phone_api/phone_boxes_fixture_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/box_answers.dart';

const _path =
    'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/'
    'session_chat_boxes.json';

/// Le ore di posta e Drive arrivano in UTC e si dicono con l'orologio di
/// questa macchina: fra due fusi cambiano, e qui non contano.
Object? _still(String name, Object? v) => switch (v) {
  List() => [for (final e in v) _still(name, e)],
  Map() => {
    for (final e in v.entries)
      e.key: e.key == 'at' && const {'posta', 'lettera', 'drive'}.contains(name)
          ? 'ora'
          : _still(name, e.value),
  },
  _ => v,
};

void main() {
  test('session_chat_boxes.json: è quello che il computer manda', () {
    final now = {
      for (final MapEntry(key: name, value: turn) in kBoxTurns.entries)
        name: jsonDecode(
          jsonEncode(
            (messageJson(boxTurnMessages(turn)[1])['boxes']! as List).single,
          ),
        ),
    };
    final file = File(_path);
    final fixture = file.existsSync()
        ? jsonDecode(file.readAsStringSync()) as Map<String, Object?>
        : <String, Object?>{};
    if (Platform.environment['PHONE_BOXES_WRITE'] != null) {
      fixture['boxes'] = now;
      file.writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(fixture)}\n',
      );
    }
    final kept = fixture['boxes']! as Map;
    expect(kept.keys, now.keys);
    // Il titolo atteso si scrive a mano: il test Swift li confronta tutti.
    expect((fixture['headlines']! as Map).keys.toSet(), now.keys.toSet());
    for (final name in now.keys) {
      expect(_still(name, kept[name]), _still(name, now[name]), reason: name);
    }
  });
}
