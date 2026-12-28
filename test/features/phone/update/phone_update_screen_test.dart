import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/app_update/io/app_updater.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/phone/update/phone_update_card.dart';
import 'package:brainiac_plus/features/phone/update/phone_update_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_update_fakes.dart';

Finder _key(String name) => find.byKey(ValueKey(name));

void main() {
  setUp(() => CosmicMotion.enabled = false);

  Future<void> show(
    WidgetTester tester,
    FakeUpdateBackend backend,
    FakeApkInstaller installer, {
    Widget child = const PhoneUpdateScreen(),
    bool tester_ = true,
  }) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: phoneUpdateOverrides(backend, installer, tester: tester_),
        child: MaterialApp(home: child),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  const home = Scaffold(
    body: Column(children: [PhoneUpdateCard(), PhoneUpdateFooter()]),
  );

  testWidgets('la build per Play non mostra niente', (tester) async {
    final backend = FakeUpdateBackend(release: kFakeRelease);
    await show(
      tester,
      backend,
      FakeApkInstaller(),
      child: home,
      tester_: false,
    );
    await tester.pump(const Duration(seconds: 30));
    expect(find.byType(Text), findsNothing);
    expect(backend.checks, 0);
  });

  testWidgets('la Home offre la versione nuova e apre la pagina', (
    tester,
  ) async {
    await show(
      tester,
      FakeUpdateBackend(release: kFakeRelease),
      FakeApkInstaller(),
      child: home,
    );
    expect(_key('phone.home.update'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(_key('phone.home.update'), findsOneWidget);
    await tester.tap(_key('phone.home.update'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PhoneUpdateScreen), findsOneWidget);
  });

  testWidgets('senza permesso chiede quello, poi aggiorna', (tester) async {
    final backend = FakeUpdateBackend(release: kFakeRelease);
    final installer = FakeApkInstaller(allowed: false);
    await show(tester, backend, installer);
    expect(_key('phone.update.permission'), findsOneWidget);
    expect(_key('phone.update.apply'), findsNothing);
    await tester.tap(_key('phone.update.authorize'));
    expect(installer.settingsOpened, 1);

    // La persona torna col permesso dato.
    installer.allowed = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(_key('phone.update.permission'), findsNothing);
    expect(backend.downloads, 0, reason: 'non scarica mai da solo');
    backend.gate = Completer<File>();
    await tester.tap(_key('phone.update.apply'));
    await tester.pump();
    expect(backend.downloads, 1);
    expect(_key('phone.update.stop'), findsOneWidget);
    expect(_key('phone.update.apply'), findsNothing);
  });

  testWidgets('un rifiuto di Android si legge e si riprova', (tester) async {
    final backend = FakeUpdateBackend(
      release: kFakeRelease,
      failure: const UpdateFailure('Non c\'è spazio.'),
    );
    await show(tester, backend, FakeApkInstaller());
    await tester.tap(_key('phone.update.apply'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Non c\'è spazio.'), findsOneWidget);
    expect(find.text('Riprova'), findsOneWidget);
  });

  testWidgets('senza novità lo dice', (tester) async {
    await show(
      tester,
      FakeUpdateBackend(release: const AppRelease('v0.0.1')),
      FakeApkInstaller(),
    );
    expect(find.text('Hai la versione più nuova'), findsOneWidget);
    expect(_key('phone.update.apply'), findsNothing);
  });
}
