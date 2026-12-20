import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/automation/services/automation_draft.dart';
import 'package:brainiac_plus/features/automation/services/cron_schedule.dart';
import 'package:brainiac_plus/features/automation/widgets/schedule_field.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_input.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// «Quando» dell'editor: la scelta senza widget (chip, ore scritte a mano,
// testo libero) e il campo che la mostra.

/// Martedì 3 novembre 2026, 07:00, l'ora del banco delle automazioni.
final _now = DateTime(2026, 11, 3, 7);

void main() {
  group('l\'ora scritta a mano', () {
    test('si legge in più forme', () {
      expect(parseClockTime('8'), (hour: 8, minute: 0));
      expect(parseClockTime('8:30'), (hour: 8, minute: 30));
      expect(parseClockTime('08.30'), (hour: 8, minute: 30));
      expect(parseClockTime(' 20 '), (hour: 20, minute: 0));
      expect(parseClockTime('0:05'), (hour: 0, minute: 5));
    });

    test('quello che non è un\'ora del giorno non si legge', () {
      for (final text in ['', '24', '8:60', '8:5', 'otto', '8h30', '-1']) {
        expect(parseClockTime(text), isNull, reason: text);
      }
    });

    test('si scrive con lo zero davanti', () {
      expect(formatClockTime((hour: 7, minute: 5)), '07:05');
      expect(formatClockTime((hour: 20, minute: 0)), '20:00');
    });
  });

  group('la scelta da una pianificazione salvata', () {
    test('vuota è «Solo a mano»', () {
      final choice = ScheduleChoice.fromSchedule('  ');
      expect(choice.preset, SchedulePreset.manual);
      expect(choice.schedule, '');
      expect(choice.cron, isNull);
    });

    test('un cron che è un chip apre quel chip, con la sua ora', () {
      final morning = ScheduleChoice.fromSchedule('0 8 * * *');
      expect(morning.preset, SchedulePreset.morning);
      expect(morning.timeText, '08:00');

      final evening = ScheduleChoice.fromSchedule('15 21 * * *');
      expect(evening.preset, SchedulePreset.evening);
      expect(evening.timeText, '21:15');

      final monday = ScheduleChoice.fromSchedule('30 9 * * 1');
      expect(monday.preset, SchedulePreset.monday);
      expect(monday.timeText, '09:30');

      expect(
        ScheduleChoice.fromSchedule('0 * * * *').preset,
        SchedulePreset.hourly,
      );
    });

    test('anche una frase che il parser capisce, come la porta la chat', () {
      final choice = ScheduleChoice.fromSchedule('ogni sera alle 9');
      expect(choice.preset, SchedulePreset.evening);
      expect(choice.timeText, '21:00');
      expect(choice.schedule, '0 21 * * *');
    });

    test('una frase letta a metà non è un chip: resta «Altro…», da '
        'correggere', () {
      // Il parser severo: prima «ogni giorno alle 9 per favore» apriva «Ogni
      // mattina» alle 09:00, e «ogni giorno lavorativo» pure.
      for (final text in [
        'ogni giorno alle 9 per favore',
        'ogni giorno lavorativo alle 9',
        'ogni giorno 8:30',
      ]) {
        final choice = ScheduleChoice.fromSchedule(text);
        expect(choice.preset, SchedulePreset.custom, reason: text);
        expect(choice.custom, text, reason: text);
        expect(choice.cron, isNull, reason: text);
      }
    });

    test('tutto il resto apre «Altro…» col testo com\'è', () {
      for (final text in [
        '30 7 * * 1-5',
        'ogni 2 ore',
        'quando mi va',
        '0 0 30 2 *',
      ]) {
        final choice = ScheduleChoice.fromSchedule(text);
        expect(choice.preset, SchedulePreset.custom, reason: text);
        expect(choice.custom, text, reason: text);
      }
    });
  });

  group('quello che la scelta mette nella bozza', () {
    test('le scelte rapide hanno le ore di base', () {
      String? cronOf(SchedulePreset p) =>
          const ScheduleChoice().withPreset(p).schedule;
      expect(cronOf(SchedulePreset.manual), '');
      expect(cronOf(SchedulePreset.hourly), '0 * * * *');
      expect(
        cronOf(SchedulePreset.morning),
        presetCron(SchedulePreset.morning),
      );
      expect(cronOf(SchedulePreset.evening), '0 20 * * *');
      expect(cronOf(SchedulePreset.monday), '0 9 * * 1');
    });

    test('un\'ora scritta cambia il cron; una che non si legge lo toglie', () {
      final morning = const ScheduleChoice().withPreset(SchedulePreset.morning);
      expect(morning.withTime('7.30').schedule, '30 7 * * *');

      final broken = morning.withTime('25');
      expect(broken.schedule, isNull);
      expect(broken.problem, 'Scrivi l\'ora come 08:00 o 8:30');
      // La bozza non prende in silenzio l'ora di prima.
      expect(broken.cron, isNull);
    });

    test('«Altro…» vuoto chiede di scrivere, non diventa «a mano»', () {
      final custom = const ScheduleChoice().withPreset(SchedulePreset.custom);
      expect(custom.schedule, isNull);
      expect(
        custom.problem,
        'Scrivi quando deve partire, o scegli un\'opzione',
      );
    });

    test('«Altro…» passa il testo alla bozza, che lo risolve', () {
      final choice = const ScheduleChoice(
        preset: SchedulePreset.custom,
      ).withCustom(' ogni 2 ore ');
      expect(choice.schedule, 'ogni 2 ore');
      expect(choice.cron, '0 */2 * * *');
      expect(
        AutomationDraft(schedule: choice.schedule!).resolvedCron,
        choice.cron,
      );

      final unknown = choice.withCustom('quando mi va');
      expect(unknown.problem, isNull);
      expect(unknown.schedule, 'quando mi va');
      expect(unknown.cron, isNull);
    });

    test('«Ogni mattina» e «Ogni sera» tengono la loro metà del giorno: '
        'un\'ora dell\'altra metà è un errore sul campo', () {
      // Prima «Ogni sera» alle 7 salvava «0 7 * * *» e si riapriva su «Ogni
      // mattina»: chi scriveva 7 per le 19 aveva in silenzio un lavoro del
      // mattino. L'errore, non un +12 in silenzio: il campo mostra quello che
      // hai scritto.
      final evening = const ScheduleChoice().withPreset(SchedulePreset.evening);
      final seven = evening.withTime('7');
      expect(
        seven.problem,
        'Per «Ogni sera» scegli un\'ora dalle 12:00 in poi',
      );
      expect(seven.problemFact, 'l\'ora non è di sera');
      expect(seven.schedule, isNull);
      expect(seven.cron, isNull);

      final morning = const ScheduleChoice().withPreset(SchedulePreset.morning);
      final one = morning.withTime('13:00');
      expect(
        one.problem,
        'Per «Ogni mattina» scegli un\'ora prima delle 12:00',
      );
      expect(one.problemFact, 'l\'ora non è di mattina');
      expect(one.schedule, isNull);
      expect(morning.withTime('12:00').problem, isNotNull);

      expect(evening.withTime('20:00').schedule, '0 20 * * *');
      expect(evening.withTime('12:00').schedule, '0 12 * * *');
      expect(morning.withTime('07:30').schedule, '30 7 * * *');
      expect(morning.withTime('11:59').schedule, '59 11 * * *');
      // «Ogni lunedì» va bene a ogni ora.
      final monday = const ScheduleChoice().withPreset(SchedulePreset.monday);
      expect(monday.withTime('21:00').problem, isNull);
      expect(monday.withTime('07:00').problem, isNull);
    });

    test('la metà del giorno è quella di matchPreset: ogni ora salvata si '
        'riapre sulla sua scelta, senza errore', () {
      for (var hour = 0; hour < 24; hour++) {
        final choice = ScheduleChoice.fromSchedule('15 $hour * * *');
        expect(
          choice.preset,
          hour < 12 ? SchedulePreset.morning : SchedulePreset.evening,
          reason: '$hour',
        );
        expect(choice.problem, isNull, reason: '$hour');
        expect(choice.schedule, '15 $hour * * *', reason: '$hour');
      }
      final reopened = ScheduleChoice.fromSchedule('0 7 * * *');
      expect(reopened.preset, SchedulePreset.morning);
      expect(reopened.timeText, '07:00');
      expect(reopened.problem, isNull);
    });

    test('ogni scelta tiene la sua ora, anche dopo essere passati da '
        'un\'altra', () {
      final morning = const ScheduleChoice()
          .withPreset(SchedulePreset.morning)
          .withTime('07:30');
      final evening = morning.withPreset(SchedulePreset.evening);
      expect(evening.timeText, '20:00');
      expect(evening.withPreset(SchedulePreset.morning).timeText, '07:30');
    });

    test('due scelte uguali sono uguali', () {
      final a = const ScheduleChoice().withPreset(SchedulePreset.morning);
      final b = const ScheduleChoice(
        preset: SchedulePreset.morning,
      ).withTime('08:00').withTime('08:00');
      expect(a.withTime('08:00'), b);
      expect(a.withTime('08:00').hashCode, b.hashCode);
      expect(a, isNot(a.withTime('09:00')));
    });
  });

  group('le prossime partenze', () {
    test('la prima come la dice la lista, le altre più corte', () {
      expect(nextFireLabels('0 8 * * *', _now), [
        'oggi alle 08:00',
        'domani alle 08:00',
        'gio alle 08:00',
      ]);
      expect(nextFireLabels('0 8 * * *', DateTime(2026, 11, 3, 9)), [
        'domani alle 08:00',
        'gio alle 08:00',
        'ven alle 08:00',
      ]);
    });

    test('nello stesso giorno della precedente, l\'ora sola', () {
      expect(nextFireLabels('0 * * * *', _now), [
        'oggi alle 08:00',
        '09:00',
        '10:00',
      ]);
      expect(nextFireLabels('*/30 * * * *', _now), [
        'tra 30 min',
        '08:00',
        '08:30',
      ]);
    });

    test('oltre la settimana, la data', () {
      expect(nextFireLabels('0 9 * * 1', _now), [
        'lunedì alle 09:00',
        'il 16/11 alle 09:00',
        'il 23/11 alle 09:00',
      ]);
    });

    test('la riga va a capo solo fra una data e l\'altra', () {
      final line = nextFiresLine('0 20 * * *', _now)!;
      expect(
        line.replaceAll(' ', ' '),
        'Prossime: oggi alle 20:00 · domani alle 20:00 · gio alle 20:00',
      );
      // Gli unici spazi che si spezzano sono dopo i «·».
      expect(' '.allMatches(line), hasLength(2));
      expect(line, isNot(contains(' ·')));
    });

    test('una data che non esiste non ha partenze', () {
      expect(nextFireLabels('0 0 30 2 *', _now), isEmpty);
      expect(nextFiresLine('0 0 30 2 *', _now), isNull);
    });

    test('«Solo a mano» ha il glifo ⏵, quello della piastrella della riga e '
        'del riepilogo', () {
      // Prima era la mano: accanto al ⏵ del riepilogo, nello stesso
      // fotogramma, la stessa scelta aveva due segni. La mano ora è di
      // «Serve te» nello storico.
      expect(schedulePresetIcon(SchedulePreset.manual), AppIcons.circlePlay);
      expect(
        SchedulePreset.values.map(schedulePresetIcon).toSet(),
        hasLength(SchedulePreset.values.length),
      );
    });

    test('solo la prima, «Prossima»; con un motivo, il motivo prima delle '
        'date', () {
      String plain(String? line) => line!.replaceAll(' ', ' ');
      expect(
        plain(nextFiresLine('0 20 * * *', _now, firstOnly: true)),
        'Prossima: oggi alle 20:00',
      );
      expect(
        plain(nextFiresLine('0 20 * * *', _now, lead: 'quando la riattivi')),
        'Prossime, quando la riattivi: oggi alle 20:00 · domani alle 20:00 · '
        'gio alle 20:00',
      );
      expect(
        plain(
          nextFiresLine(
            '0 20 * * *',
            _now,
            lead: 'quando la riattivi',
            firstOnly: true,
          ),
        ),
        'Prossima, quando la riattivi: oggi alle 20:00',
      );
      // Il motivo va a capo dove vuole; le date restano intere.
      final line = nextFiresLine(
        '0 20 * * *',
        _now,
        lead: 'quando la riattivi',
        firstOnly: true,
      )!;
      expect(line, contains('oggi alle 20:00'));
      expect(nextFiresLine('0 0 30 2 *', _now, lead: 'x'), isNull);
    });
  });

  group('la veste dei campi', () {
    test('automationFieldDecoration è quella delle impostazioni, col fuoco '
        'viola tenue di 2 px al posto del corallo', () {
      // Il corallo del fuoco stava a ΔE 12 dal rosso di un errore: il campo
      // vuoto appena aperto sembrava sbagliato.
      final decoration = automationFieldDecoration(hint: '08:00');
      final base = settingsInputDecoration(hint: '08:00');
      expect(decoration.hintText, '08:00');
      expect(decoration.filled, base.filled);
      expect(decoration.fillColor, base.fillColor);
      expect(decoration.border, base.border);
      expect(decoration.contentPadding, base.contentPadding);
      for (final border in [
        decoration.focusedBorder,
        decoration.focusedErrorBorder,
      ]) {
        final edge = border! as OutlineInputBorder;
        expect(edge.borderSide.color, HudTheme.violetSoft);
        expect(edge.borderSide.width, 2);
        expect(edge.borderRadius, BorderRadius.circular(12));
      }
      const icon = Icon(AppIcons.clock);
      expect(automationFieldDecoration(prefixIcon: icon).prefixIcon, icon);
    });
  });

  group('il campo', () {
    /// Il campo con la sua scelta, come lo tiene l'editor; il testo a
    /// [textScale].
    Future<ValueNotifier<ScheduleChoice>> pump(
      WidgetTester tester, {
      ScheduleChoice initial = const ScheduleChoice(),
      bool autofocus = false,
      bool firstNextOnly = false,
      String? nextLead,
      FocusNode? timeFocusNode,
      FocusNode? textFocusNode,
      double textScale = 1,
    }) async {
      final choice = ValueNotifier(initial);
      addTearDown(choice.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: textScale == 1 ? null : TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: ValueListenableBuilder(
                valueListenable: choice,
                builder: (context, value, _) => ScheduleField(
                  choice: value,
                  now: _now,
                  autofocus: autofocus,
                  firstNextOnly: firstNextOnly,
                  nextLead: nextLead,
                  timeFocusNode: timeFocusNode,
                  textFocusNode: textFocusNode,
                  onChanged: (c) => choice.value = c,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return choice;
    }

    Finder key(String k) => find.byKey(ValueKey(k));

    /// La riga delle prossime partenze, con gli spazi che non si spezzano
    /// scritti come spazi.
    String nextLine(WidgetTester tester) => tester
        .widget<Text>(key('auto.editor.schedule.next'))
        .data!
        .replaceAll(' ', ' ');

    InputDecoration decorationOf(WidgetTester tester, String k) =>
        tester.widget<TextField>(key(k)).decoration!;

    testWidgets('i sei chip, con «Solo a mano» scelto e la sua riga', (
      tester,
    ) async {
      await pump(tester);
      for (final p in SchedulePreset.values) {
        final chip = tester.widget<ChoiceChip>(
          key('auto.editor.schedule.${p.name}'),
        );
        expect(chip.selected, p == SchedulePreset.manual, reason: p.name);
        expect(chip.label, isA<Text>());
        expect(
          (chip.label as Text).data,
          schedulePresetLabel(p),
          reason: p.name,
        );
      }
      expect(
        find.text('Parte solo quando la avvii tu, con «Esegui ora».'),
        findsOneWidget,
      );
      expect(key('auto.editor.schedule.time'), findsNothing);
    });

    testWidgets('una scelta con l\'ora mostra il campo e le prossime', (
      tester,
    ) async {
      final choice = await pump(tester);
      await tester.tap(key('auto.editor.schedule.monday'));
      await tester.pumpAndSettle();

      expect(choice.value.preset, SchedulePreset.monday);
      expect(key('auto.editor.schedule.time'), findsOneWidget);
      expect(
        tester
            .widget<Text>(key('auto.editor.schedule.next'))
            .data!
            .replaceAll(' ', ' '),
        startsWith('Prossime: lunedì alle 09:00'),
      );
      expect(find.text('Parte solo mentre BrainiacPlus è aperto.'), findsOne);
    });

    testWidgets('l\'ora si sistema uscendo dal campo', (tester) async {
      final choice = await pump(
        tester,
        initial: const ScheduleChoice(preset: SchedulePreset.morning),
      );
      await tester.enterText(key('auto.editor.schedule.time'), '9');
      await tester.pump();
      expect(choice.value.timeText, '9');
      expect(choice.value.schedule, '0 9 * * *');

      // Il fuoco va altrove: «9» diventa «09:00».
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(choice.value.timeText, '09:00');
      expect(
        tester
            .widget<TextField>(key('auto.editor.schedule.time'))
            .controller!
            .text,
        '09:00',
      );
    });

    testWidgets('«Altro…» capisce e lo dice in parole, mai col cron nudo', (
      tester,
    ) async {
      final choice = await pump(tester);
      await tester.tap(key('auto.editor.schedule.custom'));
      await tester.pumpAndSettle();
      // Aprire «Altro…» porta il fuoco nel campo.
      final field = tester.widget<EditableText>(
        find.descendant(
          of: key('auto.editor.schedule.text'),
          matching: find.byType(EditableText),
        ),
      );
      expect(field.focusNode.hasFocus, isTrue);

      await tester.enterText(key('auto.editor.schedule.text'), '0 9 * * 1-5');
      await tester.pump();
      expect(choice.value.cron, '0 9 * * 1-5');
      expect(
        tester.widget<Text>(key('auto.editor.schedule.meaning')).data,
        'Capito: dal lunedì al venerdì alle 09:00.',
      );
    });

    testWidgets('quello che non sa dire in parole lo dice, e mostra le date', (
      tester,
    ) async {
      await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: '0 9 1-7 * *',
        ),
      );
      expect(
        tester.widget<Text>(key('auto.editor.schedule.meaning')).data,
        'La capisco, ma non so dirla in parole: guarda le date qui sotto.',
      );
      expect(key('auto.editor.schedule.next'), findsOneWidget);
    });

    testWidgets('una frase che non capisce: l\'errore e tre frasi da toccare', (
      tester,
    ) async {
      final choice = await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: 'quando mi va',
        ),
      );
      expect(
        tester.widget<Text>(key('auto.editor.schedule.customError')).data,
        'Non capisco «quando mi va».',
      );
      expect(key('auto.editor.schedule.next'), findsNothing);
      for (final (i, phrase) in kSchedulePhrases.indexed) {
        final chip = tester.widget<ActionChip>(
          key('auto.editor.schedule.phrase.$i'),
        );
        expect((chip.label as Text).data, phrase);
        // Ognuna la capisce davvero.
        expect(
          ScheduleChoice.fromSchedule(phrase).cron ??
              AutomationDraft(schedule: phrase).resolvedCron,
          isNotNull,
          reason: phrase,
        );
      }

      await tester.tap(key('auto.editor.schedule.phrase.0'));
      await tester.pumpAndSettle();
      expect(choice.value.custom, 'ogni mattina alle 8');
      expect(choice.value.cron, '0 8 * * *');
      expect(key('auto.editor.schedule.customError'), findsNothing);
    });

    testWidgets('una data che non esiste lo dice', (tester) async {
      await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: '0 0 30 2 *',
        ),
      );
      expect(
        tester.widget<Text>(key('auto.editor.schedule.customError')).data,
        'Non parte mai: «0 0 30 2 *» cade in una data che non esiste.',
      );
    });

    testWidgets('con autofocus il fuoco va sull\'ora della scelta', (
      tester,
    ) async {
      await pump(
        tester,
        initial: const ScheduleChoice(preset: SchedulePreset.morning),
        autofocus: true,
      );
      final time = tester.widget<EditableText>(
        find.descendant(
          of: key('auto.editor.schedule.time'),
          matching: find.byType(EditableText),
        ),
      );
      expect(time.focusNode.hasFocus, isTrue);
    });

    testWidgets('con autofocus su «Solo a mano» il fuoco va sul chip', (
      tester,
    ) async {
      await pump(tester, autofocus: true);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'auto.editor.schedule.manual',
      );
    });

    testWidgets('con firstNextOnly la riga dice la prima partenza; con un '
        'motivo, il motivo viene prima delle date', (tester) async {
      await pump(
        tester,
        initial: const ScheduleChoice(preset: SchedulePreset.evening),
        firstNextOnly: true,
      );
      expect(nextLine(tester), 'Prossima: oggi alle 20:00');

      await pump(
        tester,
        initial: const ScheduleChoice(preset: SchedulePreset.evening),
        nextLead: 'quando la riattivi',
      );
      expect(
        nextLine(tester),
        'Prossime, quando la riattivi: oggi alle 20:00 · domani alle 20:00 · '
        'gio alle 20:00',
      );

      // Anche senza il campo ora («Ogni ora») e con «Altro…».
      await pump(
        tester,
        initial: const ScheduleChoice(preset: SchedulePreset.hourly),
        nextLead: 'quando la riattivi',
        firstNextOnly: true,
      );
      expect(nextLine(tester), 'Prossima, quando la riattivi: oggi alle 08:00');
      await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: 'ogni 2 ore',
        ),
        firstNextOnly: true,
      );
      expect(nextLine(tester), 'Prossima: oggi alle 08:00');
    });

    testWidgets('a voce le prossime hanno la virgola al posto del «·», e spazi '
        'veri: con l\'ora accanto, senza, e con «Altro…»', (tester) async {
      final semantics = tester.ensureSemantics();
      String spoken() =>
          tester.getSemantics(key('auto.editor.schedule.next')).label;

      await pump(
        tester,
        initial: const ScheduleChoice(preset: SchedulePreset.evening),
        nextLead: 'quando la riattivi',
      );
      expect(
        spoken(),
        'Prossime, quando la riattivi: oggi alle 20:00, domani alle 20:00, '
        'gio alle 20:00',
      );
      // A vista, il «·» e gli spazi che non si spezzano restano.
      expect(nextLine(tester), contains('oggi alle 20:00 · domani'));

      await pump(
        tester,
        initial: const ScheduleChoice(preset: SchedulePreset.hourly),
      );
      expect(spoken(), 'Prossime: oggi alle 08:00, 09:00, 10:00');

      await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: 'ogni 2 ore',
        ),
        firstNextOnly: true,
      );
      expect(spoken(), 'Prossima: oggi alle 08:00');
      await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: 'ogni 2 ore',
        ),
      );
      expect(spoken(), 'Prossime: oggi alle 08:00, 10:00, 12:00');
      semantics.dispose();
    });

    testWidgets('un campo che non va ha il bordo rosso; giusto, torna il '
        'suo', (tester) async {
      final choice = await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: 'quando mi va',
        ),
      );
      var border =
          decorationOf(tester, 'auto.editor.schedule.text').enabledBorder!
              as OutlineInputBorder;
      expect(border.borderSide.color, HudTheme.danger);
      expect(border.borderSide.width, 1.5);
      border =
          decorationOf(tester, 'auto.editor.schedule.text').focusedBorder!
              as OutlineInputBorder;
      expect(border.borderSide.color, HudTheme.danger);
      expect(border.borderSide.width, 2);

      choice.value = choice.value.withCustom('ogni 2 ore');
      await tester.pump();
      expect(
        decorationOf(tester, 'auto.editor.schedule.text').enabledBorder,
        isNull,
      );
      // Giusto, col fuoco ha l'anello dell'area: viola tenue, non corallo.
      border =
          decorationOf(tester, 'auto.editor.schedule.text').focusedBorder!
              as OutlineInputBorder;
      expect(border.borderSide.color, HudTheme.violetSoft);
      expect(border.borderSide.width, 2);

      choice.value = const ScheduleChoice(
        preset: SchedulePreset.morning,
      ).withTime('25');
      await tester.pump();
      border =
          decorationOf(tester, 'auto.editor.schedule.time').enabledBorder!
              as OutlineInputBorder;
      expect(border.borderSide.color, HudTheme.danger);
      expect(border.borderSide.width, 1.5);
      border =
          decorationOf(tester, 'auto.editor.schedule.time').focusedBorder!
              as OutlineInputBorder;
      expect(border.borderSide.color, HudTheme.danger);
      expect(border.borderSide.width, 2);

      choice.value = choice.value.withTime('7:30');
      await tester.pump();
      expect(
        decorationOf(tester, 'auto.editor.schedule.time').enabledBorder,
        isNull,
      );
      border =
          decorationOf(tester, 'auto.editor.schedule.time').focusedBorder!
              as OutlineInputBorder;
      expect(border.borderSide.color, HudTheme.violetSoft);
      expect(border.borderSide.width, 2);
    });

    testWidgets('la riga d\'errore ha la croce rossa, come ogni errore '
        'dell\'area: il triangolo è l\'avviso ambra', (tester) async {
      await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: 'quando mi va',
        ),
      );
      final glyph = tester.widget<Icon>(
        find.descendant(
          of: find.byType(ScheduleErrorLine),
          matching: find.byType(Icon),
        ),
      );
      expect(glyph.icon, AppIcons.xCircle);
      expect(glyph.color, HudTheme.danger);
      expect(glyph.size, 14);
    });

    testWidgets('col testo al doppio i glifi crescono con le parole: i chip a '
        '32, la croce dell\'errore e la spunta di «Capito» a 28', (
      tester,
    ) async {
      // Nell'editor il campo sta in una vista che scorre; qui no, e al
      // doppio non entra nei 600 px della finestra dei test.
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final choice = await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: 'quando mi va',
        ),
        textScale: 2,
      );
      Size glyph(Finder of, IconData icon) =>
          tester.getSize(find.descendant(of: of, matching: find.byIcon(icon)));
      for (final p in SchedulePreset.values) {
        expect(
          glyph(key('auto.editor.schedule.${p.name}'), schedulePresetIcon(p)),
          const Size(32, 32),
          reason: p.name,
        );
      }
      expect(
        glyph(find.byType(ScheduleErrorLine), AppIcons.xCircle),
        const Size(28, 28),
      );

      choice.value = choice.value.withCustom('ogni 2 ore');
      await tester.pumpAndSettle();
      expect(
        glyph(
          find.ancestor(
            of: key('auto.editor.schedule.meaning'),
            matching: find.byType(Row),
          ),
          AppIcons.check,
        ),
        const Size(28, 28),
      );
    });

    testWidgets('l\'errore sotto il campo non è una regione viva: lo porta '
        'il campo, nell\'etichetta per il lettore di schermo', (tester) async {
      // Nell'etichetta, non nel suggerimento: su Linux ATK riceve solo
      // etichetta e valore, e Orca un errore nel suggerimento non lo sentiva.
      final semantics = tester.ensureSemantics();
      final choice = await pump(
        tester,
        initial: const ScheduleChoice(
          preset: SchedulePreset.custom,
          custom: 'quando mi va',
        ),
      );
      expect(
        find.descendant(
          of: find.byType(ScheduleErrorLine),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && (w.properties.liveRegion ?? false),
          ),
        ),
        findsNothing,
      );
      var field = tester.getSemantics(key('auto.editor.schedule.text'));
      expect(
        field.label,
        contains(
          'Quando, a parole o con un cron, errore: Non capisco «quando mi '
          'va».',
        ),
      );
      expect(field.hint, isEmpty);

      choice.value = const ScheduleChoice(
        preset: SchedulePreset.morning,
      ).withTime('25');
      await tester.pump();
      field = tester.getSemantics(key('auto.editor.schedule.time'));
      expect(
        field.label,
        contains(
          'Ora di «Ogni mattina», errore: Scrivi l\'ora come 08:00 o 8:30',
        ),
      );
      expect(field.hint, isEmpty);

      // Giusto, l'etichetta torna il nome del campo.
      choice.value = choice.value.withTime('07:30');
      await tester.pump();
      field = tester.getSemantics(key('auto.editor.schedule.time'));
      expect(field.label, contains('Ora di «Ogni mattina»'));
      expect(field.label, isNot(contains('errore')));
      semantics.dispose();
    });

    testWidgets('l\'ora e il testo usano i fuochi che l\'editor gli dà, e '
        'non li chiudono', (tester) async {
      final time = FocusNode(debugLabel: 'test.time');
      final text = FocusNode(debugLabel: 'test.text');
      final choice = await pump(
        tester,
        initial: const ScheduleChoice(preset: SchedulePreset.morning),
        timeFocusNode: time,
        textFocusNode: text,
      );
      expect(
        tester.widget<TextField>(key('auto.editor.schedule.time')).focusNode,
        same(time),
      );
      // L'ora si sistema uscendo dal campo anche col fuoco dell'editor.
      time.requestFocus();
      await tester.pump();
      await tester.enterText(key('auto.editor.schedule.time'), '9');
      await tester.pump();
      time.unfocus();
      await tester.pumpAndSettle();
      expect(choice.value.timeText, '09:00');

      choice.value = choice.value.withPreset(SchedulePreset.custom);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('auto.editor.schedule.text')).focusNode,
        same(text),
      );

      // Sono dell'editor: tolto il campo, li chiude lui. Chiusi due volte
      // darebbero errore.
      await tester.pumpWidget(const SizedBox());
      time.dispose();
      text.dispose();
    });

    testWidgets(
      'i chip: etichette a 13 px, sotto quelle dei campi; alti 40 come i '
      'pulsanti, col loro raggio',
      (tester) async {
        await pump(tester);
        final chip = key('auto.editor.schedule.morning');
        final label = tester.widget<RichText>(
          find.descendant(
            of: find.descendant(of: chip, matching: find.text('Ogni mattina')),
            matching: find.byType(RichText),
          ),
        );
        expect(label.text.style!.fontSize, 13);
        expect(label.text.style!.fontWeight, FontWeight.w500);
        final drawn = tester.getRect(
          find.descendant(of: chip, matching: find.byType(Ink)).first,
        );
        expect(drawn.height, 40);
        final shape = ChipTheme.of(tester.element(chip)).shape;
        expect(shape, isA<RoundedRectangleBorder>());
        expect(
          (shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(10),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  });
}
