import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/p2p/p2p_host.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un `brainiac-gateway p2p` finto in sh: risponde alle offerte di «ok»,
/// rifiuta quelle di «no», tace per «muto»; riporta gli argomenti.
const _fake = r'''
echo "args $*" >&2
while IFS= read -r line; do
  case "$line" in
    *'"offer"'*'"id":"ok"'*) echo '{"t":"answer","id":"ok","sdp":"v=0 risposta"}'
                             echo '{"t":"state","id":"ok","state":"connected"}' ;;
    *'"offer"'*'"id":"no"'*) echo '{"t":"error","id":"no","error":"p2p: offerta: storta"}' ;;
    *'"offer"'*'"id":"muore"'*) exit 3 ;;
  esac
done
''';

void main() {
  late List<List<String>> launches;

  P2pHost host({Duration timeout = const Duration(seconds: 5)}) {
    launches = [];
    return P2pHost(
      binary: '/fake/brainiac-gateway',
      port: () => 9470,
      answerTimeout: timeout,
      start: (exe, args) {
        launches.add([exe, ...args]);
        return Process.start('/bin/sh', ['-c', _fake, 'sh', ...args]);
      },
    );
  }

  test('un\'offerta, una risposta; il processo parte una volta', () async {
    final h = host();
    addTearDown(h.dispose);
    final state = h.states.first;
    expect(await h.answer('ok', 'v=0 offerta'), 'v=0 risposta');
    expect(await state, ('ok', 'connected'));
    expect(await h.answer('ok', 'v=0 di nuovo'), 'v=0 risposta');
    expect(launches, [
      ['/fake/brainiac-gateway', 'p2p', '--port', '9470'],
    ]);
  });

  test('un errore del processo arriva come P2pException', () async {
    final h = host();
    addTearDown(h.dispose);
    await expectLater(h.answer('no', 'v=0'), throwsA(isA<P2pException>()));
  });

  test('nessuna risposta: tempo scaduto, non resta appeso', () async {
    final h = host(timeout: const Duration(milliseconds: 300));
    addTearDown(h.dispose);
    await expectLater(h.answer('muto', 'v=0'), throwsA(isA<P2pException>()));
  });

  test(
    'il processo muore: chi aspetta lo sa, e l\'offerta dopo lo riavvia',
    () async {
      final h = host();
      addTearDown(h.dispose);
      await expectLater(h.answer('muore', 'v=0'), throwsA(isA<P2pException>()));
      expect(await h.answer('ok', 'v=0'), 'v=0 risposta');
      expect(launches, hasLength(2));
    },
  );
}
