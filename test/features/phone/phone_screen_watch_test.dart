import 'package:brainiac_plus/features/phone/phone_screen_watch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // testWidgets fa scorrere un orologio finto: i timer obbediscono a pump.
  testWidgets('on at each picture, off a while after the last', (tester) async {
    final w = PhoneScreenWatch();
    expect(w.state, isFalse);
    w.touch();
    expect(w.state, isTrue);
    await tester.pump(kScreenWatchLinger - const Duration(seconds: 1));
    w.touch();
    await tester.pump(const Duration(seconds: 2));
    expect(w.state, isTrue);
    await tester.pump(kScreenWatchLinger);
    expect(w.state, isFalse);
    w.dispose();
  });
}
