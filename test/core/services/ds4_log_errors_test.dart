import 'package:brainiac_plus/core/services/ds4_log_errors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tira fuori la riga che spiega il guasto da un log di decoding', () {
    const log = '''
0916 14:12:55 ds4-server: chat ctx=29..79:50 gen=50 THINKING decoding chunk=2.40 t/s
0916 14:13:07 ds4-server: chat ctx=79..129:50 gen=100 THINKING decoding chunk=4.11 t/s
ds4: ROCm model arena alloc failed for stream_span (1728.00 MiB request): out of memory
0916 14:13:19 ds4-server: chat ctx=129..179:50 gen=150 THINKING decoding chunk=4.28 t/s
''';
    final errors = ds4ErrorLines(log);

    expect(errors, hasLength(1));
    expect(errors.single, contains('out of memory'));
  });

  test('la più recente per prima: un guasto vecchio non copre quello '
      'di adesso', () {
    const log = '''
ds4: primo errore: failed to open model
ds4: secondo errore: out of memory
''';
    expect(ds4ErrorLines(log).first, contains('out of memory'));
  });

  test('lo stesso errore ripetuto a ogni tentativo conta una volta', () {
    final log = List.filled(20, 'ds4: alloc failed: out of memory').join('\n');
    expect(ds4ErrorLines(log), hasLength(1));
  });

  test('il warning libxml2 di ROCm non è un guasto: accompagna ogni '
      'link e non ha mai spiegato niente', () {
    const log = '''
/opt/rocm/lib/llvm/bin/lld: /lib/x86_64-linux-gnu/libxml2.so.2: no version information available (required by lld)
''';
    expect(ds4ErrorLines(log), isEmpty);
  });

  test('log pulito: nessun errore, non una lista di falsi positivi', () {
    const log = '''
0916 14:05:56 ds4-server: listening on http://127.0.0.1:8000
0916 14:12:55 ds4-server: chat gen=50 THINKING decoding chunk=2.40 t/s
''';
    expect(ds4ErrorLines(log), isEmpty);
  });

  test('rispetta il tetto: un log disastrato non allaga il pannello', () {
    final log = [
      for (var i = 0; i < 30; i++) 'ds4: errore numero $i: failed',
    ].join('\n');
    expect(ds4ErrorLines(log, max: 3), hasLength(3));
  });

  test('REGRESSIONE (collaudo 22 set): «client stream write failed» non è '
      'un guasto del backend — il client se n\'è andato a metà risposta, '
      'e mostrarlo manda a cercare un problema che non c\'è', () {
    const log = '''
0919 14:46:42 ds4-server: chat ctx=0..191:191 gen=77 THINKING finish=error error="client stream write failed"
0919 14:46:42 ds4-server: chat ctx=0..191:191 final stream failed
''';
    expect(ds4ErrorLines(log), isEmpty);
  });
}
