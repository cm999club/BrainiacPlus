import 'package:brainiac_plus/features/phone/phone_messages.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'metodo sconosciuto: dice di riavviare il computer, non il nome del metodo',
    () {
      final text = phoneFailureText(
        const PhoneApiException(
          'unknownMethod',
          'Il computer non conosce «x».',
        ),
      );
      expect(text, contains('Riavvialo sul computer'));
      expect(text, isNot(contains('non conosce')));
    },
  );

  test('altri errori: il motivo del computer così com\'è', () {
    expect(
      phoneFailureText(
        const PhoneApiException('busy', 'Il computer è occupato.'),
      ),
      'Il computer è occupato.',
    );
  });
}
