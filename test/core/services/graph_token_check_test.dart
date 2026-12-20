import 'package:brainiac_plus/core/services/graph_token_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  ({Uri url, Map<String, String> headers})? seen;

  GraphTokenCheck checkThat(http.Response Function() reply) => GraphTokenCheck(
    get: (url, headers) async {
      seen = (url: url, headers: headers);
      return reply();
    },
  );

  setUp(() => seen = null);

  test('un token buono restituisce id e nome', () async {
    final check = checkThat(
      () => http.Response('{"id":"123","name":"Genna"}', 200),
    );

    final result = await check.verify('EAAtokenvero');

    expect(result.ok, isTrue);
    expect(result.userId, '123');
    expect(result.name, 'Genna');
  });

  test('il token viaggia in un header, non nell\'URL', () async {
    final check = checkThat(() => http.Response('{"id":"1"}', 200));

    await check.verify('segretissimo');

    // Un access token in una query string finisce nei log dei proxy.
    expect(seen!.url.toString(), isNot(contains('segretissimo')));
    expect(seen!.headers['Authorization'], 'Bearer segretissimo');
  });

  test('51 caratteri a caso non sono un token valido', () async {
    // Il caso che il wizard sbagliava: «length > 50» bastava per il segno
    // di spunta verde.
    final check = checkThat(
      () => http.Response(
        '{"error":{"message":"Invalid OAuth access token."}}',
        400,
      ),
    );

    final result = await check.verify('a' * 51);

    expect(result.ok, isFalse);
    expect(result.message, contains('Invalid OAuth access token'));
  });

  test('una risposta 200 senza id non è una conferma', () async {
    final check = checkThat(() => http.Response('{"data":[]}', 200));

    final result = await check.verify('qualcosa');

    expect(result.ok, isFalse);
    expect(result.message, contains('a chi appartiene'));
  });

  test('rete assente non viene spacciata per token sbagliato', () async {
    // Dire «token non valido» manderebbe a rigenerare un token che va bene.
    final check = GraphTokenCheck(
      get: (_, _) => Future.error(http.ClientException('no route')),
    );

    final result = await check.verify('EAAvalido');

    expect(result.ok, isFalse);
    expect(result.message, contains('contattare Meta'));
    expect(result.message, isNot(contains('rifiutato')));
  });

  test('un token vuoto non arriva nemmeno alla rete', () async {
    final check = checkThat(() => http.Response('{"id":"1"}', 200));

    final result = await check.verify('   ');

    expect(result.ok, isFalse);
    expect(seen, isNull);
  });
}
