import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/screens/automation_main_screen.dart';
import 'package:brainiac_plus/features/automation/services/cron_schedule.dart';
import 'package:brainiac_plus/features/automation/widgets/schedule_field.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'features/automation/automation_test_harness.dart';

// «Usa questo modello» apre l'editor precompilato: l'istruzione, «Quando» e
// il nome del modello, così si vede esattamente cosa farà prima di crearla.
// Prima il modello apriva il terzo passo di un wizard in inglese, con i
// campi di un'integrazione che non esisteva.
//
// Dalla pagina com'è nell'app: la scheda passa il modello alla pagina, e la
// pagina apre l'editor dall'unica strada che lo apre. I valori si leggono da
// AutomationTemplates.runnable, mai scritti qui: i testi dei modelli possono
// cambiare, il patto è che l'editor li mostri.

late AutomationTestBench bench;

Finder _key(String key) => find.byKey(ValueKey(key));

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Impostazioni ferme: niente letto o scritto su disco.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

void main() {
  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  for (final template in AutomationTemplates.runnable) {
    testWidgets('«${template.name}» apre l\'editor con la sua istruzione, il '
        'suo «Quando» e il suo nome; le note restano tue', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AutomationMainScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final use = _key('auto.template.${template.id}.use');
      await tester.ensureVisible(use);
      await tester.pumpAndSettle();
      await tester.tap(use);
      await tester.pumpAndSettle();

      expect(_key('auto.editor.dialog'), findsOneWidget);
      expect(_field(tester, 'auto.editor.instruction'), template.prompt);
      expect(_field(tester, 'auto.editor.name'), template.name);
      expect(
        tester.widget<Text>(_key('auto.editor.title')).data,
        template.name,
      );
      // La descrizione della scheda dice l'ora del modello: copiata nelle
      // note, sopravviveva a un cambio di «Quando» e lo smentiva.
      expect(_field(tester, 'auto.editor.notes'), isEmpty);

      final match = matchPreset(template.cronSchedule);
      expect(
        tester
            .widget<ChoiceChip>(
              _key('auto.editor.schedule.${match.preset.name}'),
            )
            .selected,
        isTrue,
        reason: template.cronSchedule,
      );
      if (match.at case final at?) {
        expect(
          _field(tester, 'auto.editor.schedule.time'),
          formatClockTime(at),
        );
      }
      if (match.preset == SchedulePreset.custom) {
        expect(
          _field(tester, 'auto.editor.schedule.text'),
          template.cronSchedule,
        );
      }

      // Precompilato, non da riempire: niente righe dei modelli, e il
      // primario è già acceso.
      expect(_key('auto.editor.templates'), findsNothing);
      expect(
        tester.widget<FilledButton>(_key('auto.editor.save')).onPressed,
        isNotNull,
      );

      // E si crea com'è: la stessa pianificazione, la sua categoria.
      await tester.tap(_key('auto.editor.save'));
      await tester.pumpAndSettle();
      expect(_key('auto.editor.dialog'), findsNothing);
      final saved = ProviderScope.containerOf(
        tester.element(find.byType(AutomationMainScreen)),
      ).read(automationControllerProvider).activeAutomations.single;
      expect(saved.cronSchedule, template.cronSchedule);
      expect(saved.config['prompt'], template.prompt);
      expect(saved.name, template.name);
      expect(saved.category, template.category);
      expect(saved.description, isEmpty);
    });
  }
}
