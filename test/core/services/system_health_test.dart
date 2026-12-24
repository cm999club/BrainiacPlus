import 'package:brainiac_plus/core/services/system_health.dart';
import 'package:flutter_test/flutter_test.dart';

HealthStep _step({
  int cpu = 10,
  int memory = 40,
  int? swap,
  int freeMB = 32000,
  int totalMB = 64000,
  List<({String mount, int percent, int freeGB, int totalGB})> disks = const [],
  Set<String> armed = const {},
}) => assessHealth(
  cpuPercent: cpu,
  memoryPercent: memory,
  swapPercent: swap,
  freeMemoryMB: freeMB,
  totalMemoryMB: totalMB,
  disks: disks,
  armed: armed,
);

void main() {
  group('assessHealth — cosa merita attenzione', () {
    test('sotto soglia non si dice niente', () {
      final step = _step(
        disks: [(mount: '/', percent: 61, freeGB: 78, totalGB: 200)],
      );
      expect(step.critical, isEmpty);
      expect(step.toAnnounce, isEmpty);
      expect(step.armed, isEmpty);
    });

    test('la frase porta la misura, non un aggettivo', () {
      final step = _step(
        disks: [(mount: '/home', percent: 94, freeGB: 12, totalGB: 200)],
      );
      expect(step.toAnnounce, hasLength(1));
      expect(
        step.toAnnounce.single.line,
        'Disco /home al 94% — 12 GB liberi su 200',
      );
    });

    test('il peggiore viene per primo', () {
      final step = _step(
        memory: 91,
        disks: [
          (mount: '/', percent: 86, freeGB: 20, totalGB: 200),
          (mount: '/home', percent: 97, freeGB: 5, totalGB: 200),
        ],
      );
      expect(step.critical.map((v) => v.key), [
        'disk:/home',
        'memory',
        'disk:/',
      ]);
    });
  });

  group('isteresi — parla una volta sola', () {
    test('tre giri sopra soglia annunciano una volta sola', () {
      final disks = [(mount: '/', percent: 92, freeGB: 16, totalGB: 200)];

      final first = _step(disks: disks);
      expect(first.toAnnounce, hasLength(1));

      final second = _step(disks: disks, armed: first.armed);
      expect(second.toAnnounce, isEmpty, reason: 'già detto');
      // Ma resta critica: il Core deve continuare a mostrarla.
      expect(second.critical, hasLength(1));

      final third = _step(disks: disks, armed: second.armed);
      expect(third.toAnnounce, isEmpty);
    });

    test('un valore che oscilla sulla soglia non notifica due volte', () {
      // 85,1 → 84 → 85,2: senza isteresi sarebbero due notifiche in
      // quattro secondi. Sotto 80 non ci è mai andato: resta armato.
      var armed = _step(
        disks: [(mount: '/', percent: 85, freeGB: 30, totalGB: 200)],
      ).armed;
      expect(armed, contains('disk:/'));

      final dip = _step(
        disks: [(mount: '/', percent: 84, freeGB: 32, totalGB: 200)],
        armed: armed,
      );
      expect(dip.toAnnounce, isEmpty);
      armed = dip.armed;

      final backUp = _step(
        disks: [(mount: '/', percent: 85, freeGB: 30, totalGB: 200)],
        armed: armed,
      );
      expect(backUp.toAnnounce, isEmpty, reason: 'non è mai rientrato');
    });

    test('rientrato davvero, un nuovo allarme si annuncia di nuovo', () {
      var armed = _step(
        disks: [(mount: '/', percent: 90, freeGB: 20, totalGB: 200)],
      ).armed;

      // Sceso sotto il livello di riarmo: la risorsa è tornata tranquilla.
      final calm = _step(
        disks: [(mount: '/', percent: 79, freeGB: 42, totalGB: 200)],
        armed: armed,
      );
      expect(calm.armed, isEmpty);
      armed = calm.armed;

      final again = _step(
        disks: [(mount: '/', percent: 86, freeGB: 28, totalGB: 200)],
        armed: armed,
      );
      expect(again.toAnnounce, hasLength(1), reason: 'è un evento nuovo');
    });
  });

  group('non si inventa nulla', () {
    test('senza swap misurato, nessun verdetto sullo swap', () {
      final step = _step(swap: null, memory: 95);
      expect(step.critical.map((v) => v.resource), [HealthResource.memory]);
    });

    test('senza dischi non nasce un allarme disco', () {
      final step = _step(disks: const []);
      expect(
        step.critical.where((v) => v.resource == HealthResource.disk),
        isEmpty,
      );
    });
  });

  test('il disco di un Mac ha un nome, non il percorso di sistema', () {
    final step = _step(
      disks: [
        (mount: '/System/Volumes/Data', percent: 87, freeGB: 41, totalGB: 320),
      ],
    );
    expect(
      step.toAnnounce.single.line,
      'Disco del Mac al 87% — 41 GB liberi su 320',
    );
  });
}
