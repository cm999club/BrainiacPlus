import 'package:brainiac_plus/features/settings/services/custom_endpoint_check.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'loopback :8080 is the llamacpp Docker container port, not an engine',
    () {
      for (final url in [
        'http://localhost:8080',
        '127.0.0.1:8080/v1',
        'http://[::1]:8080',
      ]) {
        final note = CustomEndpointCheck.noteFor(url);
        expect(note, contains('container Docker llamacpp'), reason: url);
        expect(note, isNot(contains('backend Go')), reason: url);
      }
    },
  );

  test('a preset\'s own address points to the preset', () {
    expect(
      CustomEndpointCheck.noteFor('http://127.0.0.1:8081'),
      contains('Qwen (llama.cpp)'),
    );
    expect(
      CustomEndpointCheck.noteFor('http://localhost:11434/v1'),
      contains('Ollama'),
    );
  });

  test('anything else, remote :8080 included, says nothing', () {
    expect(CustomEndpointCheck.noteFor(null), isNull);
    expect(CustomEndpointCheck.noteFor(''), isNull);
    expect(CustomEndpointCheck.noteFor('http://127.0.0.1:9000'), isNull);
    expect(CustomEndpointCheck.noteFor('http://192.168.1.5:8080'), isNull);
  });
}
