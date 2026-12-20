import 'package:brainiac_plus/core/services/device_link/local_name.dart';
import 'package:brainiac_plus/core/services/device_link/relay/relay_address.dart';
import 'package:flutter_test/flutter_test.dart';

/// Il nome di casa ritrova il computer quando il router gli cambia
/// indirizzo. Non deve mai far partire una domanda per un indirizzo vero,
/// né tenersi un «nessuno risponde».
void main() {
  group('isLocalName', () {
    test('solo i nomi .local, maiuscole comprese', () {
      expect(isLocalName('nebula.local'), isTrue);
      expect(isLocalName('Nebula.LOCAL'), isTrue);
      expect(isLocalName('.local'), isFalse);
      expect(isLocalName('192.168.0.10'), isFalse);
      expect(isLocalName('nebula.tail1234.ts.net'), isFalse);
      expect(isLocalName('local'), isFalse);
    });
  });

  group('localNameOfThisMachine', () {
    test('con Avahi acceso, la prima etichetta del nome', () {
      expect(
        localNameOfThisMachine(hostname: 'Nebula', avahiRunning: () => true),
        'nebula.local',
      );
      expect(
        localNameOfThisMachine(
          hostname: 'nebula.example.org',
          avahiRunning: () => true,
        ),
        'nebula.local',
      );
    });

    test('senza Avahi nessuno risponde: niente nome nel QR', () {
      expect(
        localNameOfThisMachine(hostname: 'nebula', avahiRunning: () => false),
        isNull,
      );
    });

    test('un nome che non è un\'etichetta DNS resta fuori', () {
      for (final bad in ['localhost', 'pc di casa', '-pc', 'pc_1', '']) {
        expect(
          localNameOfThisMachine(hostname: bad, avahiRunning: () => true),
          isNull,
          reason: bad,
        );
      }
    });
  });

  group('LocalNameCache', () {
    test('un nome si chiede una volta, poi dopo un minuto', () async {
      var asked = 0;
      var now = DateTime(2026, 12, 8, 18);
      final cache = LocalNameCache(
        lookup: (_) async {
          asked++;
          return '192.168.0.$asked';
        },
        now: () => now,
      );
      final both = await Future.wait([
        cache.resolve('nebula.local'),
        cache.resolve('NEBULA.local'),
      ]);
      expect(both, ['192.168.0.1', '192.168.0.1']);
      expect(asked, 1);
      now = now.add(const Duration(seconds: 59));
      expect(await cache.resolve('nebula.local'), '192.168.0.1');
      now = now.add(const Duration(seconds: 2));
      expect(await cache.resolve('nebula.local'), '192.168.0.2');
    });

    test('«nessuno risponde» non si tiene: al giro dopo si richiede', () async {
      var asked = 0;
      final cache = LocalNameCache(
        lookup: (_) async {
          asked++;
          return null;
        },
      );
      expect(await cache.resolve('nebula.local'), isNull);
      expect(await cache.resolve('nebula.local'), isNull);
      expect(asked, 2);
    });
  });

  group('resolveLinkAddress', () {
    test(
      'un nome .local diventa il suo indirizzo, con la stessa porta',
      () async {
        final names = LocalNameCache(lookup: (_) async => '192.168.0.42');
        expect(await resolveLinkAddress('nebula.local', 9465, names: names), (
          host: '192.168.0.42',
          port: 9465,
        ));
      },
    );

    test('nessuno risponde: null, come un indirizzo irraggiungibile', () async {
      final names = LocalNameCache(lookup: (_) async => null);
      expect(
        await resolveLinkAddress('nebula.local', 9465, names: names),
        isNull,
      );
    });

    test('un indirizzo vero non fa domande alla rete', () async {
      final names = LocalNameCache(
        lookup: (_) async => fail('nessuna domanda per un IP'),
      );
      expect(await resolveLinkAddress('192.168.0.10', 9465, names: names), (
        host: '192.168.0.10',
        port: 9465,
      ));
    });
  });
}
