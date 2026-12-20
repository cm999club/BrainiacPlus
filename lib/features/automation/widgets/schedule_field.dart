import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/glass_chips.dart';
import '../../../core/utils/relative_future.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/widgets/settings_input.dart';
import '../../settings/widgets/settings_text.dart';
import '../services/cron_schedule.dart';
import '../services/schedule_parser.dart';

// «Quando» nell'editor delle automazioni: sei scelte rapide, un'ora accanto
// a quelle che ne hanno una, e «Altro…» per una frase o un cron. Prima era
// un campo di testo solo, dove bisognava sapere che «0 8 * * *» voleva dire
// «ogni mattina» e scoprire alle 3 di notte che «quando mi va» non voleva
// dire niente.

/// Un'ora scritta a mano: «8», «8:30», «08.30». Null se non è un'ora del
/// giorno.
ClockTime? parseClockTime(String text) {
  final match = RegExp(r'^\s*(\d{1,2})(?:[:.](\d{2}))?\s*$').firstMatch(text);
  if (match == null) return null;
  final hour = int.parse(match.group(1)!);
  final minute = match.group(2) == null ? 0 : int.parse(match.group(2)!);
  if (hour > 23 || minute > 59) return null;
  return (hour: hour, minute: minute);
}

/// «08:30»: un'ora del giorno, 24 ore, con lo zero davanti.
String formatClockTime(ClockTime time) =>
    '${_two(time.hour)}:${_two(time.minute)}';

String _two(int n) => n.toString().padLeft(2, '0');

/// La scelta di «Quando» com'è nel modulo, senza widget: quale scelta
/// rapida, l'ora scritta in ognuna e il testo di «Altro…».
///
/// Ogni scelta con un'ora tiene la sua: passando da «Ogni mattina» alle 07:30
/// a «Ogni sera» e ritorno, le 07:30 sono ancora lì. Quello che hai scritto
/// non si perde perché hai provato un'altra scelta.
@immutable
class ScheduleChoice {
  const ScheduleChoice({
    this.preset = SchedulePreset.manual,
    this.times = const {},
    this.custom = '',
  });

  /// La scelta che mostra [schedule], com'è salvato in una bozza: vuoto
  /// («Solo a mano»), un cron o una frase. Un cron (o una frase) che
  /// corrisponde a una scelta rapida apre quella, con la sua ora; tutto il
  /// resto apre «Altro…» col testo com'è, anche quando non si capisce: lì
  /// si vede l'errore e come correggerlo.
  factory ScheduleChoice.fromSchedule(String schedule) {
    final text = schedule.trim();
    if (text.isEmpty) return const ScheduleChoice();
    final cron = _resolve(text);
    final match = cron == null
        ? (preset: SchedulePreset.custom, at: null)
        : matchPreset(cron);
    if (match.preset == SchedulePreset.custom) {
      return ScheduleChoice(preset: SchedulePreset.custom, custom: text);
    }
    return ScheduleChoice(
      preset: match.preset,
      times: {if (match.at case final at?) match.preset: formatClockTime(at)},
    );
  }

  final SchedulePreset preset;

  /// L'ora scritta nel campo di ogni scelta che ne ha uno, com'è scritta.
  final Map<SchedulePreset, String> times;

  /// Il testo di «Altro…»: una frase («ogni 2 ore») o un cron.
  final String custom;

  /// Le scelte che hanno un'ora accanto.
  static bool hasTime(SchedulePreset preset) =>
      preset == SchedulePreset.morning ||
      preset == SchedulePreset.evening ||
      preset == SchedulePreset.monday;

  /// L'ora di una scelta quando non ne scrivi un'altra.
  static ClockTime defaultTime(SchedulePreset preset) => switch (preset) {
    SchedulePreset.evening => kEvening,
    SchedulePreset.monday => kMonday,
    _ => kMorning,
  };

  /// Il testo del campo ora di [preset]: quello scritto, o l'ora di base.
  String timeTextOf(SchedulePreset preset) =>
      times[preset] ?? formatClockTime(defaultTime(preset));

  /// Il testo del campo ora della scelta di adesso.
  String get timeText => timeTextOf(preset);

  /// L'ora della scelta di adesso, se ne ha una e si legge.
  ClockTime? get time => hasTime(preset) ? parseClockTime(timeText) : null;

  /// Quello che manca perché la scelta dica un orario, detto a chi compila;
  /// null = niente. Solo i difetti del modulo: una frase che non si capisce
  /// la dice la bozza (`AutomationDraft.blockedReason`), con le parole che
  /// usa ovunque.
  String? get problem => problemIn(italianL10n);

  /// [problem] nella lingua di [t].
  String? problemIn(AppLocalizations t) => switch (_fault) {
    _ChoiceFault.unreadable => t.schedProblemUnreadable,
    _ChoiceFault.notMorning => t.schedProblemNotMorning(_eveningFrom),
    _ChoiceFault.notEvening => t.schedProblemNotEvening(_eveningFrom),
    _ChoiceFault.empty => t.schedProblemEmpty,
    null => null,
  };

  /// [problem] detto come un fatto, per «Stato» nel riepilogo: lì si dice
  /// perché non partirà, il rimedio sta già sotto il campo.
  String? get problemFact => problemFactIn(italianL10n);

  /// [problemFact] nella lingua di [t].
  String? problemFactIn(AppLocalizations t) => switch (_fault) {
    _ChoiceFault.unreadable => t.schedFactUnreadable,
    _ChoiceFault.notMorning => t.schedFactNotMorning,
    _ChoiceFault.notEvening => t.schedFactNotEvening,
    _ChoiceFault.empty => t.schedFactEmpty,
    null => null,
  };

  /// Il difetto del modulo, se c'è.
  ///
  /// «Ogni mattina» e «Ogni sera» tengono la loro metà del giorno, quella di
  /// `matchPreset` ([kEveningFromHour]): un'ora dell'altra metà si salvava
  /// lo stesso e si riapriva sull'altra scelta, e chi scriveva 7 per le 19
  /// aveva in silenzio un lavoro del mattino. Un errore sul campo, non un
  /// +12 in silenzio: il campo mostra quello che hai scritto.
  _ChoiceFault? get _fault {
    if (hasTime(preset)) {
      final hour = time?.hour;
      if (hour == null) return _ChoiceFault.unreadable;
      if (preset == SchedulePreset.morning && hour >= kEveningFromHour) {
        return _ChoiceFault.notMorning;
      }
      if (preset == SchedulePreset.evening && hour < kEveningFromHour) {
        return _ChoiceFault.notEvening;
      }
    }
    if (preset == SchedulePreset.custom && custom.trim().isEmpty) {
      return _ChoiceFault.empty;
    }
    return null;
  }

  /// «12:00»: dove finisce la mattina e comincia la sera.
  static final _eveningFrom = formatClockTime((
    hour: kEveningFromHour,
    minute: 0,
  ));

  /// Quello che va nella bozza: vuoto per «Solo a mano», il cron della
  /// scelta rapida, il testo di «Altro…». Null finché c'è un [problem]:
  /// un'ora che non si legge non diventa in silenzio quella di prima.
  String? get schedule {
    if (problem != null) return null;
    return switch (preset) {
      SchedulePreset.manual => '',
      SchedulePreset.custom => custom.trim(),
      SchedulePreset.hourly => presetCron(preset),
      _ => presetCron(preset, at: time),
    };
  }

  /// Il cron che la scelta produce adesso, o null: a mano, con un
  /// [problem], o con un testo di «Altro…» che non si capisce.
  String? get cron {
    final text = schedule;
    return text == null || text.isEmpty ? null : _resolve(text);
  }

  /// Quello che «Altro…» ha capito, detto in parole: «Capito: ogni giorno
  /// alle 22:00.», o «La capisco, ma non so dirla in parole: guarda le date
  /// qui sotto.» per un cron che `describeCron` non sa dire (riporterebbe il
  /// cron nudo). Null per le altre scelte, per un testo che non si capisce e
  /// per una data che non esiste.
  ///
  /// Uno solo per la riga sotto il campo e per quello che l'editor dice a
  /// voce su Linux, quando la frase torna a capirsi: due copie prima o poi
  /// smettono di dire lo stesso.
  String? get meaning => meaningIn(italianL10n);

  /// [meaning] nella lingua di [t].
  String? meaningIn(AppLocalizations t) {
    if (preset != SchedulePreset.custom) return null;
    final cron = _resolve(custom.trim());
    if (cron == null || isImpossibleCron(cron)) return null;
    final described = describeCron(cron, t);
    return !cronHasWords(cron)
        ? t.schedMeaningNoWords
        : t.schedMeaning(described);
  }

  /// La stessa scelta su [preset], con le ore e il testo di prima.
  ScheduleChoice withPreset(SchedulePreset preset) =>
      ScheduleChoice(preset: preset, times: times, custom: custom);

  /// L'ora scritta per la scelta di adesso.
  ScheduleChoice withTime(String text) => ScheduleChoice(
    preset: preset,
    times: {...times, preset: text},
    custom: custom,
  );

  /// Il testo di «Altro…».
  ScheduleChoice withCustom(String text) =>
      ScheduleChoice(preset: preset, times: times, custom: text);

  @override
  bool operator ==(Object other) =>
      other is ScheduleChoice &&
      other.preset == preset &&
      other.custom == custom &&
      mapEquals(other.times, times);

  @override
  int get hashCode => Object.hash(
    preset,
    custom,
    Object.hashAllUnordered([
      for (final e in times.entries) Object.hash(e.key, e.value),
    ]),
  );
}

/// I difetti del modulo di «Quando», per [ScheduleChoice.problem]: un'ora
/// che non si legge, un'ora dell'altra metà del giorno, «Altro…» vuoto.
enum _ChoiceFault { unreadable, notMorning, notEvening, empty }

/// Il cron di [text], scritto a mano o detto a parole, come lo risolve la
/// bozza (`AutomationDraft.resolvedCron`); null se non si capisce.
///
/// Il parser severo, come la bozza: «Capito» solo per una frase che dice
/// quando e basta. Con «ogni giorno alle 9 per favore» il «per favore»
/// spariva dal cron, e con lui tutto quello che il parser non sapeva
/// leggere.
String? _resolve(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  if (ScheduleParser.isValidCron(trimmed)) return trimmed;
  return ScheduleParser().tryParse(trimmed, strict: true);
}

/// Le etichette delle scelte rapide, nell'ordine dei chip.
String schedulePresetLabel(SchedulePreset preset, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (preset) {
    SchedulePreset.manual => t.arsManualOnly,
    SchedulePreset.hourly => t.schedPresetHourly,
    SchedulePreset.morning => t.schedPresetMorning,
    SchedulePreset.evening => t.schedPresetEvening,
    SchedulePreset.monday => t.schedPresetMonday,
    SchedulePreset.custom => t.schedPresetCustom,
  };
}

/// Il glifo di ogni scelta rapida. «Solo a mano» è il ⏵ della piastrella
/// delle righe e del riepilogo: prima era la mano, e nello stesso
/// fotogramma la stessa scelta aveva due segni. La mano è di «Serve te»,
/// nello storico.
IconData schedulePresetIcon(SchedulePreset preset) => switch (preset) {
  SchedulePreset.manual => AppIcons.circlePlay,
  SchedulePreset.hourly => AppIcons.repeat,
  SchedulePreset.morning => AppIcons.sunrise,
  SchedulePreset.evening => AppIcons.sunset,
  SchedulePreset.monday => AppIcons.calendarDays,
  SchedulePreset.custom => AppIcons.squarePen,
};

/// Le frasi che «Altro…» offre quando non capisce: tre forme diverse, tutte
/// capite dal parser, da toccare invece di indovinare.
const kSchedulePhrases = [
  'ogni mattina alle 8',
  'ogni lunedì alle 9:30',
  'ogni 2 ore',
];

/// Le prossime [count] partenze di [cron] dopo [now], per la riga
/// «Prossime»: la prima come la dice la lista («oggi alle 08:00», «tra 5
/// min»), le altre più corte — l'ora sola nello stesso giorno della
/// precedente, «domani», poi il giorno della settimana abbreviato («gio alle
/// 08:00»), poi la data. Vuota per un cron che non scatta mai.
List<String> nextFireLabels(
  String cron,
  DateTime now, {
  int count = 3,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final labels = <String>[];
  DateTime? previous;
  for (final at in nextFires(cron, now, count: count)) {
    final days = _dayIndex(at) - _dayIndex(now);
    if (previous == null) {
      labels.add(formatWhen(at, now: now, l10n: t));
    } else if (_dayIndex(at) == _dayIndex(previous)) {
      labels.add(formatClock(at));
    } else if (days >= 2 && days <= 6) {
      labels.add(
        t.whenWeekday(t.weekdayShort('${at.weekday}'), formatClock(at)),
      );
    } else {
      labels.add(formatWhen(at, now: now, l10n: t));
    }
    previous = at;
  }
  return labels;
}

/// «Prossime: oggi alle 08:00 · domani alle 08:00 · gio alle 08:00», o
/// null per un cron che non scatta mai.
///
/// Con [firstOnly] solo la prima, «Prossima: oggi alle 08:00»: accanto c'è
/// il riepilogo, che dice le tre. Con [lead] il motivo per cui non partirà
/// ancora, prima delle date: «Prossima, quando la riattivi: oggi alle
/// 08:00». Senza, la riga prometteva partenze che non ci sarebbero state.
///
/// Va a capo solo fra una data e l'altra, dopo il «·» (o dentro il
/// motivo): in una colonna stretta (il riepilogo) una riga che comincia con
/// «· gio» o finisce con «oggi alle» si legge male. Gli spazi dentro una
/// data sono spazi che non si spezzano.
String? nextFiresLine(
  String cron,
  DateTime now, {
  String? lead,
  bool firstOnly = false,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final labels = nextFireLabels(cron, now, count: firstOnly ? 1 : 3, l10n: t);
  if (labels.isEmpty) return null;
  String whole(String s) => s.replaceAll(' ', '\u00a0');
  final head = labels.length == 1 ? t.schedNextOne : t.schedNextMany;
  final why = lead?.trim() ?? '';
  return '$head${why.isEmpty ? '' : ', $why'}:\u00a0'
      '${labels.map(whole).join('\u00a0· ')}';
}

/// [line] di [nextFiresLine] come la sente il lettore di schermo: il «·» fra
/// due date è una virgola, come in tutte le parole dell'area dette a voce, e
/// gli spazi che non si spezzano sono spazi. Prima, stretto, si sentiva
/// «oggi alle 08:00 · domani alle 08:00»: il «·» detto «punto», o niente.
/// Davanti al «·» c'è uno spazio che non si spezza: un `replaceAll(' · ')`
/// non lo trovava.
String _spokenNext(String line) =>
    line.replaceAll(RegExp('[ \u00a0]· '), ', ').replaceAll('\u00a0', ' ');

/// Il bordo dei chip dell'editor a riposo: bianco al 35 %, 3:1 sulla notte
/// del dialogo come chiede un controllo. Quello pieno di GlassChipTheme, su
/// dieci chip in un modulo, pesava più del pulsante che conta.
final _restEdge = Colors.white.withValues(alpha: 0.35);

/// Il glifo di un chip di «Quando» a riposo: il bianco del testo di corpo.
/// Prima era il corallo di GlassChips: sei glifi corallo a riposo, più il
/// chip scelto, il bordo del campo col fuoco, l'occhiello e il primario, e
/// il colore dell'azione non indicava più niente. Il chip scelto lo tiene
/// bianco, sul suo fondo corallo.
IconThemeData scheduleChipGlyph({required bool selected}) => IconThemeData(
  color: selected ? GlassChips.chosenInk : Colors.white.withValues(alpha: 0.75),
);

/// Il velo del fuoco della tastiera sui chip: il bianco al 20 %, come sui
/// pulsanti e nelle righe delle impostazioni. Il 12 % di GlassChips, sulla
/// notte del dialogo, si vedeva appena.
final _chipFocusVeil = Colors.white.withValues(alpha: 0.20);

/// I chip col movimento ridotto: senza le dissolvenze di Material (la scelta
/// 195 ms, l'accensione 75 ms), come vuole ogni animazione dell'app.
final kStillChips = ChipAnimationStyle(
  enableAnimation: AnimationStyle.noAnimation,
  selectAnimation: AnimationStyle.noAnimation,
  avatarDrawerAnimation: AnimationStyle.noAnimation,
  deleteDrawerAnimation: AnimationStyle.noAnimation,
);

/// I chip dell'editor: il vetro di [GlassChipTheme], col bordo a riposo più
/// tenue e il fuoco della tastiera come sui pulsanti, un bordo violetSoft di
/// 2 px e un velo al 20 %. Il solo velo bianco al 12 % di GlassChips, su un
/// chip scelto (il corallo al 30 %), non si vedeva.
///
/// Le etichette a 13 px medio, il raggio 10 dei pulsanti: prima erano a 14
/// col raggio 8, più grandi dell'etichetta del campo che li sceglie
/// («Quando», 13), e le scelte pesavano più della domanda.
class EditorChipTheme extends StatelessWidget {
  const EditorChipTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => GlassChipTheme(
    restEdge: _restEdge,
    child: Builder(
      builder: (context) {
        final theme = ChipTheme.of(context);
        final edge = theme.side;
        final label = theme.labelStyle;
        // La riga dell'etichetta resta alta quanto prima (20 px a 14 per
        // 1,43): a 13 px con la stessa proporzione il chip scendeva a 38,6
        // px, sotto i 40 dei pulsanti accanto.
        final size = label?.fontSize;
        final height = label?.height;
        final line = size == null || height == null ? null : size * height;
        // Il bordo si disegna fuori dalla forma, a riposo come col fuoco:
        // così i 2 px del fuoco non allargano il chip, e quelli accanto non
        // si spostano mentre si passa con Tab.
        return Theme(
          data: Theme.of(context).copyWith(focusColor: _chipFocusVeil),
          child: ChipTheme(
            data: theme.copyWith(
              // Alti 40 px, come i pulsanti del modulo: un bersaglio resta
              // almeno 40×40. `VisualDensity.standard` da solo, su Linux,
              // lasciava i chip a 36.
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              labelStyle: label?.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: line == null ? null : line / 13,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              side: WidgetStateBorderSide.resolveWith(
                (states) =>
                    (states.contains(WidgetState.focused)
                            ? const BorderSide(
                                color: HudTheme.violetSoft,
                                width: 2,
                              )
                            : WidgetStateProperty.resolveAs<BorderSide?>(
                                    edge,
                                    states,
                                  ) ??
                                  BorderSide.none)
                        .copyWith(strokeAlign: BorderSide.strokeAlignOutside),
              ),
            ),
            child: child,
          ),
        );
      },
    ),
  );
}

/// Una riga d'errore sotto (o accanto a) un campo: la croce nel rosso dei
/// guasti, come ogni errore dell'area, e le parole nel rosso schiarito che
/// si legge (6,6:1). Prima era il triangolo, che nell'area è l'avviso ambra:
/// un errore e un avviso avevano la stessa forma.
///
/// Non è una regione viva: l'errore lo porta il campo stesso, nella sua
/// etichetta per il lettore di schermo («…, errore: …»), e lo annuncia il
/// motivo del piede, l'unica regione viva dell'editor. Prima le regioni
/// erano tre (il piede, «Stato» e questa riga), e il testo scritto si
/// sentiva tre volte. Nell'etichetta, non nel suggerimento: su Linux ATK
/// riceve dal motore solo etichetta e valore, e un errore nel suggerimento
/// Orca non lo sentiva mai.
class ScheduleErrorLine extends StatelessWidget {
  const ScheduleErrorLine(this.text, {super.key, this.textKey});

  final String text;

  /// La chiave del testo, per i test e Marionette.
  final Key? textKey;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 2),
        // Cresce col testo accanto: col testo al doppio, un glifo di 14
        // accanto a parole di 25 non si vedeva più come il loro segno.
        child: Icon(
          AppIcons.xCircle,
          size: 14,
          color: HudTheme.danger,
          applyTextScaling: true,
        ),
      ),
      const SizedBox(width: 6),
      Flexible(
        child: Text(text, key: textKey, style: _error),
      ),
    ],
  );
}

/// Quanta aria lascia il Tab sopra e sotto il campo che prende il fuoco:
/// quanto la sfumatura delle viste che scorrono dell'editor.
const double _focusMargin = 24;

/// Il passo del Tab nel modulo dell'editor, per ogni suo
/// `OrderedTraversalPolicy`: [node] prende il fuoco, e il suo campo si
/// mostra con [_focusMargin] px d'aria sopra e sotto, fuori dalle sfumature
/// in cima e in fondo alla vista, subito, andando avanti come tornando
/// indietro. Prima il Tab lo portava raso al bordo: a 1100×760 «Su quale
/// progetto» finiva dentro la sfumatura in fondo, e il suo bordo viola
/// sfumava via.
///
/// Il campo intero, bordo compreso: di un campo di testo il fuoco sta nel
/// testo, dentro il bordo che lo disegna. Sta qui, sotto tutti i campi:
/// l'editor importa questo file, e questo file nessun widget dell'area.
void revealFocused(
  FocusNode node, {
  ScrollPositionAlignmentPolicy? alignmentPolicy,
  double? alignment,
  Duration? duration,
  Curve? curve,
}) {
  node.requestFocus();
  final context = node.context;
  if (context == null) return;
  var target = context.findRenderObject();
  var steps = 0;
  context.visitAncestorElements((element) {
    // Fino alla vista che scorre, e non oltre: un pulsante fuori dal modulo
    // non ha un campo da cercare.
    if (element.widget is Scrollable || ++steps > 40) return false;
    if (element.widget is InputDecorator) {
      target = element.findRenderObject();
      return false;
    }
    return true;
  });
  final box = target;
  if (box is! RenderBox || !box.hasSize) return;
  box.showOnScreen(
    rect: Rect.fromLTRB(
      0,
      -_focusMargin,
      box.size.width,
      box.size.height + _focusMargin,
    ),
  );
}

/// La veste dei campi dell'editor: quella delle impostazioni, col fuoco
/// dell'area, l'anello viola tenue di 2 px. Il corallo del fuoco delle
/// impostazioni stava a ΔE 12 dal rosso di un campo che non va: l'editor si
/// apriva su un campo vuoto che sembrava sbagliato, e un campo col fuoco
/// sopra un avviso ambra sembrava l'errore. Anche con un errore (senza,
/// Flutter ripiega sul bordo di base, che qui è nessuno).
///
/// Sta qui, sotto tutti i campi del modulo: l'editor importa questo file, e
/// questo file nessun widget dell'area.
InputDecoration automationFieldDecoration({String? hint, Widget? prefixIcon}) {
  final focused = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: HudTheme.violetSoft, width: 2),
  );
  return settingsInputDecoration(
    hint: hint,
    prefixIcon: prefixIcon,
  ).copyWith(focusedBorder: focused, focusedErrorBorder: focused);
}

/// [decoration] con il bordo di un campo che non va: il rosso dei guasti,
/// 1,5 px a riposo e 2 col fuoco, al posto del bordo che non c'era e
/// dell'anello viola del fuoco. Prima l'errore stava solo nelle parole
/// sotto, e il campo da correggere era l'unico senza un bordo. Le parole
/// restano quelle sotto il campo.
InputDecoration _invalid(InputDecoration decoration) {
  OutlineInputBorder edge(double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: HudTheme.danger, width: width),
  );
  return decoration.copyWith(enabledBorder: edge(1.5), focusedBorder: edge(2));
}

/// L'etichetta di un campo per il lettore di schermo, con l'errore se c'è:
/// «Ora di «Ogni mattina», errore: Scrivi l'ora come 08:00 o 8:30»
/// ([ScheduleErrorLine]).
String _withError(String label, String? error, AppLocalizations t) =>
    error == null ? label : t.schedWithError(label, error);

/// Il giorno di calendario di [t], contato dal 1970, in UTC: nessun cambio
/// dell'ora accorcia un giorno (come in `relative_future.dart`).
int _dayIndex(DateTime t) =>
    DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

/// Il testo di una riga sotto i campi: 12,5 px, bianco al 60 %.
final _helper = SettingsText.helper;

/// Le prossime partenze: le cifre tabellari, che non ballano mentre cambi
/// l'ora, nel carattere del testo, bianco al 66 %. In monospace tutta la
/// frase si leggeva come codice.
final _times = TextStyle(
  fontSize: 12.5,
  height: 1.4,
  fontFeatures: const [FontFeature.tabularFigures()],
  color: Colors.white.withValues(alpha: 0.66),
);

/// L'errore di un campo: il rosso schiarito delle impostazioni, 6,6:1.
final _error = TextStyle(
  fontSize: 12.5,
  height: 1.4,
  color: SettingsText.errorColor,
);

/// Il campo «Quando» dell'editor: i chip delle scelte rapide, l'ora o il
/// testo libero sotto, e le prossime partenze dette in parole.
///
/// Non tiene la scelta: la riceve in [choice] e la restituisce cambiata in
/// [onChanged], così l'editor la confronta con quella di partenza per
/// sapere se c'è qualcosa da perdere.
class ScheduleField extends StatefulWidget {
  const ScheduleField({
    super.key,
    required this.choice,
    required this.onChanged,
    required this.now,
    this.autofocus = false,
    this.reduceMotion = false,
    this.nextLead,
    this.firstNextOnly = false,
    this.timeFocusNode,
    this.textFocusNode,
  });

  final ScheduleChoice choice;
  final ValueChanged<ScheduleChoice> onChanged;

  /// L'istante da cui si contano le prossime partenze.
  final DateTime now;

  /// Il fuoco va qui all'apertura: sul campo ora o sul testo libero quando
  /// la scelta ne ha uno, sul chip scelto altrimenti.
  final bool autofocus;

  /// Movimento ridotto (del sistema o il «Risparmio energia»): i chip
  /// cambiano scelta senza la dissolvenza di Material.
  final bool reduceMotion;

  /// Perché la pianificazione, che si capisce, non partirà ancora, detto
  /// come quello che la farebbe partire («quando la riattivi»): va davanti
  /// alle date, «Prossima, quando la riattivi: …». Null quando partirà.
  final String? nextLead;

  /// Solo la prima partenza, «Prossima: …»: accanto c'è il riepilogo, che
  /// dice le tre.
  final bool firstNextOnly;

  /// Il fuoco del campo ora e del testo di «Altro…», quando li tiene chi
  /// usa il campo: l'editor ci porta il cursore quando «Quando» è da
  /// sistemare. Senza, il campo ne fa due suoi. Chi li passa li chiude.
  final FocusNode? timeFocusNode;
  final FocusNode? textFocusNode;

  @override
  State<ScheduleField> createState() => _ScheduleFieldState();
}

class _ScheduleFieldState extends State<ScheduleField> {
  late final _time = TextEditingController(text: widget.choice.timeText);
  late final _custom = TextEditingController(text: widget.choice.custom);

  /// I fuochi del campo stesso, nati solo se chi lo usa non ne passa.
  FocusNode? _ownTimeFocus;
  FocusNode? _ownTextFocus;

  final _chipFocus = {
    for (final p in SchedulePreset.values)
      p: FocusNode(debugLabel: 'auto.editor.schedule.${p.name}'),
  };

  ScheduleChoice get _choice => widget.choice;

  FocusNode _timeFocusOf(ScheduleField w) =>
      w.timeFocusNode ??
      (_ownTimeFocus ??= FocusNode(debugLabel: 'auto.editor.schedule.time'));

  FocusNode _textFocusOf(ScheduleField w) =>
      w.textFocusNode ??
      (_ownTextFocus ??= FocusNode(debugLabel: 'auto.editor.schedule.text'));

  FocusNode get _timeFocus => _timeFocusOf(widget);
  FocusNode get _customFocus => _textFocusOf(widget);

  @override
  void initState() {
    super.initState();
    _timeFocus.addListener(_tidyTime);
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final preset = _choice.preset;
        (preset == SchedulePreset.custom
                ? _customFocus
                : ScheduleChoice.hasTime(preset)
                ? _timeFocus
                : _chipFocus[preset]!)
            .requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(ScheduleField old) {
    super.didUpdateWidget(old);
    // Il fuoco dell'ora cambiato da chi usa il campo: «8» diventa «08:00»
    // anche col nuovo.
    final before = _timeFocusOf(old);
    if (before != _timeFocus) {
      before.removeListener(_tidyTime);
      _timeFocus.addListener(_tidyTime);
    }
    // Il testo cambia da fuori (un modello, una frase toccata, un'altra
    // scelta con la sua ora): i campi lo seguono. Mentre scrivi è già
    // uguale, e il cursore resta dov'è.
    if (ScheduleChoice.hasTime(_choice.preset) &&
        _time.text != _choice.timeText) {
      _time.text = _choice.timeText;
    }
    if (_custom.text != _choice.custom) _custom.text = _choice.custom;
  }

  @override
  void dispose() {
    _timeFocus.removeListener(_tidyTime);
    _time.dispose();
    _custom.dispose();
    // Solo i suoi: quelli passati da fuori li chiude chi li ha fatti.
    _ownTimeFocus?.dispose();
    _ownTextFocus?.dispose();
    for (final f in _chipFocus.values) {
      f.dispose();
    }
    super.dispose();
  }

  /// Uscendo dal campo ora, «8» diventa «08:00»: si vede che l'ha capita.
  void _tidyTime() {
    if (_timeFocus.hasFocus || !ScheduleChoice.hasTime(_choice.preset)) return;
    final time = parseClockTime(_time.text);
    if (time == null) return;
    final tidy = formatClockTime(time);
    if (tidy != _time.text) widget.onChanged(_choice.withTime(tidy));
  }

  void _pick(SchedulePreset preset) {
    if (preset == _choice.preset) return;
    widget.onChanged(_choice.withPreset(preset));
    // «Altro…» apre un campo da scrivere: il fuoco ci va, come quando si
    // apre una casella di testo.
    if (preset == SchedulePreset.custom) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _customFocus.requestFocus();
      });
    }
  }

  /// Una delle frasi accettate al posto di quella che non si capiva. Il
  /// chip toccato sparisce con l'errore: il fuoco torna al campo.
  void _usePhrase(String phrase) {
    widget.onChanged(_choice.withCustom(phrase));
    _customFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final preset = _choice.preset;
    final cron = _choice.cron;
    final next = cron == null
        ? null
        : nextFiresLine(
            cron,
            widget.now,
            lead: widget.nextLead,
            firstOnly: widget.firstNextOnly,
            l10n: context.l10n,
          );

    // Un gruppo suo, con l'ordine scritto: i chip, poi l'ora o il testo di
    // «Altro…», poi le frasi da toccare. Prima il Tab seguiva l'ordine in
    // cui i nodi nascevano, e l'ora, il testo e le frasi, che nascono dopo
    // i chip, finivano in fondo al dialogo, dopo il primario.
    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(requestFocusCallback: revealFocused),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          EditorChipTheme(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, p) in SchedulePreset.values.indexed)
                  FocusTraversalOrder(
                    order: NumericFocusOrder(i.toDouble()),
                    // Una scelta sola fra sei: per il lettore di schermo
                    // sono radio, uno spuntato, non pulsanti. ATK prendeva
                    // i ChoiceChip per pulsanti, e Orca non diceva mai quale
                    // «Quando» era scelto. Il fuoco è quello del chip, e si
                    // ridice quando cambia.
                    child: ListenableBuilder(
                      listenable: _chipFocus[p]!,
                      builder: (context, chip) => Semantics(
                        container: true,
                        inMutuallyExclusiveGroup: true,
                        checked: p == preset,
                        focusable: true,
                        focused: _chipFocus[p]!.hasFocus,
                        label: schedulePresetLabel(p, context.l10n),
                        onTap: () => _pick(p),
                        excludeSemantics: true,
                        child: chip,
                      ),
                      child: ChoiceChip(
                        key: ValueKey('auto.editor.schedule.${p.name}'),
                        focusNode: _chipFocus[p],
                        // Il glifo cresce con l'etichetta: il chip lo misura
                        // sull'altezza della riga, che cresce con lei.
                        avatar: Icon(
                          schedulePresetIcon(p),
                          size: 16,
                          applyTextScaling: true,
                        ),
                        iconTheme: scheduleChipGlyph(selected: p == preset),
                        // La spunta di Material si disegna sopra il glifo, in
                        // un cerchio scuro, e a 16 px i due segni diventano
                        // una macchia. La scelta la dicono il fondo corallo,
                        // il bordo e il glifo bianco — e al lettore di schermo
                        // il radio spuntato.
                        showCheckmark: false,
                        // Su Linux Material stringe i chip: la densità di
                        // base, e i 40 px li dà il margine di EditorChipTheme.
                        visualDensity: VisualDensity.standard,
                        chipAnimationStyle: widget.reduceMotion
                            ? kStillChips
                            : null,
                        label: Text(schedulePresetLabel(p, context.l10n)),
                        selected: p == preset,
                        onSelected: (_) => _pick(p),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (ScheduleChoice.hasTime(preset)) ...[
            const SizedBox(height: 12),
            _timeRow(next),
          ] else if (preset == SchedulePreset.custom) ...[
            const SizedBox(height: 12),
            ..._customRows(next),
          ] else ...[
            const SizedBox(height: 10),
            if (preset == SchedulePreset.manual)
              Text(
                context.l10n.schedManualLine,
                key: const ValueKey('auto.editor.schedule.manualLine'),
                style: _helper,
              )
            else if (next != null) ...[
              Text(
                next,
                key: const ValueKey('auto.editor.schedule.next'),
                semanticsLabel: _spokenNext(next),
                style: _times,
              ),
              const SizedBox(height: 2),
              _openOnly(),
            ],
          ],
        ],
      ),
    );
  }

  /// Il limite di ogni pianificazione, sotto le prossime partenze.
  Widget _openOnly() => Text(context.l10n.schedOpenOnly, style: _helper);

  /// «alle [20:00]» e, accanto, le prossime partenze col loro limite, o
  /// l'errore dell'ora: un blocco solo. Prima erano tre righe sciolte, il
  /// campo da solo sotto i chip e la frase delle date sotto ancora.
  Widget _timeRow(String? next) {
    final problem = _choice.problemIn(context.l10n);
    return Row(
      children: [
        // Il lettore di schermo sente l'etichetta del campo, non «alle».
        ExcludeSemantics(
          child: Text(
            context.l10n.schedAt,
            style: TextStyle(
              fontSize: 14,
              color: Colors.white.withValues(alpha: 0.75),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 88,
          child: FocusTraversalOrder(
            order: const NumericFocusOrder(10),
            child: MergeSemantics(
              // L'errore viaggia col campo, nella sua etichetta: chi ci
              // arriva col lettore di schermo lo sente lì, senza una regione
              // viva in più ([ScheduleErrorLine]).
              child: Semantics(
                label: _withError(
                  context.l10n.schedTimeOf(
                    schedulePresetLabel(_choice.preset, context.l10n),
                  ),
                  problem,
                  context.l10n,
                ),
                child: TextField(
                  key: const ValueKey('auto.editor.schedule.time'),
                  controller: _time,
                  focusNode: _timeFocus,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.datetime,
                  // Invio passa al campo dopo, come in un modulo: «done»
                  // toglieva il fuoco e lo lasciava da nessuna parte.
                  textInputAction: TextInputAction.next,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9:.]')),
                    LengthLimitingTextInputFormatter(5),
                  ],
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontFamily: 'monospace',
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: problem == null
                      ? automationFieldDecoration(hint: '08:00')
                      : _invalid(automationFieldDecoration(hint: '08:00')),
                  onChanged: (v) => widget.onChanged(_choice.withTime(v)),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: problem != null
              ? ScheduleErrorLine(
                  problem,
                  textKey: const ValueKey('auto.editor.schedule.timeError'),
                )
              : next != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      next,
                      key: const ValueKey('auto.editor.schedule.next'),
                      semanticsLabel: _spokenNext(next),
                      style: _times,
                    ),
                    const SizedBox(height: 2),
                    _openOnly(),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  List<Widget> _customRows(String? next) {
    final text = _choice.custom.trim();
    final cron = _resolve(text);
    final never = cron != null && isImpossibleCron(cron);
    final String? error = text.isEmpty
        ? null
        : cron == null
        ? context.l10n.schedNotUnderstood(text)
        : never
        ? context.l10n.schedNever(text)
        : null;
    final meaning = _choice.meaningIn(context.l10n);
    final decoration = automationFieldDecoration(hint: context.l10n.schedHint);

    return [
      FocusTraversalOrder(
        order: const NumericFocusOrder(20),
        child: MergeSemantics(
          // L'errore viaggia col campo, come per l'ora.
          child: Semantics(
            label: _withError(
              context.l10n.schedFieldLabel,
              error,
              context.l10n,
            ),
            child: TextField(
              key: const ValueKey('auto.editor.schedule.text'),
              controller: _custom,
              focusNode: _customFocus,
              textInputAction: TextInputAction.next,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: error == null ? decoration : _invalid(decoration),
              onChanged: (v) => widget.onChanged(_choice.withCustom(v)),
            ),
          ),
        ),
      ),
      if (error != null) ...[
        const SizedBox(height: 8),
        ScheduleErrorLine(
          error,
          textKey: const ValueKey('auto.editor.schedule.customError'),
        ),
        const SizedBox(height: 10),
        // Le frasi che il parser capisce, da toccare: correggere vuol dire
        // vedere com'è fatta una che funziona, non indovinare.
        EditorChipTheme(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(context.l10n.schedTryWith, style: _helper),
              for (final (i, phrase) in kSchedulePhrases.indexed)
                FocusTraversalOrder(
                  order: NumericFocusOrder(30.0 + i),
                  child: ActionChip(
                    key: ValueKey('auto.editor.schedule.phrase.$i'),
                    visualDensity: VisualDensity.standard,
                    chipAnimationStyle: widget.reduceMotion
                        ? kStillChips
                        : null,
                    label: Text(phrase),
                    onPressed: () => _usePhrase(phrase),
                  ),
                ),
            ],
          ),
        ),
      ] else if (meaning != null) ...[
        const SizedBox(height: 8),
        // Capita: il segno verde dell'esito buono sul glifo, come il
        // triangolo rosso sull'errore; le parole restano bianche.
        // describeCron riporta il cron com'è quando non sa dirlo in parole:
        // allora la riga lo dice, e lascia parlare le date qui sotto
        // ([ScheduleChoice.meaning]).
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                AppIcons.check,
                size: 14,
                color: HudTheme.ok,
                applyTextScaling: true,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                meaning,
                key: const ValueKey('auto.editor.schedule.meaning'),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: Colors.white.withValues(alpha: 0.75),
                ),
              ),
            ),
          ],
        ),
      ],
      if (next != null) ...[
        const SizedBox(height: 4),
        Text(
          next,
          key: const ValueKey('auto.editor.schedule.next'),
          semanticsLabel: _spokenNext(next),
          style: _times,
        ),
        const SizedBox(height: 2),
        _openOnly(),
      ],
    ];
  }
}
