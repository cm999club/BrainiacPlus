import 'package:brainiac_plus/core/services/engine_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('engine addresses', () {
    test('engineBaseUrl: the rules of the chat client', () {
      expect(engineBaseUrl(' 127.0.0.1:9000/v1/ '), 'http://127.0.0.1:9000');
      expect(
        engineBaseUrl('http://127.0.0.1:11434/api'),
        'http://127.0.0.1:11434',
      );
      expect(
        engineBaseUrl('https://example.com/llm/v1'),
        'https://example.com/llm',
      );
      expect(engineBaseUrl(''), '');
    });
    test('engineUrlKey: one server, however it is written', () {
      expect(
        engineUrlKey('http://localhost:11434/v1'),
        'http://127.0.0.1:11434',
      );
      expect(engineUrlKey('http://[::1]:8000/'), 'http://127.0.0.1:8000');
      expect(engineUrlKey('http://LocalHost:8081'), 'http://127.0.0.1:8081');
    });
    test('engineUrlKey: nothing, or an address Uri cannot read, as it is', () {
      expect(engineUrlKey('  '), '');
      expect(engineUrlKey('http://[rotto:9000'), 'http://[rotto:9000');
    });
  });
}
