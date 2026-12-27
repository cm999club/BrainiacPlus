import 'package:brainiac_plus/core/platform/port_owner.dart';
import 'package:brainiac_plus/features/dashboard/console/console_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows: the listener is found in any language, not who connects', () {
    const out =
        '\r\nConnessioni attive\r\n\r\n'
        '  Proto  Indirizzo locale  Indirizzo esterno  Stato  PID\r\n'
        '  TCP    127.0.0.1:51350   127.0.0.1:5135   ESTABLISHED   77\r\n'
        '  TCP    127.0.0.1:15135   0.0.0.0:0        LISTENING     78\r\n'
        '  TCP    127.0.0.1:5135    0.0.0.0:0        IN ASCOLTO    4242\r\n';
    expect(pidInNetstat(out, 5135), 4242);
    expect(pidInNetstat(out, 80), isNull);
  });

  test('Linux without lsof', () {
    expect(
      pidInSs(
        'LISTEN 0 511 127.0.0.1:5135 0.0.0.0:* '
        'users:(("node",pid=314,fd=21))\n',
      ),
      314,
    );
    expect(pidInSs(''), isNull);
  });

  test('the port is read from what each server writes', () {
    expect(portTakenIn('Error: Port 5135 is already in use'), 5135);
    expect(
      portTakenIn('Error: listen EADDRINUSE: address already in use :::3000'),
      3000,
    );
    expect(
      portTakenIn('listen tcp 127.0.0.1:8080: bind: address already in use'),
      8080,
    );
    expect(portTakenIn('OSError: [Errno 98] Address already in use'), isNull);
    expect(portTakenIn('Port 5135 is free'), isNull);
  });
}
