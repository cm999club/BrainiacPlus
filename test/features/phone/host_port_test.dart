import 'package:brainiac_plus/features/phone/phone_mic_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parseHostPort reads every form the field can hold', () {
    expect(parseHostPort('192.168.0.153:9470'), (
      host: '192.168.0.153',
      port: 9470,
    ));
    expect(parseHostPort(' 192.168.0.153 '), (
      host: '192.168.0.153',
      port: 9465,
    ));
    expect(parseHostPort('[fd7a:115c::1]:9470'), (
      host: 'fd7a:115c::1',
      port: 9470,
    ));
    expect(parseHostPort('fd7a:115c::1'), (host: 'fd7a:115c::1', port: 9465));
    expect(parseHostPort('pc.local:abc'), (host: 'pc.local', port: 9465));
  });

  // Scritto senza parentesi, un IPv6 nel campo si rileggeva con la porta
  // attaccata all'host: un altro indirizzo, sulla porta di default.
  test('formatHostPort writes what parseHostPort reads back', () {
    expect(formatHostPort('192.168.0.153', 9470), '192.168.0.153:9470');
    expect(formatHostPort('pc.local', 9465), 'pc.local:9465');
    expect(formatHostPort('2001:db8::10', 9465), '[2001:db8::10]:9465');
    for (final (host, port) in [
      ('192.168.0.153', 9470),
      ('pc.local', 9465),
      ('2001:db8::10', 9465),
      ('fd7a:115c:a1e0::1', 9470),
      ('::ffff:192.168.1.20', 9465),
    ]) {
      expect(parseHostPort(formatHostPort(host, port)), (
        host: host,
        port: port,
      ));
    }
  });

  test('routeDescription does not call a tailnet «la rete di casa»', () {
    expect(routeDescription('100.101.2.3'), contains('tailnet'));
    // Anche in casa il collegamento è TLS, fissato sull'impronta del QR.
    expect(routeDescription('192.168.1.2'), 'sulla rete di casa, cifrato');
  });
}
