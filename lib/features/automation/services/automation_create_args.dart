import 'automation_draft.dart';
import 'cron_schedule.dart';
import 'schedule_parser.dart';

/// Quello che una rotta o un chip della chat porta all'editor di una nuova
/// automazione: cosa deve fare, come si chiama, quando parte.
///
/// Arriva da fuori (gli argomenti di `/automation/create`, i parametri di
/// un'azione suggerita dalla chat), quindi si accetta qualunque forma e si
/// tiene solo quello che regge: un testo vero, non vuoto e di lunghezza
/// ragionevole; un cron che lo scheduler capisce e che scatta davvero. Il
/// resto si scarta in silenzio: l'editor si apre comunque, vuoto dove non
/// era arrivato niente di buono, e mostra tutto prima di creare.
///
/// Prima portava solo il cron: la chat capiva «ogni mattina alle 8» ma
/// l'istruzione e il nome restavano indietro.
class AutomationCreateArgs {
  /// Cosa deve fare: la chiave `prompt`, come nel motore e nei parametri
  /// della chat (accettata anche come `instruction`).
  final String? instruction;

  /// Il nome proposto, su una riga.
  final String? name;

  /// Un'espressione cron valida che scatta davvero.
  final String? cron;

  const AutomationCreateArgs({this.instruction, this.name, this.cron});

  /// Niente da precompilare.
  static const none = AutomationCreateArgs();

  /// Un'istruzione più lunga di così non è un'istruzione arrivata da una
  /// frase della chat: è un incidente, e non si incolla nell'editor.
  static const maxInstructionLength = 8000;

  /// Oltre, un nome non sta in una riga della lista.
  static const maxNameLength = 80;

  factory AutomationCreateArgs.from(Object? routeArguments) {
    if (routeArguments is AutomationCreateArgs) return routeArguments;
    if (routeArguments is! Map) return none;

    final instruction =
        _text(routeArguments['prompt'], maxInstructionLength) ??
        _text(routeArguments['instruction'], maxInstructionLength);
    // Un nome è una riga: gli a capo diventano spazi prima di misurarlo.
    final rawName = routeArguments['name'];
    final name = rawName is String
        ? _text(rawName.replaceAll(RegExp(r'\s+'), ' '), maxNameLength)
        : null;
    final cron = switch (routeArguments['cron']) {
      final String c
          when ScheduleParser.isValidCron(c.trim()) &&
              !isImpossibleCron(c.trim()) =>
        c.trim(),
      _ => null,
    };
    return AutomationCreateArgs(
      instruction: instruction,
      name: name,
      cron: cron,
    );
  }

  bool get isEmpty => instruction == null && name == null && cron == null;

  /// Il modulo dell'editor riempito con quello che è arrivato; i campi che
  /// mancano restano vuoti, e il nome lo propone l'istruzione.
  AutomationDraft get draft => AutomationDraft(
    instruction: instruction ?? '',
    name: name ?? '',
    schedule: cron ?? '',
  );

  @override
  bool operator ==(Object other) =>
      other is AutomationCreateArgs &&
      other.instruction == instruction &&
      other.name == name &&
      other.cron == cron;

  @override
  int get hashCode => Object.hash(instruction, name, cron);
}

/// [value] se è un testo non vuoto (tolti gli spazi ai lati) entro [max]
/// caratteri; null altrimenti.
String? _text(Object? value, int max) {
  if (value is! String) return null;
  final text = value.trim();
  if (text.isEmpty || text.length > max) return null;
  return text;
}
