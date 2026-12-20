import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('senza immagini il body resta la stringa di sempre — nessuna '
      'regressione sui backend solo-testo', () {
    final json = ChatMessage.user('ciao').toJson();
    expect(json, {'role': 'user', 'content': 'ciao'});
  });

  test('con immagini il content diventa l\'array di parti OpenAI', () {
    final json = ChatMessage.user(
      'cosa vedi?',
      images: ['data:image/png;base64,AAA'],
    ).toJson();

    expect(json['role'], 'user');
    final content = json['content'] as List;
    expect(content.first, {'type': 'text', 'text': 'cosa vedi?'});
    expect(content.last, {
      'type': 'image_url',
      'image_url': {'url': 'data:image/png;base64,AAA'},
    });
  });
}
