import 'package:brainiac_plus/features/phone/projects/phone_session_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ogni blocco che il PC manda in `blocked` diventa la parola che il PC scrive
/// nella sua riga (`stateWord`). Un blocco nuovo non è mai «Attiva».
PhoneAutomation _a({required bool active, String? status, String? blocked}) =>
    PhoneAutomation.fromJson({
      'id': 'x',
      'name': 'Prova',
      'active': active,
      'status': status ?? '',
      'blocked': blocked,
    })!;

void main() {
  test('spenta o status paused: In pausa, anche con un blocco', () {
    expect(_a(active: false).stateWord, 'In pausa');
    expect(
      _a(active: true, status: 'paused', blocked: 'paused').stateWord,
      'In pausa',
    );
  });

  test('accesa senza blocco: Attiva', () {
    expect(_a(active: true, status: 'scheduled').stateWord, 'Attiva');
  });

  test('ogni blocco del PC ha la sua parola', () {
    String word(String block) =>
        _a(active: true, status: block, blocked: block).stateWord;
    expect(word('unconfirmed'), 'Da confermare');
    expect(word('manualOnly'), 'Solo a mano');
    expect(word('noInstruction'), 'Da sistemare');
    expect(word('invalidSchedule'), 'Da sistemare');
    expect(word('autonomy'), 'Ferma');
    expect(word('switchedOff'), 'Ferma');
    expect(word('featureOff'), 'Ferma');
  });

  test('un blocco che il telefono non conosce: Ferma, mai Attiva', () {
    expect(_a(active: true, blocked: 'daNuovo').stateWord, 'Ferma');
  });

  test('accesa e bloccata conta come attiva, l\'attesa no', () {
    expect(_a(active: true, blocked: 'autonomy').scheduled, isTrue);
    expect(_a(active: true, blocked: 'unconfirmed').scheduled, isFalse);
    expect(_a(active: false).paused, isTrue);
    expect(_a(active: true, blocked: 'autonomy').paused, isFalse);
  });
}
