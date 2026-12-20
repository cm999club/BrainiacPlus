import 'package:brainiac_plus/features/phone/phone_privacy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('acceso di default, anche senza preferenze salvate', () async {
    final controller = PhoneHideDuringCapture(load: () async => null);
    await controller.loaded;
    expect(controller.state, isTrue);
    controller.dispose();
  });

  test('la scelta salvata si rilegge (spento resta spento)', () async {
    final controller = PhoneHideDuringCapture(load: () async => false);
    await controller.loaded;
    expect(controller.state, isFalse);
    controller.dispose();
  });

  test('un errore nel leggere le preferenze resta acceso', () async {
    final controller = PhoneHideDuringCapture(
      load: () async => throw StateError('nessun canale'),
    );
    await controller.loaded;
    expect(controller.state, isTrue);
    controller.dispose();
  });

  testWidgets('su Android: acceso la faccia è sensibile, spento no', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(
      const PhoneCaptureGuard(hide: true, child: SizedBox()),
    );
    await tester.pumpAndSettle();
    final on = tester.widget<SensitiveContent>(find.byType(SensitiveContent));
    expect(on.sensitivity, ContentSensitivity.sensitive);

    await tester.pumpWidget(
      const PhoneCaptureGuard(hide: false, child: SizedBox()),
    );
    await tester.pumpAndSettle();
    final off = tester.widget<SensitiveContent>(find.byType(SensitiveContent));
    expect(off.sensitivity, ContentSensitivity.notSensitive);
  });

  testWidgets('fuori da Android la faccia non è toccata', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(
      const PhoneCaptureGuard(
        hide: true,
        child: SizedBox(key: ValueKey('faccia')),
      ),
    );
    expect(find.byType(SensitiveContent), findsNothing);
    expect(find.byKey(const ValueKey('faccia')), findsOneWidget);
  });

  testWidgets(
    'su Android la faccia è visibile subito, anche prima della registrazione',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.pumpWidget(
        const PhoneCaptureGuard(
          hide: true,
          child: SizedBox(key: ValueKey('faccia')),
        ),
      );
      // Nessun pumpAndSettle: il primo fotogramma già mostra la faccia.
      expect(find.byKey(const ValueKey('faccia')), findsOneWidget);
      expect(find.byType(SensitiveContent), findsOneWidget);
    },
  );
}
