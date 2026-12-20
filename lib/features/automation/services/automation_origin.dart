import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../models/automation.dart';

// Da dove viene un'automazione: una regola sola per la riga della lista, la
// domanda prima della prima partenza e chi la crea dal telefono
// (`phoneCreatedAutomation`, in devices/phone_api). Dart puro: niente da
// leggere, niente da scrivere.

/// Il segno, fra i tag, delle attività che un telefono ha creato.
const _phoneTag = 'phone:';

/// Il tag di un'attività creata dal telefono [deviceId]. La descrizione la
/// persona la riscrive; il tag no, e una modifica sul PC lo tiene: chi
/// accende l'attività può sempre sapere da dove viene.
String phoneOriginTag(String deviceId) => '$_phoneTag$deviceId';

/// L'id del telefono che ha creato [a], o null se non viene da un telefono.
/// Un tag `phone:` senza id viene da un telefono che non si sa (vuoto): da
/// un telefono lo stesso.
String? phoneOriginOf(Automation a) {
  for (final tag in a.tags) {
    if (tag.startsWith(_phoneTag)) return tag.substring(_phoneTag.length);
  }
  return null;
}

/// Dove la conferma del PC resta scritta, nella configurazione
/// dell'attività: l'ora (UTC, ISO 8601) in cui chi era davanti al PC ha
/// detto di sì, con l'istruzione intera sotto gli occhi. Resta col record:
/// sopravvive a un riavvio, e se ne va con l'attività.
///
/// Non la porta con sé nessuna bozza (il telefono manda solo nome,
/// istruzione e pianificazione), né chi crea un'attività: la scrive solo la
/// conferma del PC.
const phoneConfirmedKey = 'phoneConfirmedAt';

/// Il PC ha confermato [a]: c'è l'ora scritta della conferma. Un valore che
/// non è un'ora (vero, un numero, una parola, vuoto) non vale.
bool phoneConfirmed(Automation a) {
  final at = a.config[phoneConfirmedKey];
  return at is String && DateTime.tryParse(at.trim()) != null;
}

/// [a] viene da un telefono e il PC non l'ha ancora confermata: non si
/// accende e non parte, né da sola né con «Esegui ora», finché chi è
/// davanti al PC non dice di sì. Anche quelle col tag create prima di questa
/// regola, che una conferma non ce l'hanno, e quelle di prima del tag che
/// [withLegacyPhoneOrigin] riconosce dall'id.
bool awaitsPhoneConfirmation(Automation a) =>
    phoneOriginOf(a) != null && !phoneConfirmed(a);

/// [a] creata dal telefono [deviceId]: col suo tag, uno solo. Un altro tag
/// del telefono che [a] portasse se ne va: da dove viene lo dice il PC, non
/// chi l'ha scritta.
Automation withPhoneOrigin(Automation a, String deviceId) => a.copyWith(
  tags: [
    for (final tag in a.tags)
      if (!tag.startsWith(_phoneTag)) tag,
    phoneOriginTag(deviceId),
  ],
);

/// [a] senza la conferma del PC: chi crea un'attività non la porta con sé.
Automation withoutPhoneConfirmation(Automation a) {
  if (!a.config.containsKey(phoneConfirmedKey)) return a;
  return a.copyWith(config: {...a.config}..remove(phoneConfirmedKey));
}

/// [a] con quello che un modulo non decide, preso da [source], la stessa
/// attività com'era: la conferma del PC (c'è se c'era, manca se mancava) e
/// il telefono da cui viene. Così salvare un modulo non conferma niente, un
/// modulo aperto prima della conferma non la toglie, e da dove viene resta.
Automation withPhoneFieldsOf(Automation a, Automation source) {
  final config = {...a.config}..remove(phoneConfirmedKey);
  if (source.config.containsKey(phoneConfirmedKey)) {
    config[phoneConfirmedKey] = source.config[phoneConfirmedKey];
  }
  return a.copyWith(
    config: config,
    tags: [
      for (final tag in a.tags)
        if (!tag.startsWith(_phoneTag)) tag,
      for (final tag in source.tags)
        if (tag.startsWith(_phoneTag)) tag,
    ],
  );
}

/// Perché una strada che non chiede non l'ha accesa né fatta partire, dopo
/// i due punti: «Non sono riuscito a riattivarla: …», «… non è partita: …».
const kPhoneUnconfirmedReason =
    'l\'ha creata un telefono, e va prima confermata';

/// Quanto del nome di un telefono si mostra.
const _maxPhoneName = 40;

/// I caratteri di controllo e quelli che girano il testo (le direzioni del
/// Unicode): il nome lo sceglie il telefono quando si collega, e uno di
/// questi farebbe leggere sul PC un'altra cosa da quella che c'è.
final _unprintable = RegExp(
  r'[\u0000-\u001f\u007f-\u009f\u{200e}\u{200f}\u{202a}-\u{202e}'
  r'\u{2066}-\u{2069}]',
  unicode: true,
);

/// Il nome di un telefono come lo mostra il PC: su una riga, senza i
/// caratteri che non si vedono o girano il testo, tagliato a 40 lettere con
/// «…». Vuoto se non resta niente.
String phoneNameShown(String raw) {
  final name = raw
      .replaceAll(_unprintable, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (name.runes.length <= _maxPhoneName) return name;
  return '${String.fromCharCodes(name.runes.take(_maxPhoneName))}…';
}

// ─── I caratteri che non si vedono ─────────────────────────────────────
//
// Chi è davanti al PC conferma un'attività del telefono leggendone il nome e
// l'istruzione: quello che legge dev'essere quello che l'agente riceve. Un
// carattere che non si disegna (larghezza zero, i tag Unicode, i selettori
// di variante) porterebbe all'agente un testo in più che nessuno ha visto;
// uno che gira il testo (le direzioni del Unicode) farebbe leggere un'altra
// cosa da quella scritta.

/// I caratteri che non si vedono mai: i controlli (salvo l'a capo e la
/// tabulazione), le direzioni, quelli a larghezza zero, i riempitivi, i tag
/// e i selettori di variante (quelli delle emoji, `U+FE0E` e `U+FE0F`, a
/// parte: [_hiddenAt]), i surrogati spaiati.
bool _alwaysHidden(int c) =>
    (c < 0x20 && c != 0x09 && c != 0x0a) ||
    (c >= 0x7f && c <= 0x9f) ||
    c == 0xad ||
    c == 0x34f ||
    c == 0x61c ||
    c == 0x115f ||
    c == 0x1160 ||
    c == 0x17b4 ||
    c == 0x17b5 ||
    (c >= 0x180b && c <= 0x180f) ||
    c == 0x200b ||
    c == 0x200c ||
    c == 0x200e ||
    c == 0x200f ||
    (c >= 0x202a && c <= 0x202e) ||
    (c >= 0x2060 && c <= 0x206f) ||
    c == 0x3164 ||
    (c >= 0xd800 && c <= 0xdfff) ||
    (c >= 0xfe00 && c <= 0xfe0d) ||
    c == 0xfeff ||
    c == 0xffa0 ||
    (c >= 0xfff0 && c <= 0xfffb) ||
    (c >= 0x1bca0 && c <= 0x1bca3) ||
    (c >= 0x1d173 && c <= 0x1d17a) ||
    (c >= 0xe0000 && c <= 0xe0fff);

const _joiner = 0x200d;

bool _isSelector(int c) => c == 0xfe0e || c == 0xfe0f;

/// Un carattere che si disegna da sé: né nascosto, né un pezzo d'emoji
/// ([_joiner], [_isSelector]), né uno spazio.
bool _isBase(int c) =>
    !_alwaysHidden(c) &&
    !_isSelector(c) &&
    c != _joiner &&
    String.fromCharCode(c).trim().isNotEmpty;

/// Se il carattere [i] di [runes] non si vede. Il selettore d'emoji e il
/// congiuntore (`U+200D`) si vedono dove fanno un'emoji: il selettore subito
/// dopo un carattere che si disegna, uno solo («❤️»); il congiuntore fra due
/// pezzi d'emoji («👨‍💻», «❤️‍🔥»). Altrove portano solo testo nascosto.
bool _hiddenAt(List<int> runes, int i) {
  final c = runes[i];
  if (_alwaysHidden(c)) return true;
  if (_isSelector(c)) return i == 0 || !_isBase(runes[i - 1]);
  if (c != _joiner) return false;
  final after = i + 1 < runes.length && _isBase(runes[i + 1]);
  if (!after || i == 0) return true;
  final before = runes[i - 1];
  return !(_isBase(before) ||
      (_isSelector(before) && !_hiddenAt(runes, i - 1)));
}

/// [text] ha caratteri che non si vedono, o che girano il testo: così non
/// lo si conferma, e dal telefono non lo si crea.
bool hidesCharacters(String text) {
  final runes = text.runes.toList();
  for (var i = 0; i < runes.length; i++) {
    if (_hiddenAt(runes, i)) return true;
  }
  return false;
}

/// [text] col codice di ogni carattere che non si vede al suo posto
/// («⟨U+202E⟩»): la domanda del PC mostra quello che c'è davvero. Il resto
/// resta com'è.
String shownWithCodes(String text) {
  final runes = text.runes.toList();
  final out = StringBuffer();
  for (var i = 0; i < runes.length; i++) {
    if (_hiddenAt(runes, i)) {
      final code = runes[i].toRadixString(16).toUpperCase().padLeft(4, '0');
      out.write('⟨U+$code⟩');
    } else {
      out.writeCharCode(runes[i]);
    }
  }
  return out.toString();
}

/// Da dove viene un'attività del telefono, a parole: col nome di adesso del
/// telefono ([phoneName], già passato da [phoneNameShown]), o senza quando
/// quel telefono non è più collegato. [known] falso: quale telefono non si
/// sa (il tag `phone:` senza id, [withLegacyPhoneOrigin]), e nemmeno se è
/// ancora collegato.
String phoneOriginWords(
  String? phoneName, {
  bool known = true,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  return !known
      ? t.phoneOriginUnknown
      : phoneName == null || phoneName.isEmpty
      ? t.phoneOriginGone
      : t.phoneOriginNamed(phoneName);
}

/// L'id che `newPhoneAutomationId` (devices/phone_api) dava alle attività
/// del telefono quando non avevano ancora il tag: i microsecondi (16 cifre),
/// un trattino, sei cifre esadecimali minuscole. Nessun'altra strada ne dà
/// di così: il modulo, la chat e i suggerimenti usano i millisecondi (13
/// cifre), i modelli `auto_` e `tmpl_`.
final _phoneIdBeforeTag = RegExp(r'^\d{16}-[0-9a-f]{6}$');

/// [a] col segno del telefono, quando un telefono l'ha creata prima che il
/// PC lo scrivesse: dal 2026-11-16 (780d3bf9) al 2026-11-22 (1c50df1d)
/// `automations.create` la salvava senza tag, ma con l'id che solo il
/// telefono dava. Quale telefono non si sa: il tag è `phone:` senza id
/// («Creata da un telefono»), e da lì aspetta la conferma del PC come le
/// altre. Il caricamento la scrive anche su disco. Ogni altra resta com'è
/// (la stessa istanza).
///
/// Le prime, dei circa ottanta minuti fra f2352d07 e 780d3bf9 (2026-11-15),
/// avevano l'id in millisecondi come le attività del PC: non si
/// distinguono, e restano senza segno.
Automation withLegacyPhoneOrigin(Automation a) =>
    phoneOriginOf(a) == null && _phoneIdBeforeTag.hasMatch(a.id)
    ? withPhoneOrigin(a, '')
    : a;
