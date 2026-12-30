import 'dart:io';

import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/send_time.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_desk.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_outbox.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'whatsapp_fakes.dart';

const _marco = WaChat(
  id: '393331111111@c.us',
  name: 'Marco Rinaldi',
  kind: 'individual',
  phone: '393331111111',
);
const _marco2 = WaChat(
  id: '393332222222@c.us',
  name: 'Marco palestra',
  kind: 'individual',
  phone: '393332222222',
);
const _group = WaChat(id: 'g@g.us', name: 'Calcetto', kind: 'group');

void main() {
  group('matchChats', () {
    const all = [_marco, _marco2, _group];
    test('by id, number, exact name, then partial name', () {
      expect(WhatsappDesk.matchChats(all, 'g@g.us'), [_group]);
      expect(WhatsappDesk.matchChats(all, '+39 333 222 2222'), [_marco2]);
      expect(WhatsappDesk.matchChats(all, 'marco rinaldi'), [_marco]);
      expect(WhatsappDesk.matchChats(all, 'marco'), [_marco, _marco2]);
      expect(WhatsappDesk.matchChats(all, 'nessuno'), isEmpty);
      expect(WhatsappDesk.matchChats(all, '  '), isEmpty);
    });
  });

  test('to a person or a group, never a channel, empty or too long', () {
    expect(WhatsappDesk.refusalToSend(_group, 'ciao'), isNull);
    for (final kind in ['channel', 'status', 'broadcast', 'unknown']) {
      final c = WaChat(id: 'x@newsletter', name: 'X', kind: kind);
      expect(WhatsappDesk.refusalToSend(c, 'ciao'), isNotNull);
    }
    expect(WhatsappDesk.refusalToSend(_marco, '   '), isNotNull);
    expect(
      WhatsappDesk.refusalToSend(_marco, 'x' * (WhatsappDesk.maxText + 1)),
      isNotNull,
    );
    expect(WhatsappDesk.refusalToSend(_marco, 'ciao'), isNull);
  });

  group('with a fake OpenWA', () {
    late Directory home;
    late FakeOpenWa wa;
    late WhatsappDesk desk;
    var now = DateTime(2026, 12, 13, 10);

    setUp(() async {
      home = Directory.systemTemp.createTempSync('bp-wa-desk');
      wa = await FakeOpenWa.start();
      final store = WhatsappStore(home.path);
      await store.writeSessionId('s1');
      await store.writeKey(WhatsappStore.viewerKeyFile, 'viewer-key-1');
      await store.writeKey(WhatsappStore.operatorKeyFile, 'operator-key-1');
      now = DateTime(2026, 12, 13, 10);
      desk = WhatsappDesk(
        store: store,
        outbox: WhatsappOutbox(home.path),
        clientFor: (k) => OpenWaClient(base: wa.base, apiKey: k),
        now: () => now,
      );
      wa.routes['GET /api/sessions/s1/chats'] = (
        200,
        [
          {
            'id': _marco.id,
            'name': _marco.name,
            'kind': 'individual',
            'phone': _marco.phone,
            'unreadCount': 2,
          },
          {'id': _group.id, 'name': _group.name, 'kind': 'group'},
        ],
      );
      wa.routes['POST /api/sessions/s1/messages/send-text'] = (
        201,
        {'messageId': 'm1', 'timestamp': 1},
      );
    });
    tearDown(() async {
      await wa.close();
      home.deleteSync(recursive: true);
    });

    test('reads with the reading key', () async {
      final chats = await desk.chats();
      expect(chats.first.unread, 2);
      expect(wa.requests.single.key, 'viewer-key-1');
    });

    test('sends with the sending key and logs it', () async {
      await desk.send(_marco, 'arrivo alle 8', via: 'chat');
      final r = wa.requests.single;
      expect(r.key, 'operator-key-1');
      expect(r.body, {
        'chatId': _marco.id,
        'text': 'arrivo alle 8',
        'linkPreview': false,
      });
      expect(desk.outbox.log().single.ok, isTrue);
    });

    test('a refused send is logged with its reason', () async {
      wa.routes['POST /api/sessions/s1/messages/send-text'] = (
        429,
        {'message': 'Too many', 'code': 'SEND_PACING_LIMITED'},
      );
      await expectLater(
        desk.send(_marco, 'ciao', via: 'chat'),
        throwsA(isA<OpenWaException>()),
      );
      expect(desk.outbox.log().single.error, isNotNull);
    });

    test('a scheduled send to a group stays for the group', () async {
      await desk.schedule(_group, 'si gioca', DateTime(2026, 12, 13, 11));
      now = DateTime(2026, 12, 13, 11, 1);
      expect((await desk.sendDue()).single.ok, isTrue);
      expect((wa.requests.last.body as Map)['chatId'], _group.id);
    });

    test('writtenSince: sent or waiting, never what failed', () async {
      final before = now;
      expect(desk.writtenSince(_marco, before), isFalse);
      await desk.send(_marco, 'ciao', via: 'order');
      expect(desk.writtenSince(_marco, before), isTrue);
      expect(desk.writtenSince(_group, before), isFalse);
      expect(
        desk.writtenSince(_marco, before.add(const Duration(minutes: 1))),
        isFalse,
      );
      await desk.schedule(_group, 'si gioca', DateTime(2026, 12, 13, 11));
      expect(desk.writtenSince(_group, before), isTrue);
    });

    test('sends on order unless the person turned it off', () async {
      expect(desk.store.sendsOnOrder, isTrue);
      await desk.store.setSendsOnOrder(false);
      expect(desk.store.sendsOnOrder, isFalse);
      await desk.store.setSendsOnOrder(true);
      expect(desk.store.sendsOnOrder, isTrue);
    });

    test('a channel is never sent to, and nothing reaches OpenWA', () async {
      const channel = WaChat(id: 'n@newsletter', name: 'N', kind: 'channel');
      await expectLater(
        desk.send(channel, 'ciao', via: 'chat'),
        throwsA(isA<OpenWaException>()),
      );
      expect(wa.requests, isEmpty);
    });

    test('scheduled: waits, then goes once', () async {
      await desk.schedule(_marco, 'auguri!', DateTime(2026, 12, 13, 11));
      expect(await desk.sendDue(), isEmpty);
      now = DateTime(2026, 12, 13, 11, 1);
      final sent = await desk.sendDue();
      expect(sent.single.ok, isTrue);
      expect(desk.outbox.scheduled(), isEmpty);
      expect(await desk.sendDue(), isEmpty);
      expect(
        wa.requests.where((r) => r.path.endsWith('send-text')),
        hasLength(1),
      );
    });

    test('a time already past is refused', () async {
      await expectLater(
        desk.schedule(_marco, 'x', DateTime(2026, 12, 13, 9)),
        throwsA(isA<OpenWaException>()),
      );
    });

    test('drafts are kept, changed and dropped; nothing is sent', () async {
      final d = await desk.draft(_marco, 'va bene domani');
      expect(desk.outbox.drafts(now: now).single.text, 'va bene domani');
      await desk.outbox.saveDraft(d.withText('va bene alle 19'));
      expect(desk.outbox.drafts(now: now).single.text, 'va bene alle 19');
      await desk.outbox.removeDraft(d.id);
      expect(desk.outbox.drafts(now: now), isEmpty);
      expect(wa.requests, isEmpty);
    });

    test('not linked: reading says how to link', () async {
      File('${home.path}/.brainiac/whatsapp/viewer.key').deleteSync();
      expect(desk.canRead, isFalse);
      await expectLater(
        desk.chats(),
        throwsA(
          isA<OpenWaException>().having(
            (e) => e.message,
            'message',
            contains('Connessioni'),
          ),
        ),
      );
    });
  });

  group('parseSendTime', () {
    final now = DateTime(2026, 12, 13, 10, 0); // a Sunday
    test('relative and day words', () {
      expect(
        parseSendTime('tra 20 minuti', now: now),
        DateTime(2026, 12, 13, 10, 20),
      );
      expect(parseSendTime('in 2 hours', now: now), DateTime(2026, 12, 13, 12));
      expect(
        parseSendTime('domani alle 9', now: now),
        DateTime(2026, 12, 14, 9),
      );
      expect(
        parseSendTime('oggi alle 18:30', now: now),
        DateTime(2026, 12, 13, 18, 30),
      );
      expect(parseSendTime('alle 18', now: now), DateTime(2026, 12, 13, 18));
      expect(
        parseSendTime('tomorrow at 6:30pm', now: now),
        DateTime(2026, 12, 14, 18, 30),
      );
    });

    test('weekdays and dates', () {
      expect(
        parseSendTime('lunedì alle 8', now: now),
        DateTime(2026, 12, 14, 8),
      );
      expect(
        parseSendTime('domenica alle 8', now: now),
        DateTime(2026, 12, 20, 8),
      );
      expect(
        parseSendTime('24/12 alle 10', now: now),
        DateTime(2026, 12, 24, 10),
      );
      expect(parseSendTime('1/1 alle 10', now: now), DateTime(2027, 1, 1, 10));
      expect(
        parseSendTime('2026-12-24 10:00', now: now),
        DateTime(2026, 12, 24, 10),
      );
    });

    test('anything else is null, never a guess', () {
      for (final s in [
        '',
        'presto',
        'alle 25',
        'alle 8:75',
        '31/02 alle 10',
        'domani',
        'ogni lunedì alle 9',
      ]) {
        expect(parseSendTime(s, now: now), isNull, reason: s);
      }
    });
  });
}
