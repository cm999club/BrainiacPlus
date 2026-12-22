import 'dart:io';

import 'package:brainiac_plus/features/devices/relay_worker_kit.dart';
import 'package:brainiac_plus/features/devices/widgets/relay_own_cloudflare.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('relay_own_'));
  tearDown(() => home.deleteSync(recursive: true));

  Future<List<Uri>> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RelayOwnCloudflare(
            home: home.path,
            load: (f) async => 'contenuto di $f',
            openUrl: (u) async {
              opened.add(u);
              return true;
            },
          ),
        ),
      ),
    );
    return opened;
  }

  testWidgets('closed by default, the steps open on a tap', (tester) async {
    await pump(tester);
    expect(find.text('Usa il tuo Cloudflare (gratis)'), findsOne);
    expect(find.text('Prepara la cartella'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('settings.devices.relay.own')));
    await tester.pump();
    expect(find.text('Prepara la cartella'), findsOne);
    expect(find.textContaining('.workers.dev'), findsOne);
  });

  testWidgets('«Apri Cloudflare» opens the sign-up page', (tester) async {
    final opened = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('settings.devices.relay.own')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('settings.devices.relay.own.open')),
    );
    await tester.pump();
    expect(opened, [kCloudflareSignUp]);
  });

  testWidgets('«Copia i comandi» puts the commands on the clipboard', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('settings.devices.relay.own')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('settings.devices.relay.own.copy')),
    );
    await tester.pump();
    expect(copied, relayWorkerCommands(relayWorkerFolder(home: home.path)));
    expect(find.textContaining('Comandi copiati'), findsOne);
  });

  testWidgets('«Prepara la cartella» writes the files and says where', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('settings.devices.relay.own')));
    await tester.pump();
    final folder = relayWorkerFolder(home: home.path);
    final ready = find.textContaining('Pronta in $folder');
    await tester.runAsync(
      () => tester.tap(
        find.byKey(const ValueKey('settings.devices.relay.own.prepare')),
      ),
    );
    // I file si scrivono davvero: su una macchina carica ci mette di più.
    for (var i = 0; i < 200 && ready.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(
      File(p.join(folder, 'src/room.ts')).readAsStringSync(),
      'contenuto di src/room.ts',
    );
    expect(ready, findsOne);
  });
}
