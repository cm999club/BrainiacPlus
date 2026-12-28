import 'package:brainiac_plus/core/local_services/local_services.dart';
import 'package:brainiac_plus/core/local_services/service_kit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the kits, all of them listed services', () {
    expect(kitServiceFor('searxng'), KitService.searxng);
    expect(kitServiceFor('n8n'), KitService.n8n);
    expect(kitServiceFor('whatsapp'), KitService.whatsapp);
    expect(kitServiceFor('ollama'), isNull);
    for (final k in KitService.values) {
      expect(localServiceById(k.name), isNotNull, reason: k.name);
    }
  });

  test('every file starts with the header, and ports stay on loopback', () {
    for (final k in KitService.values) {
      for (final e in kitFiles(k).entries) {
        expect(isKitFile(e.value.split('\n').first), isTrue, reason: e.key);
        final ports = RegExp(r'^\s*- "(.+)"$', multiLine: true)
            .allMatches(e.value)
            .map((m) => m.group(1)!)
            .where((v) => RegExp(r'^[\d.:]+$').hasMatch(v));
        for (final p in ports) {
          expect(p, startsWith('127.0.0.1:'), reason: '${e.key}: $p');
        }
      }
    }
  });

  test('the compose files publish the ports the app talks to', () {
    expect(
      kitFiles(KitService.searxng)['search.yml'],
      contains('127.0.0.1:8888:8080'),
    );
    expect(
      kitFiles(KitService.n8n)['n8n.yml'],
      contains('127.0.0.1:5678:5678'),
    );
    expect(
      kitFiles(KitService.whatsapp)['whatsapp.yml'],
      contains('127.0.0.1:2790:2785'),
    );
    expect(localServiceById('whatsapp')!.port, 2790);
    expect(localServiceById('searxng')!.port, 8888);
    expect(localServiceById('n8n')!.port, 5678);
  });

  test('inside their containers they listen without IPv6 too', () {
    // Both default to `::`: with IPv6 off they would restart for ever.
    expect(
      kitFiles(KitService.searxng)['search.yml'],
      contains('GRANIAN_HOST=0.0.0.0'),
    );
    expect(
      kitFiles(KitService.n8n)['n8n.yml'],
      contains('N8N_LISTEN_ADDRESS=0.0.0.0'),
    );
  });

  test('images are pinned by tag and digest', () {
    for (final image in [kSearxngImage, kN8nImage, kOpenWaImage]) {
      expect(
        image,
        matches(RegExp(r'^[a-z0-9/]+:[\w.-]+@sha256:[0-9a-f]{64}$')),
      );
    }
    expect(kitFiles(KitService.searxng)['search.yml'], contains(kSearxngImage));
    expect(kitFiles(KitService.n8n)['n8n.yml'], contains(kN8nImage));
  });

  test('SearXNG answers JSON, which the app reads', () {
    expect(
      kitFiles(KitService.searxng)['searxng/settings.yml'],
      contains('- json'),
    );
  });

  test('secrets are long, fresh and outside the compose file', () {
    var n = 0;
    String hex(int bytes) => (n++).toRadixString(16).padLeft(bytes * 2, 'a');
    final s = kitSecrets(KitService.n8n, hex);
    expect(s['N8N_ENCRYPTION_KEY'], hasLength(64));
    final text = kitSecretText(s);
    expect(isKitFile(text.split('\n').first), isTrue);
    expect(text, contains('N8N_ENCRYPTION_KEY='));
    expect(kitFiles(KitService.n8n)['n8n.yml'], contains('n8n/secret.env'));
    expect(
      kitFiles(KitService.searxng)['search.yml'],
      contains('searxng/secret.env'),
    );
  });

  test('up is a fixed argv', () {
    expect(kitUpArgs('/h/ai/compose/n8n.yml'), [
      'compose',
      '-f',
      '/h/ai/compose/n8n.yml',
      'up',
      '-d',
    ]);
  });
}
