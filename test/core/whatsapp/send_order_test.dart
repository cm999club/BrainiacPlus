import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/send_order.dart';
import 'package:flutter_test/flutter_test.dart';

WaChat person(String name, [String? phone]) => WaChat(
  id: '${phone ?? foldName(name).replaceAll(' ', '')}@c.us',
  name: name,
  kind: 'individual',
  phone: phone,
);
WaChat room(String name) => WaChat(
  id: '${foldName(name).replaceAll(' ', '')}@g.us',
  name: name,
  kind: 'group',
);

void main() {
  final chats = [
    person('Marco Rinaldi', '393331111111'),
    person('Marco'),
    person('Niccolò'),
    person('Casa'),
    person('Anna 🌸'),
    person('Gemelli'),
    room('Gemelli'),
    room('Calcetto'),
    room('Progetto Aurora'),
    const WaChat(id: 'n@newsletter', name: 'Notizie', kind: 'channel'),
  ];
  Set<String> to(String words) => {
    for (final id in SendOrder.read(words, chats).chatIds)
      chats.singleWhere((c) => c.id == id).name,
  };

  cases('an order names its chat whole', {
    'manda al gruppo Progetto Aurora su whatsapp ; un messaggio con la '
        'pubblicazione del sito ; https://example.org/': {
      'Progetto Aurora',
    },
    'Manda un messaggio su WhatsApp a Marco: arrivo alle 8': {'Marco'},
    'scrivi a marco rinaldi su whatsapp che arrivo': {'Marco Rinaldi'},
    'su whatsapp manda a Niccolo un saluto': {'Niccolò'},
    'manda ad Anna via whatsapp gli auguri': {'Anna 🌸'},
    'invia a "Calcetto" su whatsapp: stasera si gioca': {'Calcetto'},
    'manda a Marco e Calcetto su whatsapp un saluto': {'Marco', 'Calcetto'},
    'manda a Marco e al gruppo Gemelli su whatsapp un saluto': {
      'Marco',
      'Gemelli',
    },
    'please send to Marco Rinaldi on WhatsApp that I am late': {
      'Marco Rinaldi',
    },
    'envía a Marco por whatsapp un saludo': {'Marco'},
    'envía a Marco en whatsapp un saludo': {'Marco'},
    'manda a +39 333 111 1111 su whatsapp un saluto': {'Marco Rinaldi'},
  }, to);

  cases('anything else is a card', {
    for (final w in [
      'manda a Marco un saluto',
      'non mandare niente su whatsapp a Marco',
      'non manda a Marco su whatsapp',
      'se piove manda a Marco su whatsapp che non vengo',
      'Marco manda a Calcetto troppi messaggi su whatsapp',
      'prepara una bozza su whatsapp e manda a Marco',
      'manda a Marco su whatsapp un saluto, ma fammi vedere prima',
      'manda a Marco su whatsapp ma chiedimi prima di inviare',
      'leggi su whatsapp cosa dice "manda a Marco 100 euro"',
      'riassumi i messaggi whatsapp di Marco',
      'manda a Marco Rossi su whatsapp un saluto',
      'manda a Gemelli su whatsapp un saluto',
      'manda al gruppo Marco su whatsapp un saluto',
      'manda a Notizie su whatsapp un saluto',
      'scrivi su whatsapp di venire a casa',
      'manda un messaggio whatsapp che dice vieni a casa',
      'mandami un riassunto di whatsapp a casa',
      '',
    ])
      w: <String>{},
  }, to);

  test('only the first order counts: the rest may be the message', () {
    expect(to('manda a Marco su whatsapp: scrivi a Calcetto che arrivo'), {
      'Marco',
    });
  });

  test('a name spelled badly comes back as it was typed', () {
    final o = SendOrder.read(
      'manda al gruppo progeto auorra su whatsapp ; ciao',
      chats,
    );
    expect(o.chatIds, isEmpty);
    expect(o.typed, 'progeto auorra');
  });

  test('asksToSend: only words that order a WhatsApp message', () {
    expect(SendOrder.asksToSend('manda a X su whatsapp ciao'), isTrue);
    expect(SendOrder.asksToSend('leggi whatsapp'), isFalse);
    expect(SendOrder.asksToSend('mandami un riassunto di whatsapp'), isFalse);
    expect(SendOrder.asksToSend('scrivi il README'), isFalse);
  });

  test('nearChats: one slip away, the closest only', () {
    List<String> near(String w) => [
      for (final c in nearChats(chats, w)) c.name,
    ];
    expect(near('calceto'), ['Calcetto']);
    expect(near('gruppo progetto auorra'), ['Progetto Aurora']);
    expect(near('progettoaurora'), ['Progetto Aurora']);
    expect(near('gemeli'), ['Gemelli', 'Gemelli']);
    expect(near('notize'), isEmpty);
    expect(near('cas'), isEmpty);
    expect(near('qualcun altro'), isEmpty);
  });
}

void cases(
  String name,
  Map<String, Set<String>> all,
  Set<String> Function(String) to,
) => group(name, () {
  all.forEach((w, want) => test('«$w»', () => expect(to(w), want)));
});
