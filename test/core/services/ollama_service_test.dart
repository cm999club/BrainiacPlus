import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';

void main() {
  group('OllamaService', () {
    test('creates with default values', () {
      final service = OllamaService();
      // Default moved to the local Ollama daemon (v3.1.0): the old :8080
      // default pointed at a llama.cpp server that is no longer part of
      // the standard setup.
      expect(service.baseUrl, 'http://127.0.0.1:11434');
      expect(service.model, 'local-model');
    });

    test('creates with custom values', () {
      final service = OllamaService(
        baseUrl: 'http://custom:1234',
        model: 'llama3',
      );
      expect(service.baseUrl, 'http://custom:1234');
      expect(service.model, 'llama3');
    });

    test('normalizes base URL (trailing slash, /v1 and /api suffixes)', () {
      expect(
        OllamaService(baseUrl: 'http://host:8080/').baseUrl,
        'http://host:8080',
      );
      expect(
        OllamaService(baseUrl: 'http://host:8080/v1').baseUrl,
        'http://host:8080',
      );
      expect(
        OllamaService(baseUrl: 'http://host:8080/api').baseUrl,
        'http://host:8080',
      );
      expect(OllamaService(baseUrl: 'host:8080').baseUrl, 'http://host:8080');
    });

    test('blank base URL and model fall back to defaults', () {
      final service = OllamaService(baseUrl: '   ', model: '  ');
      expect(service.baseUrl, 'http://127.0.0.1:11434');
      expect(service.model, 'local-model');
    });

    test('failover fields normalize and default to none', () {
      expect(OllamaService().fallbackBaseUrl, isNull);
      expect(OllamaService(fallbackBaseUrl: '  ').fallbackBaseUrl, isNull);
      expect(
        OllamaService(fallbackBaseUrl: 'host:8000/v1').fallbackBaseUrl,
        'http://host:8000',
      );
    });
  });

  group('ChatMessage', () {
    test('toJson returns correct map', () {
      final message = ChatMessage(role: 'user', content: 'Hello');
      final json = message.toJson();
      expect(json['role'], 'user');
      expect(json['content'], 'Hello');
    });

    test('system factory creates system message', () {
      final message = ChatMessage.system('You are a helpful assistant');
      expect(message.role, 'system');
      expect(message.content, 'You are a helpful assistant');
    });

    test('user factory creates user message', () {
      final message = ChatMessage.user('Hello');
      expect(message.role, 'user');
      expect(message.content, 'Hello');
    });

    test('assistant factory creates assistant message', () {
      final message = ChatMessage.assistant('Hi there!');
      expect(message.role, 'assistant');
      expect(message.content, 'Hi there!');
    });
  });

  group('OllamaException', () {
    test('toString includes message', () {
      final exception = OllamaException('test error');
      expect(exception.toString(), 'OllamaException: test error');
    });

    test('message property is correct', () {
      final exception = OllamaException('test error');
      expect(exception.message, 'test error');
    });
  });

  group('OllamaModel.fromOpenAiJson', () {
    test('no meta field → sizeBytes is null, sizeFormatted is em dash', () {
      final model = OllamaModel.fromOpenAiJson({'id': 'x', 'created': 0});
      expect(model.sizeBytes, isNull);
      expect(model.sizeFormatted, '—');
    });

    test(
      'meta.size present → sizeBytes and existing KB formatting unchanged',
      () {
        final model = OllamaModel.fromOpenAiJson({
          'id': 'x',
          'created': 0,
          'meta': {'size': 2048},
        });
        expect(model.sizeBytes, 2048);
        expect(model.sizeFormatted, '2.00 KB');
      },
    );
  });

  group('OllamaModel.sizeMB', () {
    test('null sizeBytes → null sizeMB', () {
      final model = OllamaModel(
        name: 'x',
        sizeBytes: null,
        modifiedAt: DateTime(2026, 7, 24),
      );
      expect(model.sizeMB, isNull);
    });

    test('known sizeBytes → unchanged rounding behavior', () {
      final model = OllamaModel(
        name: 'x',
        sizeBytes: 5 * 1024 * 1024,
        modifiedAt: DateTime(2026, 7, 24),
      );
      expect(model.sizeMB, 5);
    });
  });
}
