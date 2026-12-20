import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/services/schedule_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ogni template dichiarato eseguibile lo è davvero', () {
    expect(AutomationTemplates.runnable, isNotEmpty);

    for (final template in AutomationTemplates.runnable) {
      // Il test forte: agentPromptOf è la funzione con cui il motore decide
      // se dispacciare all'agente. Prima «Ready to Use» significava solo
      // «le credenziali del servizio sono salvate», e un template così
      // etichettato finiva comunque in uno stub che lancia
      // UnimplementedError.
      final automation = template.toAutomation();
      expect(
        agentPromptOf(automation),
        isNotNull,
        reason: '${template.id} si dichiara eseguibile',
      );
      expect(template.isRunnable, isTrue);
    }
  });

  test('le loro pianificazioni sono cron validi', () {
    for (final template in AutomationTemplates.runnable) {
      final cron = template.cronSchedule;
      if (cron == null) continue;
      expect(
        ScheduleParser.isValidCron(cron),
        isTrue,
        reason: '${template.id}: «$cron»',
      );
    }
  });

  test('compaiono nell\'elenco che la schermata mostra', () {
    final shownIds = AutomationTemplates.all.map((t) => t.id).toSet();

    for (final template in AutomationTemplates.runnable) {
      expect(shownIds, contains(template.id));
    }
  });

  test('getTemplateById li risolve con lo stesso id', () {
    // Ci sono due elenchi paralleli in questo file: quello che la scheda
    // mostra e quello su cui createFromTemplate risolve. Gli eseguibili
    // devono stare in entrambi con lo stesso id, o «usa questo template»
    // fallirebbe in silenzio.
    for (final template in AutomationTemplates.runnable) {
      final resolved = AutomationTemplates.getTemplateById(template.id);
      expect(resolved, isNotNull, reason: template.id);
      expect(agentPromptOf(resolved!), isNotNull, reason: template.id);
    }
  });

  test('i template di servizio non si spacciano per eseguibili', () {
    final serviceTemplates = AutomationTemplates.all.where(
      (t) => !AutomationTemplates.runnable.contains(t),
    );

    expect(serviceTemplates, isNotEmpty);
    for (final template in serviceTemplates) {
      expect(template.isRunnable, isFalse, reason: template.id);
    }
  });
}
