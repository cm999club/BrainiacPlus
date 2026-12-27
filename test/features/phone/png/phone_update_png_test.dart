// PNG di revisione degli aggiornamenti dell'APK dei tester. Solo a richiesta:
//   PHONE_PNG=<cartella> flutter test test/features/phone/png/phone_update_png_test.dart
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/app_update/io/android_update.dart';
import 'package:brainiac_plus/features/phone/home/phone_home_dashboard.dart';
import 'package:brainiac_plus/features/phone/update/phone_update_card.dart';
import 'package:brainiac_plus/features/phone/update/phone_update_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../update/phone_update_fakes.dart';
import 'phone_png_data.dart';
import 'phone_png_harness.dart';

void main() {
  final skip = phonePngSetup();

  Future<void> page(
    WidgetTester tester,
    String name, {
    FakeUpdateBackend? backend,
    bool allowed = true,
    bool update = false,
  }) => drawPhone(
    tester,
    name: 'aggiornamenti-$name',
    client: pngClient(),
    pushed: true,
    overrides: phoneUpdateOverrides(
      backend ?? FakeUpdateBackend(release: kFakeRelease),
      FakeApkInstaller(allowed: allowed),
    ),
    child: const PhoneUpdateScreen(),
    prepare: (tester) async {
      if (!update) return;
      await tester.tap(find.byKey(const ValueKey('phone.update.apply')));
    },
  );

  testWidgets('home', skip: skip, (tester) async {
    await drawPhone(
      tester,
      name: 'aggiornamenti-home',
      client: pngClient(),
      height: 1330,
      overrides: phoneUpdateOverrides(
        FakeUpdateBackend(release: kFakeRelease),
        FakeApkInstaller(),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PhoneUpdateCard(),
              PhoneHomeDashboard(onOpenTab: (_) {}, onOpenVoice: () {}),
              const PhoneUpdateFooter(),
            ],
          ),
        ),
      ),
      prepare: (tester) => tester.pump(const Duration(seconds: 4)),
    );
  });

  testWidgets('offerta', skip: skip, (tester) => page(tester, 'offerta'));

  testWidgets(
    'permesso',
    skip: skip,
    (tester) => page(tester, 'permesso', allowed: false),
  );

  testWidgets(
    'scarica',
    skip: skip,
    (tester) => page(
      tester,
      'scarica',
      update: true,
      backend: FakeUpdateBackend(release: kFakeRelease)
        ..gate = Completer<File>(),
    ),
  );

  testWidgets(
    'installa',
    skip: skip,
    (tester) => page(
      tester,
      'installa',
      update: true,
      backend: FakeUpdateBackend(release: kFakeRelease)
        ..installGate = Completer<void>(),
    ),
  );

  testWidgets(
    'firma-diversa',
    skip: skip,
    (tester) => page(
      tester,
      'firma-diversa',
      update: true,
      backend: FakeUpdateBackend(
        release: kFakeRelease,
        failure: apkFailure('signature'),
      ),
    ),
  );

  testWidgets(
    'nessuna-novita',
    skip: skip,
    (tester) => page(
      tester,
      'nessuna-novita',
      backend: FakeUpdateBackend(release: const AppRelease('v2.2.2-beta.46')),
    ),
  );
}
