import 'package:brainiac_plus/core/widgets/bar/automations_readout.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter_test/flutter_test.dart';

/// Che cosa dice la riga «Automazioni» dell'Isola aperta.
void main() {
  group('sidebarAutomationsReadout', () {
    final now = DateTime(2026, 11, 3, 7);

    SidebarAutomationsReadout? read(int active, DateTime? next, int fix) =>
        sidebarAutomationsReadout(
          AutomationsSummary(active: active, nextRun: next, needsFix: fix),
          now,
        );

    test('le varianti vanno dalla più lunga alla più corta, l\'ora sempre', () {
      expect(read(1, DateTime(2026, 11, 3, 8), 0)?.variants, [
        '1 attiva · prossima 08:00',
        '1 attiva · 08:00',
        '08:00',
      ]);
      expect(
        read(2, DateTime(2026, 11, 3, 20), 0)?.spoken,
        '2 attive, prossima oggi alle 20:00',
      );
    });

    test('quando, in breve: tra poco, domani, il giorno della settimana, la '
        'data', () {
      expect(
        read(1, DateTime(2026, 11, 3, 7, 25), 0)?.variants.last,
        'tra 25 min',
      );
      expect(
        read(1, DateTime(2026, 11, 4, 8), 0)?.variants.last,
        'domani 08:00',
      );
      // Martedì 3: lunedì 9 è fra sei giorni.
      expect(read(1, DateTime(2026, 11, 9, 9), 0)?.variants.last, 'lun 09:00');
      expect(read(1, DateTime(2026, 11, 20, 9), 0)?.variants.last, '20/11');
    });

    test('la cosa più urgente viene prima: da sistemare, poi ferme, poi '
        'attive', () {
      final stopped = read(1, null, 0)!;
      expect(stopped.variants, ['1 ferma']);
      expect(stopped.tone, HudTheme.amber);

      expect(read(2, DateTime(2026, 11, 3, 8), 0)!.tone, isNull);
      expect(read(0, null, 0), isNull);
    });

    test('da sistemare non nasconde le attive né la prossima: il pallino e '
        'la parola prima, il resto dopo, e a voce tutto', () {
      // Prima diceva solo «2 da sistemare»: con tre attive e la prossima
      // alle 08:00, la riga taceva proprio quando un'ultima esecuzione era
      // andata male.
      final fix = read(3, DateTime(2026, 11, 3, 8), 2)!;
      expect(fix.variants, [
        '2 da sistemare · 3 attive · 08:00',
        '2 da sistemare · 08:00',
        '2 da sistemare',
      ]);
      expect(fix.spoken, '2 da sistemare; 3 attive, prossima oggi alle 08:00');
      expect(fix.tone, HudTheme.danger);

      // Ferme da un blocco globale: lo dice anche qui.
      final stopped = read(2, null, 1)!;
      expect(stopped.variants, ['1 da sistemare · 2 ferme', '1 da sistemare']);
      expect(
        stopped.spoken,
        '1 da sistemare; 2 ferme: le pianificazioni sono bloccate',
      );
      expect(stopped.tone, HudTheme.danger);

      // Solo quelle da sistemare, che però ripartono: quando.
      final onlyFix = read(0, DateTime(2026, 11, 4, 8), 1)!;
      expect(onlyFix.variants, [
        '1 da sistemare · domani 08:00',
        '1 da sistemare',
      ]);
      expect(onlyFix.spoken, '1 da sistemare; prossima domani alle 08:00');

      final alone = read(0, null, 1)!;
      expect(alone.variants, ['1 da sistemare']);
      expect(alone.spoken, '1 da sistemare');
    });
  });
}
