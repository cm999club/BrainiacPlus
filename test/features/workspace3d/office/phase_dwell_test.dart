import 'package:brainiac_plus/features/workspace3d/office/phase_dwell.dart';
import 'package:flutter_test/flutter_test.dart';

Duration _ms(int ms) => Duration(milliseconds: ms);

void main() {
  test('la soglia è 300 ms', () {
    expect(kPhaseDwell, _ms(300));
  });

  test('una fase resta almeno kPhaseDwell; poi passa l\'ultima arrivata', () {
    final d = PhaseDwell();
    expect(d.offer('legge', _ms(0)), (shown: 'legge', recheckIn: null));
    expect(d.offer('pensa', _ms(100)), (shown: 'legge', recheckIn: _ms(200)));
    expect(d.offer('pensa', _ms(300)), (shown: 'pensa', recheckIn: null));
    expect(d.offer('scrive', _ms(310)), (shown: 'pensa', recheckIn: _ms(290)));
    expect(d.offer('usa run', _ms(400)), (shown: 'pensa', recheckIn: _ms(200)));
    // «scrive» non si vede mai: a 610 passa l'ultima arrivata.
    expect(d.offer('usa run', _ms(610)), (shown: 'usa run', recheckIn: null));
    // Anche il nulla (la chiamata chiusa) aspetta il suo turno.
    expect(d.offer(null, _ms(700)), (shown: 'usa run', recheckIn: _ms(210)));
    expect(d.offer(null, _ms(909)).shown, 'usa run');
    expect(d.offer(null, _ms(910)), (shown: null, recheckIn: null));
  });

  test('tornare alla fase mostrata annulla l\'attesa', () {
    final d = PhaseDwell();
    d.offer('legge', _ms(0));
    expect(d.offer('pensa', _ms(50)).recheckIn, _ms(250));
    expect(d.offer('legge', _ms(60)), (shown: 'legge', recheckIn: null));
    // A tempo scaduto resta «legge»: «pensa» non era più l'ultima.
    expect(d.offer('legge', _ms(400)), (shown: 'legge', recheckIn: null));
  });

  test('la prima parola, e una dopo la pausa, passano subito', () {
    final d = PhaseDwell();
    expect(d.offer(null, _ms(0)), (shown: null, recheckIn: null));
    expect(d.offer('pensa', _ms(5)), (shown: 'pensa', recheckIn: null));
    expect(d.offer('scrive', _ms(5000)), (shown: 'scrive', recheckIn: null));
  });
}
