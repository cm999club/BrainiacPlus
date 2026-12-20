import 'dart:io';

import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_desk.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_outbox.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_page.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory home;
  late WhatsappDesk desk;

  setUp(() {
    home = Directory.systemTemp.createTempSync('bp-wa-page');
    desk = WhatsappDesk(
      store: WhatsappStore(home.path),
      outbox: WhatsappOutbox(home.path),
      clientFor: (k) =>
          OpenWaClient(base: Uri.parse('http://127.0.0.1:1'), apiKey: k),
    );
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [whatsappDeskProvider.overrideWithValue(desk)],
        child: const MaterialApp(home: WhatsappPage()),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }

  testWidgets('drafts, scheduled sends and the log are listed', (tester) async {
    await tester.runAsync(() async {
      await desk.outbox.saveDraft(
        WhatsappDraft(
          id: 'd1',
          chatId: '391@c.us',
          chatName: 'Giulia L.',
          text: 'Sì! Domani alle 19?',
          createdAt: DateTime.now(),
          replyTo: 'Ci vediamo domani allora?',
        ),
      );
      await desk.outbox.addScheduled(
        ScheduledSend(
          id: 's1',
          chatId: '392@c.us',
          chatName: 'Luca F.',
          text: 'Buon compleanno!',
          at: DateTime.now().add(const Duration(days: 1)),
          confirmedAt: DateTime.now(),
        ),
      );
      await desk.outbox.record(
        SentRecord(
          at: DateTime.now(),
          chatId: '393@c.us',
          chatName: 'Marco Rinaldi',
          text: 'arrivo alle 8',
          via: 'chat',
        ),
      );
    });
    await pump(tester);
    expect(find.text('Sì! Domani alle 19?'), findsOneWidget);
    expect(find.byKey(const ValueKey('wap.draft.send.d1')), findsOneWidget);
    expect(find.text('Buon compleanno!'), findsOneWidget);
    expect(find.textContaining('arrivo alle 8'), findsOneWidget);
  });

  testWidgets('not linked: the reason, and empty sections', (tester) async {
    await pump(tester);
    expect(find.textContaining(WhatsappDesk.notLinked), findsOneWidget);
    expect(find.textContaining('Nessuna bozza'), findsOneWidget);
  });
}
