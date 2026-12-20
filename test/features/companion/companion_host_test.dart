import 'package:brainiac_plus/features/companion/companion_host.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/companion');
  final sent = <String>[];

  setUp(() {
    sent.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, ControlCenterWire.core);
          sent.add(call.arguments as String);
          return null;
        });
  });

  test('a frame is sent once, and again only when it changes', () async {
    var level = 0.0;
    var hosted = true;
    final host = CompanionHost(
      readFrame: () => {'v': 1, 'on': true, 'level': level},
      hosted: () => hosted,
      channel: channel,
      minGap: Duration.zero,
      captionTick: const Duration(hours: 1),
    );
    host.changed();
    host.changed();
    await Future<void>.delayed(Duration.zero);
    expect(sent, hasLength(1));
    level = 0.5;
    host.changed();
    await Future<void>.delayed(Duration.zero);
    expect(sent, hasLength(2));
    expect(sent.last, contains('0.5'));

    // Without the extension nothing crosses.
    hosted = false;
    level = 0.9;
    host.changed();
    await Future<void>.delayed(Duration.zero);
    expect(sent, hasLength(2));

    // Back: the same frame is sent again, it has seen nothing.
    hosted = true;
    level = 0.5;
    host.rehost();
    await Future<void>.delayed(Duration.zero);
    expect(sent, hasLength(3));
    host.dispose();
  });

  test('frames that come too fast are folded into one', () async {
    var n = 0;
    final host = CompanionHost(
      readFrame: () => {'n': n},
      hosted: () => true,
      channel: channel,
      minGap: const Duration(milliseconds: 40),
      captionTick: const Duration(hours: 1),
    );
    host.changed();
    for (n = 1; n < 10; n++) {
      host.changed();
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(sent.length, 2);
    expect(sent.last, '{"n":10}');
    host.dispose();
  });
}
