import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_window_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _header =
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when';

/// 42931 = A7B3.
String _row(String state) => '   1: 0100007F:C001 0100007F:A7B3 $state 0:0';

void main() {
  final app = craftAppById('vectorcraft')!;

  test('an open or just closed connection to the port counts', () {
    expect(connectedOnLoopback([_header, _row('01')], 42931), isTrue);
    expect(connectedOnLoopback([_header, _row('06')], 42931), isTrue);
  });

  test('a listening port, another port or a broken line does not', () {
    expect(
      connectedOnLoopback([
        _header,
        '   0: 0100007F:A7B3 00000000:0000 0A 0:0',
        _row('0A'),
        '',
      ], 42931),
      isFalse,
    );
    expect(connectedOnLoopback([_header, _row('01')], 42932), isFalse);
  });

  group('craftWindowInUse', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('craft_window'));
    tearDown(() => home.deleteSync(recursive: true));

    Future<bool> ask(String table) {
      final proc = File(p.join(home.path, 'tcp'))..writeAsStringSync(table);
      return craftWindowInUse(app, home: home.path, procNetTcp: proc.path);
    }

    void publish(String dir, String json) =>
        File(p.join(home.path, dir, 'agent-connection.json'))
          ..createSync(recursive: true)
          ..writeAsStringSync(json);

    test('the port written by the app, Flatpak or not', () async {
      final busy = '$_header\n${_row('01')}\n';
      expect(await ask(busy), isFalse, reason: 'no window lets agents in');
      publish(
        '.var/app/ai.storyteller.vectorcraft/config/vectorcraft',
        '{"port": 42931}',
      );
      expect(await ask(busy), isTrue);
      expect(await ask(_header), isFalse, reason: 'open, but unused');
    });

    test('a file half written is a no', () async {
      publish('.config/vectorcraft', '{"port": 42');
      expect(await ask('$_header\n${_row('01')}\n'), isFalse);
      publish('.config/vectorcraft', '{"port": 42931}');
      expect(await ask('$_header\n${_row('01')}\n'), isTrue);
    });

    test('a system without that table is a no', () async {
      publish('.config/vectorcraft', '{"port": 42931}');
      expect(
        await craftWindowInUse(app, home: home.path, procNetTcp: '/no/such'),
        isFalse,
      );
    });
  });
}
