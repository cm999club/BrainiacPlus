import 'dart:convert';

import 'package:brainiac_plus/core/services/cloud/cloud_errors.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:flutter_test/flutter_test.dart';

String _anthropic(String type, String message) => jsonEncode({
  'type': 'error',
  'error': {'type': type, 'message': message},
  'request_id': 'req_011',
});

CloudFailure _classify(int status, String body) =>
    classifyCloudError(CloudProviders.anthropic, status, body);

void main() {
  test('401: chiave non valida, si passa al locale', () {
    final f = _classify(
      401,
      _anthropic('authentication_error', 'invalid x-api-key'),
    );
    expect(f, isA<CloudUnavailable>());
    expect(
      f.message,
      'Chiave non valida: controlla ANTHROPIC_API_KEY nel .env del progetto',
    );
  });

  test('403: la chiave non ha quel modello', () {
    final f = _classify(403, _anthropic('permission_error', 'no access'));
    expect(f, isA<CloudUnavailable>());
    expect(f.message, 'La chiave non ha accesso a questo modello');
  });

  test('credito esaurito: 402, e il 400 del credito', () {
    const credit =
        'Your credit balance is too low to access the Anthropic API. Please '
        'go to Plans & Billing to upgrade or purchase credits.';
    for (final f in [
      _classify(402, _anthropic('billing_error', 'payment')),
      _classify(400, _anthropic('invalid_request_error', credit)),
    ]) {
      expect(f, isA<CloudUnavailable>());
      expect(
        f.message,
        'Credito esaurito: ricarica su platform.claude.com/settings/billing',
      );
    }
  });

  test('429: limite di velocità o tetto del livello', () {
    final f = _classify(429, _anthropic('rate_limit_error', 'slow down'));
    expect(f, isA<CloudUnavailable>());
    expect(
      f.message,
      'Limite di velocità o tetto mensile del tuo livello Anthropic',
    );
  });

  test('500, 502, 503, 504 e 529: sovraccarico', () {
    for (final status in [500, 502, 503, 504, 529]) {
      final f = _classify(status, _anthropic('overloaded_error', 'Overloaded'));
      expect(f, isA<CloudUnavailable>(), reason: '$status');
      expect(f.message, 'Anthropic è sovraccarico', reason: '$status');
    }
  });

  test('il prompt troppo lungo resta un 400 col messaggio originale', () {
    const tooLong = 'prompt is too long: 250000 tokens > 200000 maximum';
    final f = _classify(400, _anthropic('invalid_request_error', tooLong));
    expect(f, isA<CloudRejected>());
    final r = f as CloudRejected;
    expect(r.status, 400);
    expect(r.body, contains(tooLong));
  });

  test('un altro 400 passa al trasporto in forma OpenAI', () {
    final f = _classify(
      400,
      _anthropic(
        'invalid_request_error',
        'messages: text content blocks must be non-empty',
      ),
    );
    expect(f, isA<CloudRejected>());
    final body = jsonDecode((f as CloudRejected).body) as Map;
    expect(body['error'], {
      'message': 'messages: text content blocks must be non-empty',
      'type': 'invalid_request_error',
    });
  });

  test('un corpo che non è JSON non fa fallire la classificazione', () {
    expect(_classify(503, '<html>gateway</html>'), isA<CloudUnavailable>());
    expect(_classify(418, 'teapot'), isA<CloudRejected>());
  });

  test('il tetto: il testo con la cifra italiana', () {
    expect(
      CloudCapReached(capUsd: 20, spentUsd: 20.4).message,
      'Tetto mensile di 20,00 \$ raggiunto per questo progetto',
    );
    expect(formatUsd(20), '20,00');
    expect(formatUsd(3.4), '3,40');
    expect(formatUsd(0.004), '0,00');
    expect(formatUsd(1234.5), '1234,50');
  });

  test('i testi che non dipendono dallo stato', () {
    expect(
      CloudUnavailable.missingKey(CloudProviders.anthropic).message,
      'Manca ANTHROPIC_API_KEY nel .env del progetto',
    );
    expect(
      CloudUnavailable.offline(CloudProviders.anthropic).message,
      'Anthropic non raggiungibile',
    );
    expect(
      const CloudStreamFailed(
        'Claude ha rifiutato la richiesta (categoria: cyber)',
      ).message,
      'Claude ha rifiutato la richiesta (categoria: cyber)',
    );
    expect(
      refusalMessage('cyber'),
      'Claude ha rifiutato la richiesta (categoria: cyber)',
    );
    expect(
      refusalMessage(null),
      'Claude ha rifiutato la richiesta (categoria non indicata)',
    );
  });
}
