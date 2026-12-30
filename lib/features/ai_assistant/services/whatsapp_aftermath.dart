import 'whatsapp_tool.dart';

/// How the WhatsApp messages of a finished job ended, in the app's own
/// words: a model that says «inviato» when nothing left used to be the only
/// account there was (seen on 2026-12-30). Pure Dart.
///
/// [line]: one row per message, null when there was none. [failure]: why the
/// job did not do what the person ordered, null when it did, or when it only
/// waits for their yes or had their no.
({String? line, String? failure}) whatsappAftermath(
  List<WhatsappDelivery> ledger, {
  required bool ordered,
}) {
  // A chat found on the second try is not a failure: only what is left
  // without an end counts.
  final settled = [
    for (final d in ledger)
      if (d.outcome != WhatsappOutcome.failed) d,
  ];
  final failed = ledger.lastOrNull?.outcome == WhatsappOutcome.failed
      ? ledger.last
      : null;
  final rows = [
    for (final d in settled) whatsappLine(d),
    if (failed != null) whatsappLine(failed),
  ];
  return (
    line: rows.isEmpty ? null : rows.join('\n'),
    failure: failed != null
        ? whatsappLine(failed)
        : ordered && settled.isEmpty
        ? 'Il lavoro è finito senza mandare il messaggio WhatsApp che avevi '
              'chiesto.'
        : null,
  );
}

/// One message and how it ended.
String whatsappLine(WhatsappDelivery d) {
  final to = d.chat.isEmpty ? '' : ' a ${d.chat}';
  final flat = d.text.replaceAll(RegExp(r'\s+'), ' ');
  final text = flat.isEmpty
      ? ''
      : ' «${flat.length > 200 ? '${flat.substring(0, 199)}…' : flat}»';
  return switch (d.outcome) {
    WhatsappOutcome.sent => 'WhatsApp: inviato$to$text',
    WhatsappOutcome.scheduled => 'WhatsApp: parte il ${d.why}$to$text',
    WhatsappOutcome.waiting => 'WhatsApp: aspetta il tuo sì, messaggio$to$text',
    WhatsappOutcome.refused =>
      'WhatsApp: non inviato$to, '
          '${d.why ?? 'hai detto di no'}$text',
    WhatsappOutcome.failed => 'WhatsApp: non inviato$to. ${d.why}$text',
  };
}
