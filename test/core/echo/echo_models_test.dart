import 'package:brainiac_plus/core/echo/echo_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a code is read as people copy it', () {
    expect(
      (readEchoCode(' d9n-29t ') as EchoCodeKnown).model.codename,
      'donut',
    );
    expect(readEchoCode('C78MP8'), isA<EchoCodeRefused>());
    expect(readEchoCode('ZZZZZZ'), isA<EchoCodeUnknown>());
    expect(readEchoCode('RS03'), isA<EchoCodeShort>());
  });

  test('no code is both possible and not', () {
    final codes = [for (final m in kEchoModels) m.code];
    expect(codes.toSet(), hasLength(codes.length));
    expect(codes.toSet().intersection(kEchoNotSupported.keys.toSet()), isEmpty);
    expect(kEchoNotSupported.keys, containsAll(kEchoLookAlikes));
  });

  test('an Echo is recognised from what it says of itself', () {
    String? of(String said) => echoModelOf(said)?.codename;
    expect(of('Echo Dot 3 (donut)'), 'donut');
    expect(of('Echo Dot 3 5695c4'), 'donut');
    expect(of('Echo Show 5 2nd gen 5695c4'), 'cronos');
    expect(of('Echo Show 5 5695c4'), 'checkers');
    expect(of('Echo 2 5695c4'), 'radar');
    expect(of('Echo cucina'), isNull);
    expect(of(''), isNull);
  });

  test('every model says how to get in', () {
    for (final m in kEchoModels) {
      expect(
        m.threadUrl != null,
        m.unlock == EchoUnlock.thread,
        reason: m.code,
      );
      expect(m.page.path, contains('/devices/${m.codename}/'));
      expect(
        m.setupCommand,
        m.unlock == EchoUnlock.page ? isNull : endsWith(' ${m.codename}'),
      );
    }
    // The case of an Echo Dot 3 is opened and wires are soldered.
    expect(
      kEchoModels.singleWhere((m) => m.code == 'D9N29T').effort,
      EchoEffort.solder,
    );
  });
}
