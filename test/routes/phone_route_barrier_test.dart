// Sul telefono nessun nome di rotta costruisce una schermata del PC: la
// seconda porta dopo MainActivity (che spegne il deep linking di Flutter).
import 'package:brainiac_plus/features/phone/phone_mic_screen.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:brainiac_plus/routes/route_generator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late bool Function() saved;
  setUp(() {
    saved = RouteGenerator.isPhoneFace;
    RouteGenerator.isPhoneFace = () => true;
  });
  tearDown(() => RouteGenerator.isPhoneFace = saved);

  Widget built(String? name) {
    final route = RouteGenerator.generateRoute(RouteSettings(name: name));
    return (route as MaterialPageRoute).builder(_NoContext());
  }

  test('ogni rotta dichiarata dell\'app porta alla faccia telefono', () {
    final names = AppRoutes.getRoutes().keys;
    expect(names, isNotEmpty);
    for (final name in names) {
      expect(built(name), isA<PhoneMicScreen>(), reason: name);
    }
  });

  test('anche una rotta parametrica, una sconosciuta e un link', () {
    for (final name in [
      '/dashboard',
      '/file-manager/path',
      '/nope',
      '/?host=10.0.0.1',
      'brainiacmic://x/dashboard',
      null,
    ]) {
      expect(built(name), isA<PhoneMicScreen>(), reason: '$name');
    }
  });

  test('sul desktop la porta non c\'è: un link fuori posto porta alla casa '
      'del desktop, non alla faccia telefono', () {
    RouteGenerator.isPhoneFace = () => false;
    expect(built('/?host=10.0.0.1'), isNot(isA<PhoneMicScreen>()));
  });
}

class _NoContext extends Fake implements BuildContext {}
