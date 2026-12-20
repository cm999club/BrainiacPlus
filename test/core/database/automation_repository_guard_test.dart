import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// In un file a parte: ogni file di test ha il suo isolate, e qui nessuno
/// ha chiamato `useDatabase`, come in un test che monta la dashboard.
void main() {
  test('sotto flutter test il database nella home non si apre', () async {
    // Lì ci sono le automazioni vere dell'utente: un test che le leggesse
    // potrebbe anche riscriverle.
    await expectLater(
      AutomationRepository.getAllAutomations(),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('useDatabase'),
        ),
      ),
    );
  });
}
