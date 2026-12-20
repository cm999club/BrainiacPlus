import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_host.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_status.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter_test/flutter_test.dart';

import 'control_center_fixtures.dart';

/// The status is the contract with the GNOME extension, which is written
/// in another language: the two fixtures are what `controlStatusOf` says
/// for the two pulses of the tests, and what the extension is tried with
/// with (linux/gnome-extension/dev/fake_app.js).
///
/// After a wanted change: `STATUS_FIXTURES=write flutter test <this file>`.
void main() {
  const dir = 'linux/gnome-extension/fixtures';
  final cases = {'status-busy': busyPulse(), 'status-quiet': quietPulse()};

  for (final MapEntry(key: name, value: pulse) in cases.entries) {
    test('$name.json is what the app says', () {
      final status = controlStatusOf(pulse, italianL10n);
      final file = File('$dir/$name.json');
      if (Platform.environment['STATUS_FIXTURES'] == 'write') {
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(status)}\n',
        );
      }
      expect(
        jsonDecode(jsonEncode(status)),
        jsonDecode(file.readAsStringSync()),
      );
    });
  }

  test('who waits for you comes first: the word, the tone and the badge', () {
    final busy = controlStatusOf(busyPulse(), italianL10n);
    expect(busy['v'], kControlStatusVersion);
    expect(busy['state'], {'word': italianL10n.ccStateNeedsYou, 'tone': 'ask'});
    expect(busy['badge'], 1);
    expect(busy['speed'], italianL10n.ccSpeed('41'));
    expect(busy['empty'], isNull);

    final quiet = controlStatusOf(quietPulse(), italianL10n);
    expect(quiet['state'], {'word': italianL10n.ccStateIdle, 'tone': 'ok'});
    expect(quiet['badge'], 0);
    expect(quiet['speed'], isNull);
    expect(quiet['summary'], '');
    expect(quiet['empty'], {
      'title': italianL10n.ccNoWork,
      'hint': italianL10n.ccNoWorkHint,
    });
  });

  test('a bar has the tone of its thresholds: a part that fills warns later '
      'than one under load', () {
    Map<String, Object?> tone(String part, double? percent, bool fills) {
      final status = controlStatusOf(
        ControlPulse(
          language: 'it',
          engine: '',
          model: '',
          vitals: [ControlVital(part: part, percent: percent, fills: fills)],
        ),
        italianL10n,
      );
      return (status['vitals']! as List).single as Map<String, Object?>;
    }

    expect(tone('cpu', 49, false)['tone'], 'calm');
    expect(tone('cpu', 50, false)['tone'], 'warm');
    expect(tone('cpu', 85, false)['tone'], 'hot');
    expect(tone('memory', 69, true)['tone'], 'calm');
    expect(tone('memory', 70, true)['tone'], 'warm');
    expect(tone('memory', 90, true)['tone'], 'hot');
    final off = tone('gpu', null, false);
    expect(off['tone'], 'idle');
    expect(off['value'], '—');
    expect(off['word'], isNull);
  });

  test('a trace crosses light: the newest forty points, whole percents', () {
    final status = controlStatusOf(
      ControlPulse(
        language: 'it',
        engine: '',
        model: '',
        vitals: [
          ControlVital(
            part: 'cpu',
            percent: 10,
            fills: false,
            series: [for (var i = 0; i < 90; i++) i + 0.4, 140],
          ),
        ],
      ),
      italianL10n,
    );
    final cpu = (status['vitals']! as List).single as Map<String, Object?>;
    final series = cpu['series']! as List<int>;
    expect(series, hasLength(kControlStatusTrace));
    expect(series.first, 51);
    expect(series.last, 100);
    expect(cpu['fills'], isFalse);
  });

  test('a part the app does not know is left out', () {
    final status = controlStatusOf(
      const ControlPulse(
        language: 'it',
        engine: '',
        model: '',
        vitals: [ControlVital(part: 'fan', percent: 10, fills: false)],
      ),
      italianL10n,
    );
    expect(status['vitals'], isEmpty);
  });

  test('every page a button names is one the app opens', () {
    final status = controlStatusOf(busyPulse(), italianL10n);
    final routes = [
      for (final v in status['vitals']! as List) (v as Map)['route'],
      (status['actions']! as Map)['agentsRoute'],
    ];
    expect(routes, hasLength(5));
    for (final route in routes) {
      expect(controlCenterRoutes, contains(route));
    }
    expect((status['actions']! as Map)['agentsRoute'], AppRoutes.agentRuns);
  });

  test('only a task that runs or waits its turn can be stopped; quitting '
      'warns while there is work', () {
    final status = controlStatusOf(busyPulse(), italianL10n);
    final tasks = [for (final t in status['tasks']! as List) t as Map];
    expect(
      [for (final t in tasks) t['id']],
      ['bgtask:3', 'bgtask:1', 'bgtask:2'],
    );
    expect(tasks[0]['stop'], isNull);
    expect(tasks[1]['stop'], isNotNull);
    expect(tasks[2]['stop'], isNotNull);
    expect((status['actions']! as Map)['quitWarn'], isNotNull);
    expect(
      (controlStatusOf(quietPulse(), italianL10n)['actions']!
          as Map)['quitWarn'],
      isNull,
    );
  });
}
