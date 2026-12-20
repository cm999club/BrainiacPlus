import 'package:brainiac_plus/features/workspace3d/office/failure_words.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una connessione rifiutata come la scrive `package:http` su Linux: la
/// porta locale («port = 52314») non è quella del motore.
String refused(int port) =>
    'ClientException with SocketException: Connection refused (OS Error: '
    'Connection refused, errno = 111), address = 127.0.0.1, port = 52314, '
    'uri=http://127.0.0.1:$port/v1/chat/completions';

void main() {
  group('failureWords: l\'errore del motore in parole', () {
    test('motore spento: dice quale, dalla porta dell\'indirizzo', () {
      expect(
        failureWords(refused(8081)),
        'Il motore non risponde (Qwen su :8081 è spento?): accendilo e '
        'premi Riprova',
      );
      expect(
        failureWords(refused(8000)),
        'Il motore non risponde (DS4 su :8000 è spento?): accendilo e '
        'premi Riprova',
      );
      expect(
        failureWords(refused(11434)),
        'Il motore non risponde (Ollama su :11434 è spento?): accendilo e '
        'premi Riprova',
      );
    });

    test('connessione chiusa a metà: lo stesso motore spento', () {
      expect(
        failureWords(
          'ClientException: Connection closed before full header was '
          'received, uri=http://127.0.0.1:8081/v1/chat/completions',
        ),
        startsWith('Il motore non risponde (Qwen su :8081'),
      );
    });

    test('un motore che non conosco: la porta, senza nome', () {
      expect(
        failureWords(refused(9999)),
        'Il motore non risponde (:9999 è spento?): accendilo e premi Riprova',
      );
    });

    test('tempo scaduto', () {
      expect(
        failureWords(
          'TimeoutException after 0:05:00.000000: Future not '
          'completed',
        ),
        'Il motore non ha risposto in tempo',
      );
    });

    test('contesto pieno: la stessa regola di rejection.dart', () {
      expect(
        failureWords(
          'HTTP 400: {"error":{"code":400,"message":"request (70112 tokens) '
          'exceeds the available context size (65536 tokens), try '
          'increasing it","type":"exceed_context_size_error"}}',
        ),
        'Il compito era troppo lungo per il modello',
      );
      expect(
        failureWords(
          'Prompt has 70112 tokens, but the configured context size is '
          '65536 tokens',
        ),
        'Il compito era troppo lungo per il modello',
      );
    });

    test('disco pieno', () {
      expect(
        failureWords(
          'FileSystemException: Cannot write file, path = \'/ws/a.dart\' '
          '(OS Error: No space left on device, errno = 28)',
        ),
        'Disco pieno',
      );
    });

    test('altrimenti la prima riga, al massimo 80 caratteri', () {
      expect(failureWords('boom'), 'boom');
      expect(failureWords('\n  prima riga  \nseconda riga'), 'prima riga');
      final long = 'x' * 200;
      final words = failureWords(long);
      expect(words.length, 80);
      expect(words, endsWith('…'));
      expect(failureWords('   '), 'errore senza parole');
    });
  });
}
