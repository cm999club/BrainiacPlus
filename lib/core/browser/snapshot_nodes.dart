import 'dart:typed_data';

import 'browser_backend.dart';

/// Le letture di una pagina dei due motori del browser (spec 2026-11-21
/// lettura compatta, §7.1) come nodi piatti: Playwright (`browser_snapshot`,
/// righe YAML `- ruolo "nome" [ref=…]`) e Chrome DevTools (`take_snapshot`,
/// righe `uid=… ruolo "nome" chiave="valore"`). Dart puro.
///
/// Un solo parser per due lettori: la mappa degli elementi dello strumento
/// (`parseSnapshotElements`) e le righe compatte (`compactPage`). Così un ref
/// mostrato al modello è sempre un ref che il clic ritrova.
///
/// Ruolo e «dentro un modulo» seguono le regole che `parseSnapshotElements`
/// usava prima di questo file; l'etichetta di un elemento la dà
/// `elementLabel` (`compact_page.dart`), uguale per lettura e card. In più, dalla revisione
/// finale: le righe che Playwright mette fra apici (nomi con `: ` o ` #`)
/// sono nodi, e il ref di Playwright viene dagli attributi, non dal nome.
class SnapshotNode {
  /// Gli spazi in testa alla riga: dice chi sta dentro chi.
  final int indent;

  /// `link`, `button`, `heading`, `main`… e `text` per un nodo di solo testo.
  final String role;

  /// Il riferimento con cui il motore ritrova l'elemento (`e12`, `f3e21`,
  /// `1_13`); null se la riga non ne ha.
  final String? ref;

  /// Il nome accessibile, cioè il `"…"` dopo il ruolo. Playwright lo scrive
  /// in JSON (le sue barre si tolgono); Chrome DevTools così com'è, anche con
  /// virgolette dentro e su più righe.
  final String name;

  /// Playwright: il testo dopo i due punti in fondo alla riga (il valore di
  /// un campo, il testo di un paragrafo). Chrome DevTools: vuoto.
  final String inline;

  /// Playwright `[chiave]` / `[chiave=valore]`; Chrome DevTools `chiave` /
  /// `chiave="valore"`. Un attributo senza valore vale `''`.
  final Map<String, String> attrs;

  /// Vero se un antenato ha ruolo `form`.
  final bool inForm;

  /// Il riquadro (iframe) che contiene il nodo: null nella pagina; `''` dentro
  /// un riquadro di cui non si sa l'indirizzo (Playwright non lo scrive);
  /// altrimenti il suo host, come lo dà [urlHost]. I controlli di una
  /// pubblicità non devono sembrare della pagina (quarta revisione).
  final String? frame;

  const SnapshotNode({
    required this.indent,
    required this.role,
    this.ref,
    this.name = '',
    this.inline = '',
    this.attrs = const {},
    this.inForm = false,
    this.frame,
    this.password = false,
    this.passwordUnknown = false,
  });

  /// Un campo password ([markPasswords]): il valore non c'è più, e lo
  /// strumento non ci scrive.
  final bool password;

  /// Un campo di testo senza verdetto del controllo delle password (scaduto,
  /// fallito): il valore si copre come una password, e una scrittura lo
  /// verifica sul campo (quinta revisione).
  final bool passwordUnknown;

  /// Lo stesso nodo coi valori coperti del suo documento ([hidden]) coperti
  /// nel nome, nel testo e nel valore; con [hidden] null (troppi valori),
  /// tutto il testo.
  SnapshotNode _scrubbed(_ValueMatcher? hidden) {
    String scrub(String s) =>
        hidden == null ? (s.isEmpty ? s : '•••') : hidden.scrub(s);
    final value = attrs['value'];
    final scrubbedValue = value == null ? null : scrub(value);
    final name2 = scrub(name);
    final inline2 = scrub(inline);
    if (name2 == name && inline2 == inline && scrubbedValue == value) {
      return this;
    }
    return SnapshotNode(
      indent: indent,
      role: role,
      ref: ref,
      name: name2,
      inline: inline2,
      attrs: scrubbedValue == null ? attrs : {...attrs, 'value': scrubbedValue},
      inForm: inForm,
      frame: frame,
      password: password,
      passwordUnknown: passwordUnknown,
    );
  }

  /// Lo stesso nodo con l'attributo [key] = [value] in più.
  SnapshotNode _withAttr(String key, String value) => SnapshotNode(
    indent: indent,
    role: role,
    ref: ref,
    name: name,
    inline: inline,
    attrs: {...attrs, key: value},
    inForm: inForm,
    frame: frame,
    password: password,
    passwordUnknown: passwordUnknown,
  );

  /// Lo stesso nodo senza valore: `value` e il testo dopo i due punti
  /// diventano `••••`, il nome resta solo se [keepName].
  SnapshotNode _withoutValue({
    required bool password,
    required bool keepName,
    bool unknown = false,
  }) => SnapshotNode(
    indent: indent,
    role: role,
    ref: ref,
    name: keepName || name.isEmpty ? name : _hidden,
    inline: inline.isEmpty ? '' : _hidden,
    attrs: {
      for (final e in attrs.entries)
        e.key: e.key == 'value' && e.value.isNotEmpty ? _hidden : e.value,
    },
    inForm: inForm,
    frame: frame,
    password: password,
    passwordUnknown: unknown,
  );
}

/// Il valore di una password nella lettura: lunghezza fissa.
const _hidden = '••••';

/// Il valore che Chrome mostra già coperto.
final _bulletsOnly = RegExp(r'^[•●]+$');

/// Un nome da campo password, in qualche lingua: basta anche a campo vuoto.
/// Anche carta e codici usa e getta, con le etichette più comuni (ottava
/// revisione: «Numero di carta», «N. carta», «CVC2», «Codice di verifica»,
/// «Codice ricevuto via SMS» restavano in chiaro).
final _passwordName = RegExp(
  r"\b(password|passwort|passcode|passphrase|contraseña|senha|wachtwoord|"
  // Il PIN è in [_pinName], i codici TAN delle banche in [_tanName].
  r"otp|totp|cvv2?|cvc2?|cvn2?|csc|cid|2fa|mfa)\b|parola d.ordine|"
  r"mot de passe|hasło|codice segreto|codice di sicurezza|codice di verifica|"
  r"codice di accesso|access code|security code|verification code|card code|"
  // Decimo giro: altri codici di banca e app.
  r"codice di conferma|codice dispositivo|codice ricevuto|\bo.?key\b|"
  r"\btoken\b|"
  r"one.time (code|password)|carta di credito|credit card|"
  // Nono giro: una carta fedeltà o d'identità non è un dato di pagamento.
  r"(numero (di |della )?|\bnr?\.? ?°? ?)carta\b(?! (fedeltà|d.identità|"
  r"identità))|card number|kartennummer|n[úu]mero de (la )?tarjeta|"
  r"codice\b[^.,;:]{0,30}\bsms\b|sms code",
  caseSensitive: false,
  unicode: true,
);

/// Se il nome [name] di un campo è da segreto ([_passwordName]). Su un nome
/// lunghissimo la regola guarda l'inizio e la fine, 256 caratteri ciascuno:
/// la pagina sceglie il nome, e le RegExp di Dart tornano indietro
/// (DEV B+ dopo il tredicesimo giro).
bool secretByName(String name) {
  // Ogni regola vuole una lettera: un nome senza (emoji, pallini, segni) non
  // le prova. Le RegExp Unicode costavano 0,6 µs per unità, e 28.000 campi
  // col nome di 256 emoji fermavano la lettura 9,6 s (DEV B+, r18,
  // R18-MASK-NAME-RULES-FREEZE).
  if (!hasWordChar(name)) return false;
  // La İ turca maiuscola non si abbassa in «i»: ŞİFRE passava (MCU-4).
  final w = _wordWindow(name).replaceAll('İ', 'i');
  return _passwordName.hasMatch(w) ||
      _passwordWord.hasMatch(w) ||
      (_pinName.hasMatch(_camelSplit(w)) && !_pinNotSecret.hasMatch(w)) ||
      // Solo il TAN da solo può essere un tasso: con un prefisso è sempre un
      // codice (DEV B+, r17, R17-TAN-RATE-PREFIXED).
      _tanName.hasMatch(w) ||
      (_bareTan.hasMatch(w) && !_tanRate.hasMatch(w)) ||
      (_hesloName.hasMatch(w) && !_searchContext.hasMatch(w));
}

/// [name] con uno spazio dove il camelCase cambia parola: «ChipPIN» è
/// «Chip PIN», «Pushpin» resta una parola (DEV B+, r18, R18-MASK-SMSPIN).
String _camelSplit(String name) =>
    name.replaceAllMapped(_camelBoundary, (m) => '${m[1]} ${m[2]}');

final _camelBoundary = RegExp('([a-z0-9])([A-Z])');

/// Il PIN, anche attaccato a un prefisso (mPIN, cardPIN, userPIN, tPIN,
/// upiPIN, smsPIN), gli stessi delle chiavi ([kPinPrefixes]).
final _pinName = RegExp(
  '\\b(?:${kPinPrefixes.join('|')})?[- ]?pin\\b',
  caseSensitive: false,
);

/// Un «pin» che non è un codice: la puntina di una mappa («Drop a pin») e
/// il «PIN code» qualificato da un indirizzo, cioè il CAP indiano (DEV B+,
/// r16, MV3-4: il campo rifiutava la scrittura, e il CAP spariva dal testo).
/// Un «PIN Code» da solo resta coperto: può essere il PIN della carta. Le
/// parole da indirizzo contano solo attaccate al «PIN code», prima («Delivery
/// PIN code», «Shipping address PIN code») o dopo un «of» («PIN code of the
/// delivery address»): da sole facevano passare in chiaro «Inserisci il PIN
/// dell'area riservata» e «Delivery PIN» (diciassettesimo giro, importante
/// 2), e in un punto qualsiasi «Enter the PIN code we sent to your email
/// address» (diciottesimo giro, minore 3). Un indirizzo email non è mai un
/// indirizzo di consegna. «Area» solo dopo un «of»: accanto liberava
/// «Reserved area PIN code» (diciannovesimo giro, importante 3), e un «Area
/// PIN code» indiano resta coperto, dalla parte sicura.
final _pinNotSecret = RegExp(
  r'\b(drop(ped)?|place|move)\s+(a\s+|the\s+)?pin\b|'
  r'\bpin\s+(on\s+(the\s+)?map|location|point)\b|'
  // Anche in italiano e in tedesco, e con «/» o «-» in mezzo: «CAP / PIN
  // Code», «PLZ / PIN-Code» (DEV B+, r18, R18-MASK-PINCODE-POSTAL).
  r'\b(postal|zip|delivery|shipping|city|district|locality|state|cap|'
  r'plz|post\s*code|postal\s*code|codice\s+postale|indirizzo|citt[aà]|'
  r'(?<!e-?mail\s)address)\s*[/|,:-]?\s*pin[\s-]*code\b|'
  r'\bpin[\s-]*code\s+of\s+(the\s+|your\s+)?'
  r'((delivery|shipping|postal|billing|home)\s+)?'
  r'(address|area|city|district|locality)\b',
  caseSensitive: false,
);

/// «Heslo» in ceco e slovacco è la password, ma anche il termine cercato e
/// il motto: con una parola da ricerca accanto non è un segreto (DEV B+ su
/// 5f0a9218, MCU-8: «Hledané heslo» rifiutava la scrittura e copriva il
/// termine in tutta la lettura).
final _hesloName = RegExp(
  r'(?<![\p{L}\p{N}])hesl(o|a|em|e|u)(?![\p{L}\p{N}])',
  caseSensitive: false,
  unicode: true,
);
final _searchContext = RegExp(
  r'hled|vyhled|(?<![\p{L}])dne(?![\p{L}])|motto|slogan|klíčov|klicov|'
  r'výraz|vyraz',
  caseSensitive: false,
  unicode: true,
);

/// Inizio e fine di un nome oltre i 512 caratteri, 256 ciascuno, senza la
/// parola tagliata a metà sull'orlo: unite da uno spazio, «Pakis|tan» dava un
/// «tan» che il nome non ha, e un campo normale diventava segreto (DEV B+ su
/// 641da6f4).
String _wordWindow(String name) {
  if (name.length <= 512) return name;
  var head = name.substring(0, 256);
  if (_wordAt(name, 256)) head = head.replaceFirst(_trailingWord, '');
  var tail = name.substring(name.length - 256);
  if (_wordAt(name, name.length - 257)) {
    tail = tail.replaceFirst(_leadingWord, '');
  }
  return '$head $tail';
}

final _trailingWord = RegExp(r'[\p{L}\p{N}]+$', unicode: true);
final _leadingWord = RegExp(r'^[\p{L}\p{N}]+', unicode: true);

/// I codici TAN delle banche (tredicesimo giro: mTAN, SMS-TAN; DEV B+, F2:
/// pushTAN, chipTAN, photoTAN, iTAN).
final _tanName = RegExp(
  r'\b(?:m|sms|push|chip|photo|app|i)[- ]?tan\b',
  caseSensitive: false,
);

/// Il TAN senza prefisso conta solo maiuscolo: in spagnolo «tan» è
/// «quanto» («¿Qué tan satisfecho está?»), e le domande di un questionario
/// rifiutavano la scrittura (DEV B+, r16, MV3-4).
final _bareTan = RegExp(r'\bTAN\b');

/// In italiano e in portoghese TAN è anche il tasso annuo nominale: con un
/// `%` o una parola da tasso nel nome, il campo è un tasso, non un codice
/// (DEV B+, F6: «TAN (%)» di un simulatore di mutuo era segreto, e la
/// scrittura rifiutata).
final _tanRate = RegExp(kTanRatePattern, caseSensitive: false);

/// Un TAN che è un tasso: il `%` o la parola del tasso attaccati al TAN,
/// dopo («TAN (%)», «TAN fisso», «TAN (taxa anual nominal)») o prima, a
/// due parole al più («Tasso TAN», «Tasso annuo nominale (TAN)»), o un `%`
/// che è un'unità dopo al più tre parole («TAN (in %)», «TAN applicato
/// (%)», «TAN: %»; DEV B+, r18, R18-MASK-TAN-RATE-ADJACENT). Un `%` dopo
/// un numero o lontano, o un «Rate» altrove nell'etichetta, non bastano:
/// «TAN eingeben, um die Rate zu bestätigen» e «TAN (100% sicher)» sono
/// codici (diciassettesimo giro, importante 2). Le parole del tasso sono
/// intere: «TAN (Ratenkauf)» e «TAN rateale» sono codici (DEV B+, r18,
/// R18-MASK-TAN-RATEN). Anche per la regola nella pagina (MV3-3).
const kTanRatePattern =
    r'\bTAN\b\s*(\(\s*)?(%|(fiss[oa]|variabile|annu[oa]|annuale|nominale|'
    r'annual|fixed|variable|fix[oa]|fixe|taxa|taux|tasso|rate)\b)|'
    r'\bTAN\b\s*[:\u2013\u2014-]?\s*[(\[]?\s*([^\s\d%()\[\]]+\s+){0,3}'
    r'[(\[]?\s*%|'
    r'\b(tass[oi]|taxa|taux|interess[ei]|interest|annu[oa]l?|nominale?|'
    r'nominal)\s+(\S+\s+){0,2}\(?TAN\b';

/// Il tasso nel testo delle etichette di un campo `tan` che non nominano il
/// TAN, per la regola nella pagina: le parole che dicono solo un tasso
/// («Tasso annuo», MV3-3; «Annual rate») o un `%` che è un'unità («Rate
/// (%)», «Annuo (%)», «Interesse [%]», «Tasso in %»; DEV B+, r18,
/// R18-MASK-TAN-RATE-ADJACENT). Non «rate», «fisso», «fixed», «variabile»,
/// «variable» né un `%` qualunque: «Freigabecode für die Rate», «Code to
/// confirm your fixed instalment» e «commissione 0%» sono codici, e il
/// testo di un'etichetta che contiene il campo porta anche quello attorno
/// (diciannovesimo giro, importante 1).
const kRateWordsPattern =
    r'\b(tass[oi]|taxa|taux|interess[ei]|interest|nominale?|nominal|taeg|'
    r'apr|annu[oa]l?|annuale)\b|[(\[]\s*%\s*[)\]]|\bin\s*%';

/// Un'etichetta, un segnaposto o un titolo che è solo un `%`, o solo un
/// tasso d'esempio («es. 3,5 %», «e.g. 2.9%»; DEV B+, r18): uno per uno,
/// mai il testo di tutte le etichette insieme.
const kRateAlonePattern =
    r'^\s*(?:(?:es|ex|eg|e\.?\s?g|z\.?\s?b|p\.?\s?es)\.?\s*:?\s*)?'
    r'(?:\d{1,2}(?:[.,]\d{1,3})?\s*)?%\s*$';

/// I prefissi che si attaccano al TAN senza separatore: i codici TAN delle
/// banche (mTAN, smsTAN, pushTAN, chipTAN, photoTAN, appTAN, iTAN).
const kTanPrefixes = ['m', 'sms', 'push', 'chip', 'photo', 'app', 'i'];

/// I prefissi che si attaccano al PIN: carte, app e pagamenti (mPIN, tPIN,
/// iPIN, cardPIN, userPIN, atmPIN, upiPIN, txnPIN, transactionPIN,
/// securityPIN, App-PIN, smsPIN, photoPIN). Un elenco solo per le
/// etichette, i nomi dei campi nella pagina e le chiavi degli indirizzi
/// (DEV B+, r16, MV3-1). Non push e chip, che attaccati fanno parole
/// (pushpin, chippin: DEV B+, r17, R17-PUSHPIN); separati o in camelCase
/// («PushPIN», «ChipPIN») il PIN si vede da solo (DEV B+, r18,
/// R18-MASK-SMSPIN).
const kPinPrefixes = [
  'm',
  'sms',
  'photo',
  't',
  'i',
  'card',
  'user',
  'atm',
  'upi',
  'txn',
  'transaction',
  'security',
  'app',
  'new',
  'old',
  'current',
  'confirm',
  'my',
];

/// PIN o TAN in una chiave in minuscolo e divisa in parole: da soli, dopo
/// un loro prefisso ([kPinPrefixes], [kTanPrefixes]), o seguiti da code o
/// number (pincode, tannumber).
final kPinTanPattern =
    '(^|[^a-z])(?:${_coded('pin', kPinPrefixes, _codeSuffix)}|'
    '${_coded('tan', kTanPrefixes, _codeSuffix)})([^a-z]|\$)';

/// Il PIN nei nomi dei campi della pagina: come in [kPinTanPattern], ma
/// senza code attaccato. Un campo che sembra segreto rifiuta la scrittura, e
/// `pincode` è il CAP indiano (nono giro); `pin_code` resta segreto.
final kDomPinPattern =
    '(^|[^a-z])${_coded('pin', kPinPrefixes, 'number|num|nr|no')}'
    '([^a-z]|\$)';

/// Il TAN con un prefisso o con code nei nomi dei campi della pagina: sempre
/// un codice, anche con una parola da tasso accanto (smsTan, tanCode; DEV
/// B+, r17, R17-TAN-RATE-PREFIXED). Il prefisso anche staccato: il nome si
/// divide al camelCase, e `pushTan` diventa «push tan».
final kDomCodedTanPattern =
    '(^|[^a-z])(?:(?:${kTanPrefixes.join('|')})[^a-z]?tan'
    '([^a-z]?($_codeSuffix))?|tan[^a-z]?($_codeSuffix))([^a-z]|\$)';

/// Il TAN da solo nei nomi dei campi della pagina (tan, tan2, tan_fisso):
/// con un tasso nel nome o nelle etichette è il tasso di un mutuo (MV3-3).
const kDomBareTanPattern = r'(^|[^a-z])tan([^a-z]|$)';

const _codeSuffix = 'code|number|num|nr|no';

String _coded(String word, List<String> prefixes, String suffix) =>
    '(?:${prefixes.join('|')})?$word([^a-z]?($suffix))?';

/// Le parole da password in molte lingue: un elenco solo per le tre regole,
/// cioè etichette, nomi e id dei campi nella pagina, chiavi degli indirizzi
/// (quattordicesimo giro: Kennwort, Lösenord e Пароль passavano). In
/// minuscolo; si cercano come parole intere.
const kPasswordWords = [
  'password',
  'passwort',
  'passwd',
  'passcode',
  'passphrase',
  'kennwort',
  'lösenord',
  'losenord',
  'passord',
  'adgangskode',
  'пароль',
  'contraseña',
  'contrasena',
  'senha',
  'wachtwoord',
  'hasło',
  'haslo',
  'jelszó',
  'jelszo',
  'salasana',
  'şifre',
  'sifre',
  'lozinka',
  'parool',
  'mot de passe',
  'codice segreto',
  // Quindicesimo giro: portoghese europeo, catalano, rumeno.
  'palavra-passe',
  'palavra passe',
  'contrasenya',
  'parolă',
  // DEV B+ su 5f0a9218, MCU-4: le forme flesse più comuni e lo sloveno.
  // «Heslo» è a parte ([_hesloName]); «parola», «clave» e «šifra» no: in
  // italiano, spagnolo e croato sono anche altro (una parola chiave, un
  // codice prodotto).
  'пароля',
  'паролю',
  'паролем',
  'пароле',
  'пароли',
  'паролей',
  'hasła',
  'hasla',
  'hasłem',
  'haslem',
  'şifreniz',
  'sifreniz',
  'şifrenizi',
  'sifrenizi',
  'şifreyi',
  'sifreyi',
  'şifresi',
  'sifresi',
  'jelszavad',
  'jelszavát',
  'jelszavat',
  'jelszót',
  'jelszot',
  'salasanasi',
  'salasanan',
  'geslo',
  'gesla',
  'motdepasse',
  // DEV B+, r16 (MV3-2): arabo, forme determinate svedesi, norvegesi e
  // danesi, composti tedeschi, bulgaro, serbo, greco, ebraico, persiano,
  // hindi, vietnamita, indonesiano e malese.
  'كلمة المرور',
  'كلمة السر',
  'lösenordet',
  'losenordet',
  'passordet',
  'adgangskoden',
  'passwortbestätigung',
  'passwortbestaetigung',
  'kennwortbestätigung',
  'kennwortbestaetigung',
  'парола',
  'паролата',
  'лозинка',
  'лозинку',
  'лозинке',
  'lozinku',
  'lozinke',
  'κωδικός πρόσβασης',
  'κωδικό πρόσβασης',
  'κωδικος προσβασης',
  'συνθηματικό',
  'סיסמה',
  'סיסמא',
  'הסיסמה',
  'رمز عبور',
  'گذرواژه',
  'पासवर्ड',
  'mật khẩu',
  'mat khau',
  'kata sandi',
  'kata laluan',
];

/// Le parole da password delle scritture senza spazi fra le parole (cinese,
/// giapponese, coreano): si cercano ovunque.
const kPasswordWordsAnywhere = [
  '密码',
  '密碼',
  'パスワード',
  '비밀번호',
  // DEV B+, r16 (MV3-2): il thai e il PIN giapponese.
  'รหัสผ่าน',
  '暗証番号',
];

final _passwordWord = RegExp(
  '(?<![\\p{L}\\p{N}])'
  // Le parole di più termini anche con `_`, `.` o `-` in mezzo: in una
  // chiave o in un nome (`كلمة_المرور`, `mot_de_passe`).
  '(?:${kPasswordWords.map((w) => RegExp.escape(w).replaceAll(' ', r'[\s_.\-]+')).join('|')})'
  '(?![\\p{L}\\p{N}])'
  '|${kPasswordWordsAnywhere.map(RegExp.escape).join('|')}',
  caseSensitive: false,
  unicode: true,
);

/// Se [text] contiene una parola da password ([kPasswordWords]).
bool hasPasswordWord(String text) =>
    _passwordWord.hasMatch(text.replaceAll('İ', 'i'));

/// I primi [max] caratteri di [s]: quanto di un testo della pagina guarda una
/// regola.
String _head(String s, int max) => s.length <= max ? s : s.substring(0, max);

/// Quanto di una riga del motore guardano le regole del parser: oltre, una
/// riga è della pagina e non porta niente che serva (un nome si taglia
/// comunque a 100 caratteri). Un ref di Playwright dopo un nome così lungo
/// si perde: l'elemento non si clicca, che è la direzione sicura.
const kEngineLineLimit = 64 * 1024;

/// [line] nei limiti di [kEngineLineLimit].
String engineLine(String line) => _head(line, kEngineLineLimit);

/// I ruoli di un campo che può tenere un segreto: un `<input>` password può
/// avere qualunque ruolo di campo (`role=searchbox`, sesta revisione).
const kSecretFieldRoles = {'textbox', 'searchbox', 'spinbutton', 'combobox'};

/// Le password non arrivano al modello (quarta revisione): Playwright scrive
/// in chiaro il valore di ogni campo, e la lettura va al modello (a volte un
/// servizio cloud) e nella chat. È password un `textbox` che la pagina dice
/// tale ([refs], dal controllo sul DOM di Playwright), che Chrome mostra già a
/// pallini (Chrome DevTools), o col nome da password. Perde il valore, e così
/// i nodi subito sotto di lui (il valore di un campo col placeholder). Con
/// [cleared] (i campi che il controllo dice non password), ogni altro campo
/// di testo resta senza verdetto e si copre anche lui.
List<SnapshotNode> markPasswords(
  List<SnapshotNode> nodes, {
  Set<String> refs = const {},
  Set<String>? cleared,
}) {
  final out = <SnapshotNode>[];
  // I valori coperti: non devono passare dal nome di un altro controllo, che
  // Chrome compone col valore di un campo indicato da aria-labelledby
  // (quattordicesimo giro: una password nel nome di una casella). Solo nel
  // loro documento: aria-labelledby non esce da un documento, e i PIN di una
  // pubblicità coprivano le parole della banca (quindicesimo giro).
  final hidden = <String, Set<String>>{};
  // Il documento di ogni nodo: il riquadro più vicino sopra di lui, per
  // posizione; senza, l'host del suo riquadro; senza, la pagina. L'host da
  // solo non basta: su Playwright ogni riquadro ha l'host '', e i valori di
  // una pubblicità coprivano le parole del riquadro di pagamento (sedicesimo
  // giro).
  final docs = List<String>.filled(nodes.length, '');
  final frames = <int>[];
  for (var i = 0; i < nodes.length; i++) {
    final n = nodes[i];
    while (frames.isNotEmpty && nodes[frames.last].indent >= n.indent) {
      frames.removeLast();
    }
    docs[i] = frames.isNotEmpty
        ? 'iframe ${frames.last}'
        : n.frame == null
        ? 'page'
        : 'host ${n.frame}';
    if (_iframes.contains(n.role)) frames.add(i);
  }
  var underIndent = -1;
  var at = -1;
  // Coi bianchi compressi, come Chrome compone i nomi: «Segreto  Doppio» e
  // un a capo di un'area di testo non si trovavano. Fino a 4096 caratteri il
  // valore intero, oltre il suo inizio e la sua fine: un token di 325
  // caratteri non si cercava (DEV B+ su 5f0a9218, MCU-5).
  void hide(String raw) {
    final v = raw.replaceAll(_whiteRun, ' ').trim();
    if (v.length < 3) return;
    final set = hidden[docs[at]] ??= <String>{};
    if (v.length <= 4096) {
      set.add(v);
    } else {
      set
        ..add(v.substring(0, 256).trimRight())
        ..add(v.substring(v.length - 256).trimLeft());
    }
  }

  for (final n in nodes) {
    at++;
    if (underIndent >= 0 && n.indent > underIndent) {
      // Sotto un campo segreto: il suo valore, quando ha un placeholder
      // (Playwright scrive il valore in una riga `- text:` figlia). Anche
      // quello non deve passare dal nome di un altro controllo (DEV B+ su
      // 5f0a9218, MCU-2). Solo le righe di testo: le opzioni di un menu
      // non sono il suo valore, e i loro nomi si coprirebbero dovunque.
      if (n.role == 'text') {
        hide(n.inline);
        hide(n.name);
      }
      out.add(n._withoutValue(password: false, keepName: false));
      continue;
    }
    underIndent = -1;
    final value = n.attrs['value'] ?? n.inline;
    final text = kSecretFieldRoles.contains(n.role);
    final password =
        text &&
        ((n.ref != null && refs.contains(n.ref)) ||
            _bulletsOnly.hasMatch(_head(value, 4096)) ||
            secretByName(n.name));
    // Con un controllo ([cleared] non null), un campo che non ne ha avuto il
    // verdetto si copre lo stesso: fallisce chiuso (quinta revisione).
    // Anche senza ref: Playwright lo dà solo a ciò che riceve il puntatore, e
    // un modulo grigio o sotto una modale ha i campi senza ref, coi valori
    // (sesta revisione).
    final unknown =
        !password &&
        text &&
        cleared != null &&
        (n.ref == null || !cleared.contains(n.ref));
    if (!password && !unknown) {
      out.add(n);
      continue;
    }
    out.add(
      n._withoutValue(password: password, keepName: true, unknown: unknown),
    );
    hide(value);
    underIndent = n.indent;
  }
  if (hidden.isEmpty) return out;
  final matchers = {
    for (final e in hidden.entries) e.key: _ValueMatcher.of(e.value),
  };
  return [
    for (var i = 0; i < out.length; i++)
      matchers.containsKey(docs[i])
          ? out[i]._scrubbed(matchers[docs[i]])
          : out[i],
  ];
}

final _whiteRun = RegExp(r'\s+');

/// I valori coperti di un documento, cercati tutti insieme in un passaggio
/// (Aho-Corasick): uno lungo (6 caratteri o più) dovunque, uno corto (un
/// CVC) solo come parola intera, per non toccare un numero d'ordine che lo
/// contiene. Ogni tratto coperto diventa `•••`. Un controllo per valore
/// costava valori × nodi × lunghezza: con 150 campi nascosti, 12-38 s di
/// blocco a ogni lettura (quindicesimo giro).
class _ValueMatcher {
  _ValueMatcher._();

  /// Più di questo, in caratteri di tutti i valori di un documento, e il
  /// documento si legge tutto coperto: fallisce chiuso.
  static const _limit = 64 * 1024;

  /// Null se i valori sono troppi: allora si copre tutto.
  static _ValueMatcher? of(Set<String> values) {
    var total = 0;
    for (final v in values) {
      total += v.length;
    }
    if (total > _limit) return null;
    final m = _ValueMatcher._();
    for (final v in values) {
      m._add(v);
    }
    m._link();
    return m;
  }

  final _next = <Map<int, int>>[<int, int>{}];
  final _fail = <int>[0];

  /// Il valore lungo più lungo che finisce in ogni stato (0 se nessuno).
  final _long = <int>[0];

  /// Le lunghezze dei valori corti (3, 4, 5) che finiscono in ogni stato,
  /// come bit.
  final _short = <int>[0];

  void _add(String v) {
    var s = 0;
    for (var i = 0; i < v.length; i++) {
      final c = v.codeUnitAt(i);
      final t = _next[s][c];
      if (t != null) {
        s = t;
        continue;
      }
      _next.add(<int, int>{});
      _fail.add(0);
      _long.add(0);
      _short.add(0);
      s = _next[s][c] = _next.length - 1;
    }
    if (v.length >= 6) {
      if (v.length > _long[s]) _long[s] = v.length;
    } else {
      _short[s] |= 1 << v.length;
    }
  }

  /// I collegamenti di ripiego, in ordine di profondità: ogni stato eredita
  /// i valori che finiscono nel suo ripiego.
  void _link() {
    final queue = <int>[..._next[0].values];
    for (var q = 0; q < queue.length; q++) {
      final r = queue[q];
      for (final e in _next[r].entries) {
        final u = e.value;
        queue.add(u);
        var f = _fail[r];
        while (f != 0 && !_next[f].containsKey(e.key)) {
          f = _fail[f];
        }
        final g = r == 0 ? null : _next[f][e.key];
        final fu = _fail[u] = g ?? 0;
        if (_long[fu] > _long[u]) _long[u] = _long[fu];
        _short[u] |= _short[fu];
      }
    }
  }

  String scrub(String s) {
    if (s.length < 3) return s;
    List<int>? cover;
    // Il testo si legge coi bianchi compressi, come i valori; [at] dice dove
    // comincia nel testo vero ogni carattere letto.
    final at = <int>[];
    var st = 0;
    var white = false;
    for (var i = 0; i < s.length; i++) {
      var c = s.codeUnitAt(i);
      final space = _isWhite(c);
      if (space && white) continue;
      white = space;
      if (space) c = 0x20;
      at.add(i);
      while (st != 0 && !_next[st].containsKey(c)) {
        st = _fail[st];
      }
      st = _next[st][c] ?? 0;
      final long = _long[st];
      final short = _short[st];
      if (long == 0 && short == 0) continue;
      cover ??= List<int>.filled(s.length + 1, 0);
      final end = at.length - 1;
      if (long > 0) {
        cover[at[end - long + 1]]++;
        cover[i + 1]--;
      }
      for (var len = 3; len <= 5; len++) {
        if (short & (1 << len) == 0) continue;
        final start = at[end - len + 1];
        if (_wordAt(s, start - 1) || _wordAt(s, i + 1)) continue;
        cover[start]++;
        cover[i + 1]--;
      }
    }
    if (cover == null) return s;
    final out = StringBuffer();
    var depth = 0;
    var inside = false;
    for (var i = 0; i < s.length; i++) {
      depth += cover[i];
      if (depth > 0) {
        if (!inside) out.write('•••');
        inside = true;
      } else {
        inside = false;
        out.writeCharCode(s.codeUnitAt(i));
      }
    }
    return out.toString();
  }
}

/// Un bianco che Chrome comprime in un nome: spazio, tab, a capo, NBSP.
bool _isWhite(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C || c == 0xA0;

/// Se in [s] alla posizione [i] c'è una lettera o una cifra. Una coppia
/// surrogata si legge intera, da tutte e due le metà: 𠀀 e 𝐀 sono lettere,
/// come per [hasWordChar] (DEV B+, r18, R18-MASK-WORDAT-SUPPLEMENTARY).
bool _wordAt(String s, int i) {
  if (i < 0 || i >= s.length) return false;
  final c = s.codeUnitAt(i);
  if (c < 0x80) {
    return (c >= 0x30 && c <= 0x39) ||
        ((c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A);
  }
  int? high, low;
  if (c >= 0xDC00 && c <= 0xDFFF && i > 0) {
    final h = s.codeUnitAt(i - 1);
    if (h >= 0xD800 && h <= 0xDBFF) (high, low) = (h, c);
  } else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
    final l = s.codeUnitAt(i + 1);
    if (l >= 0xDC00 && l <= 0xDFFF) (high, low) = (c, l);
  }
  if (high != null && low != null) {
    final cp = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
    final wide = _wideBlocks[cp >> 8] ??= _wideBlock(cp >> 8);
    return wide[cp & 0xFF] == 1;
  }
  final block = _wordBlocks[c >> 8] ??= _wordBlock(c >> 8);
  return block[c & 0xFF] == 1;
}

final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Le lettere e le cifre dei code unit, a blocchi di 256 calcolati la prima
/// volta che servono, con una RegExp sola per blocco. Una String e una
/// RegExp Unicode per ogni carattere facevano la copertura da 5 a 10 volte
/// più lenta su un testo non ASCII: 8 milioni di «·» fermavano la lettura
/// 2,6 s (DEV B+, R16-DOS-SCRUB-NONASCII). I surrogati restano fuori, come
/// prima: da soli non sono lettere.
final _wordBlocks = List<Uint8List?>.filled(256, null);

Uint8List _wordBlock(int block) {
  final out = Uint8List(256);
  final base = block << 8;
  final chars = String.fromCharCodes([for (var k = 0; k < 256; k++) base + k]);
  for (final m in _letterOrDigit.allMatches(chars)) {
    out[m.start] = 1;
  }
  return out;
}

/// Come [_wordBlocks], per i piani oltre il primo (U+10000 e oltre: le emoji,
/// le lettere storiche e matematiche). Ogni carattere lì è una coppia
/// surrogata, quindi il suo indice nel blocco è la metà della posizione.
final _wideBlocks = List<Uint8List?>.filled(0x1100, null);

Uint8List _wideBlock(int block) {
  final out = Uint8List(256);
  final base = block << 8;
  final chars = String.fromCharCodes([for (var k = 0; k < 256; k++) base + k]);
  for (final m in _letterOrDigit.allMatches(chars)) {
    out[m.start >> 1] = 1;
  }
  return out;
}

/// Se [s] ha almeno una lettera o una cifra, come `[\p{L}\p{N}]` Unicode ma
/// con le tabelle a blocchi: la RegExp su un testo senza lettere (emoji, o il
/// testo coperto «•••») scorre tutta la stringa con le proprietà Unicode, e
/// 50.000 paragrafi di emoji tenevano ferma l'app 7 s a ogni lettura (DEV
/// B+, r17, R17-FREEZE-LETTERLESS-TEXT). Un surrogato da solo non è una
/// lettera, come per la RegExp.
bool hasWordChar(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c < 0x80) {
      if ((c >= 0x30 && c <= 0x39) ||
          ((c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A)) {
        return true;
      }
      continue;
    }
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      final low = s.codeUnitAt(i + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        final cp = 0x10000 + ((c - 0xD800) << 10) + (low - 0xDC00);
        final block = _wideBlocks[cp >> 8] ??= _wideBlock(cp >> 8);
        if (block[cp & 0xFF] == 1) return true;
        i++;
        continue;
      }
    }
    final block = _wordBlocks[c >> 8] ??= _wordBlock(c >> 8);
    if (block[c & 0xFF] == 1) return true;
  }
  return false;
}

/// L'host di [url], con la porta se c'è: quello che una riga o una card dice
/// di un riquadro. Vuoto se l'indirizzo non ne ha (`about:srcdoc`); oltre 80
/// caratteri tiene la fine, dove sta il dominio vero.
String urlHost(String url) {
  var uri = Uri.tryParse(url);
  // Una pagina blob: è del sito dell'indirizzo dentro (quindicesimo giro:
  // una pagina finta su blob: lasciava la card senza sito).
  if (uri != null && uri.scheme == 'blob') uri = Uri.tryParse(uri.path);
  if (uri == null || uri.host.isEmpty) return '';
  var host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  if (host.length > 80) host = '…${host.substring(host.length - 79)}';
  final port = portOf(uri);
  return port != null ? '$host:$port' : host;
}

/// La porta di [uri], o null se non c'è o non sta in un int: Uri.port
/// lancia per `http://a.example:99999999999999999999999/` (DEV B+ su
/// 641da6f4, SL-5).
int? portOf(Uri uri) {
  if (!uri.hasPort) return null;
  try {
    return uri.port;
  } on FormatException {
    return null;
  }
}

/// [s] senza i separatori di riga che non sono `\n`: `\r`, U+0085, U+2028 e
/// U+2029 diventano spazi. Le espressioni regolari di Dart li trattano come
/// fine riga, e un titolo li conserva: senza questo un titolo fingerebbe una
/// riga del motore (quinta revisione).
String lineSafe(String s) => s.replaceAll(_lineBreaks, ' ');

final _lineBreaks = RegExp('[\r\u0085\u2028\u2029]');

/// I ruoli dell'elemento iframe nei due motori: sotto di lui c'è un altro
/// documento.
const _iframes = {'iframe', 'Iframe'};

/// Quanti iframe di [nodes] non hanno figli. Su Playwright un iframe il cui
/// documento non risponde entro il tetto dello snapshot resta così (DEV B+,
/// 2026-11-23): per esempio uno `loading="lazy"` fuori dalla vista, che il
/// sito non carica finché la pagina non scorre fino a lui.
int emptyFrameCount(List<SnapshotNode> nodes) {
  var empty = 0;
  for (var i = 0; i < nodes.length; i++) {
    if (!_iframes.contains(nodes[i].role)) continue;
    final next = i + 1 < nodes.length ? nodes[i + 1] : null;
    if (next == null || next.indent <= nodes[i].indent) empty++;
  }
  return empty;
}

/// Il riquadro di un nodo, da quello che il genitore dà ai figli: il
/// documento di un riquadro (un `RootWebArea` dentro un iframe) ne dà l'host.
String? _frameOf(SnapshotNode node, String? parent) =>
    node.role == 'RootWebArea' && parent != null
    ? urlHost(node.attrs['url'] ?? '')
    : parent;

/// Il riquadro che un nodo dà ai figli: sotto un iframe se ne apre uno, di
/// indirizzo ancora ignoto.
String? _insideOf(SnapshotNode node, String? frame) =>
    _iframes.contains(node.role) ? '' : frame;

// Senza `$`: come la regex di prima, accetta anche una riga con un `\r`.
final _pwLine = RegExp(r'^(\s*)- ([A-Za-z][\w-]*)');
// Playwright mette fra apici la chiave quando il nome ha `: `, ` #`, `{`, `}`
// o un backtick; un apice dentro diventa `''`. Il resto della riga si prende
// dopo la chiave: con `(.*)$` un `\r` o un U+2028 dopo l'apice faceva
// ripartire la regola da ogni coppia `''` (DEV B+, page-text-dos-2), e il
// nodo si perdeva.
final _pwQuotedKey = RegExp(r"^(\s*)- '((?:[^']|'')*)'");
final _pwHeader = RegExp(r'^- Page (URL|Title): (.*)$');
final _pwUrl = RegExp(r'^(\s*)- /url: (.*)$');
final _pwStatus = RegExp(r'^- (HTTP|Page) status: (.*)$');
final _pwAttr = RegExp(r' \[([\w-]+)(?:=([^\]]*))?\]');

/// Quanti nodi indietro si cerca il link di una riga `- /url:`.
const _urlLookBack = 64;
final _dtLine = RegExp(r'^(\s*)uid=(\S+)\s+([\s\S]*)$');
final _dtUid = RegExp(r'^\s*uid=');
final _pwRefShape = RegExp(r'^(f\d+)?e\d+$');
final _dtRefShape = RegExp(r'^\d+_\d+$');

/// Vero se [ref] ha la forma dei riferimenti che il motore [backend] scrive:
/// Playwright `e12` o `f3e21`, Chrome DevTools `1_13`. Un altro valore dentro
/// `[ref=…]` (un `#id`, un `text=…`) arriva dalla pagina, e Playwright lo
/// userebbe come selettore: non è mai un ref (seconda revisione, F2).
bool isEngineRef(String ref, String backend) =>
    ref.length <= 32 &&
    (backend == kBrowserBackendChromeDevtools ? _dtRefShape : _pwRefShape)
        .hasMatch(ref);
final _space = RegExp(r'\s');

/// Le righe di [text] come le dà `text.split('\n')`, una alla volta e senza
/// farle tutte insieme: una lettura di 32 MB di nodi minuscoli faceva prima
/// tutte le sue righe, e il tetto dei nodi scattava solo dopo (DEV B+,
/// 2026-11-23, spec lettura in isolate §11.2).
Iterable<String> _lines(String text, [int from = 0, int? to]) sync* {
  final end = to ?? text.length;
  var start = from;
  while (true) {
    final nl = text.indexOf('\n', start);
    if (nl < 0 || nl >= end) {
      yield text.substring(start, end);
      return;
    }
    yield text.substring(start, nl);
    start = nl + 1;
  }
}

/// La fine (esclusa) della riga di [text] che comincia in [start].
int _lineEnd(String text, int start) {
  final nl = text.indexOf('\n', start);
  return nl < 0 ? text.length : nl;
}

/// La prima riga di [text] da [from] in poi (un inizio di riga) che comincia
/// con [prefix], senza a capo dentro: il suo inizio, o -1.
int _firstLineStartingWith(String text, String prefix, int from) {
  if (from > text.length) return -1;
  var at = text.indexOf(prefix, from);
  while (at >= 0) {
    if (at == 0 || text.codeUnitAt(at - 1) == 0x0A) return at;
    at = text.indexOf(prefix, at + 1);
  }
  return -1;
}

/// L'ultima riga di [text] che comincia con [prefix] e, se [whole], che
/// tolti gli spazi in coda è proprio [prefix]: il suo inizio, o -1.
int _lastLine(String text, String prefix, {bool whole = false}) {
  var at = text.lastIndexOf(prefix);
  while (at >= 0) {
    if (at == 0 || text.codeUnitAt(at - 1) == 0x0A) {
      if (!whole ||
          text.substring(at, _lineEnd(text, at)).trimRight() == prefix) {
        return at;
      }
    }
    if (at == 0) return -1;
    at = text.lastIndexOf(prefix, at - 1);
  }
  return -1;
}

/// Una pagina con più nodi del tetto di chi legge (`maxNodes`): la lettura
/// si ferma prima di spendere la memoria di tutti (spec 2026-11-23 lettura
/// in isolate, §11.2).
class BrowserPageTooBig implements Exception {
  const BrowserPageTooBig();

  @override
  String toString() => 'BrowserPageTooBig';
}

/// I nodi di [snapshot], letti nel formato di [backend]
/// ([kBrowserBackendPlaywright] o [kBrowserBackendChromeDevtools]). Le righe
/// che non sono nodi (testata, `/url:`, il seguito di un testo che va a capo)
/// si saltano; nessuna riga fa fallire la lettura. Oltre [maxNodes] nodi
/// lancia [BrowserPageTooBig].
List<SnapshotNode> parseSnapshotNodes(
  String snapshot,
  String backend, {
  int? maxNodes,
}) {
  final devtools = backend == kBrowserBackendChromeDevtools;
  final out = <SnapshotNode>[];
  // `inside`: il riquadro che il nodo dà ai suoi figli.
  final ancestors = <({int indent, String role, String? inside})>[];

  void add(SnapshotNode node) {
    if (maxNodes != null && out.length >= maxNodes) {
      throw const BrowserPageTooBig();
    }
    while (ancestors.isNotEmpty && ancestors.last.indent >= node.indent) {
      ancestors.removeLast();
    }
    final inForm = ancestors.any((a) => a.role == 'form');
    // Solo dalla struttura: il prefisso `f3…` dei ref di Playwright non vuol
    // dire riquadro, perché anche il documento principale ne prende uno a
    // ogni navigazione (`frame.seq` in Playwright MCP 0.0.83).
    final frame = _frameOf(
      node,
      ancestors.isEmpty ? null : ancestors.last.inside,
    );
    ancestors.add((
      indent: node.indent,
      role: node.role,
      inside: _insideOf(node, frame),
    ));
    out.add(
      SnapshotNode(
        indent: node.indent,
        role: node.role,
        ref: node.ref,
        name: node.name,
        inline: node.inline,
        attrs: node.attrs,
        inForm: inForm,
        frame: frame,
      ),
    );
  }

  if (devtools) {
    for (final entry in _devtoolsEntries(snapshot)) {
      final node = _devtoolsNode(entry.line, entry.first);
      if (node != null && !isWriteMarkNode(node.role, node.name)) add(node);
    }
  } else {
    for (final raw in _playwrightBody(snapshot)) {
      final line = engineLine(raw);
      // `- /url: …` sotto un link è il suo indirizzo: un attributo del link,
      // non un nodo (quarta revisione: un link senza indirizzo è un
      // controllo). Playwright lo scrive subito sotto il link: lo si cerca
      // solo fra gli ultimi nodi, non in tutta la lettura.
      final u = _pwUrl.firstMatch(line);
      if (u != null) {
        final indent = u.group(1)!.length;
        final stop = out.length - _urlLookBack;
        var k = out.length - 1;
        while (k >= 0 && k >= stop && out[k].indent >= indent) {
          k--;
        }
        if (k >= 0 && k >= stop && !out[k].attrs.containsKey('url')) {
          out[k] = out[k]._withAttr('url', _unquoteValue(u.group(2)!.trim()));
        }
        continue;
      }
      final node = _playwrightNode(line);
      if (node != null && !isWriteMarkNode(node.role, node.name)) add(node);
    }
  }
  return out;
}

/// Titolo, indirizzo e stato della pagina. Playwright: le righe
/// `- Page Title:`, `- Page URL:` e, se ci sono, `- HTTP status:` e
/// `- Page status:` (una pagina 404, una scheda morta). Chrome DevTools: il
/// nodo `RootWebArea`, senza stato. Vuoti se mancano.
({String title, String url, String status}) snapshotHeader(
  String snapshot,
  String backend,
) {
  if (backend == kBrowserBackendChromeDevtools) {
    for (final entry in _devtoolsEntries(snapshot)) {
      final node = _devtoolsNode(entry.line, entry.first);
      if (node != null && node.role == 'RootWebArea') {
        return (title: node.name, url: node.attrs['url'] ?? '', status: '');
      }
    }
    return (title: '', url: '', status: '');
  }
  String? title, url;
  final status = <String>[];
  // Solo dalla sezione Page: un dialogo può scrivere righe simili altrove.
  for (final raw in playwrightPageLines(snapshot)) {
    final line = engineLine(raw);
    final s = _pwStatus.firstMatch(line);
    if (s != null) {
      final what = s.group(1) == 'HTTP' ? 'HTTP' : 'scheda';
      status.add('$what ${s.group(2)!.trim()}');
      continue;
    }
    final m = _pwHeader.firstMatch(line);
    if (m == null) continue;
    if (m.group(1) == 'Title') {
      title ??= m.group(2)!.trim();
    } else {
      url ??= m.group(2)!.trim();
    }
  }
  return (title: title ?? '', url: url ?? '', status: status.join(' · '));
}

/// Le righe dell'albero di Playwright: dentro il blocco ```` ```yaml ```` se
/// c'è (fuori stanno la testata e la console, che non sono nodi), altrimenti
/// tutte.
Iterable<String> _playwrightBody(String snapshot) {
  // Il blocco giusto è quello subito dopo l'ultimo `### Snapshot`: un
  // messaggio della pagina scritto prima (un dialogo) può contenere ```yaml.
  final section = _lastLine(snapshot, '### Snapshot', whole: true);
  final fence = _firstLineStartingWith(
    snapshot,
    '```yaml',
    section < 0 ? 0 : _nextLine(snapshot, section),
  );
  if (fence < 0) return _lines(snapshot);
  // Fino all'ultima riga ```: una riga ``` dentro il blocco (il testo di uno
  // strumento WebMCP della pagina) non chiude l'albero vero (seconda
  // revisione, F1).
  final body = _nextLine(snapshot, fence);
  final end = _lastLine(snapshot, '```');
  if (body > snapshot.length) return const [];
  return end > fence
      ? (end > body ? _lines(snapshot, body, end - 1) : const [])
      : _lines(snapshot, body);
}

/// L'inizio della riga dopo quella che comincia in [start] (oltre la fine
/// del testo se è l'ultima).
int _nextLine(String text, int start) => _lineEnd(text, start) + 1;

SnapshotNode? _playwrightNode(String raw) {
  raw = engineLine(raw);
  final q = _pwQuotedKey.firstMatch(raw);
  final line = q == null
      ? raw
      : '${q.group(1)}- ${q.group(2)!.replaceAll("''", "'")}'
            '${raw.substring(q.end)}';
  final m = _pwLine.firstMatch(line);
  if (m == null || _pwHeader.hasMatch(line)) return null;
  final role = m.group(2)!;
  var rest = line.substring(m.end);
  var name = '';
  if (rest.startsWith(' "')) {
    final s = _readJsonString(rest, 1);
    if (s != null) {
      name = s.value;
      rest = rest.substring(s.end);
    }
  }
  // Gli attributi si leggono per posizione: tagliare la riga a ogni
  // attributo costava il quadrato della sua lunghezza (DEV B+ dopo il
  // tredicesimo giro).
  final attrs = <String, String>{};
  var at = 0;
  for (
    var a = _pwAttr.matchAsPrefix(rest, at);
    a != null;
    a = _pwAttr.matchAsPrefix(rest, at)
  ) {
    attrs[a.group(1)!] = a.group(2) ?? '';
    at = a.end;
  }
  rest = rest.substring(at);
  var inline = '';
  if (rest.startsWith(':')) inline = _unquoteValue(rest.substring(1).trim());
  return SnapshotNode(
    indent: m.group(1)!.length,
    role: role,
    // Dagli attributi dopo il nome: un nome con `[ref=…]` dentro non sposta
    // il riferimento. E solo con la forma del motore.
    ref: _shaped(attrs['ref'], kBrowserBackendPlaywright),
    name: name,
    inline: inline,
    attrs: attrs,
  );
}

/// Le righe `uid=` di Chrome DevTools, con un testo che va a capo
/// ricomposto: ogni riga che non è `uid=` (né un'intestazione `## `)
/// appartiene al nodo prima. Chrome DevTools scrive i nomi senza escape, quindi
/// le virgolette non dicono dove finisce un nome: lo dice la riga dopo.
Iterable<({String line, String first})> _devtoolsEntries(
  String snapshot,
) sync* {
  StringBuffer? buf;
  String? first;
  for (final line in _lines(snapshot)) {
    final head = engineLine(line);
    if (_dtUid.hasMatch(head)) {
      if (buf != null) yield (line: buf.toString(), first: first!);
      buf = StringBuffer(head);
      first = head;
    } else if (line.startsWith('## ')) {
      // Una sezione nuova chiude la voce; le righe dopo, fino alla prossima
      // riga `uid=`, non sono di nessuno.
      if (buf != null) yield (line: buf.toString(), first: first!);
      buf = null;
    } else if (buf != null) {
      buf
        ..write('\n')
        ..write(line);
    }
  }
  if (buf != null) yield (line: buf.toString(), first: first!);
}

/// Un nodo di Chrome DevTools da [line] (ricomposta), con ruolo ed etichetta
/// letti dalla prima riga [first], come prima. Gli attributi stanno dopo il
/// nome, in ordine, e si leggono da destra: il nome non ha escape, quindi può
/// contenere virgolette.
SnapshotNode? _devtoolsNode(String line, String first) {
  line = engineLine(line);
  first = engineLine(first);
  final m = _dtLine.firstMatch(line);
  final f = _dtLine.firstMatch(first);
  if (m == null || f == null) return null;
  final restFirst = f.group(3)!;
  final text = restFirst.startsWith('"');
  final role = text ? 'text' : restFirst.split(_space).first;
  final rest = m.group(3)!;
  // Senza gli spazi in coda (una riga vuota finale finisce nel seguito).
  final tail = (text ? rest : rest.substring(role.length)).trimRight();
  // Chrome DevTools scrive gli attributi in ordine alfabetico: letti da
  // destra le chiavi scendono. Una chiave che si ripete o che non scende
  // appartiene al nome (un `url="…"` scritto dalla pagina nel titolo): lì ci
  // si ferma, e vince il valore più a destra, quello del motore.
  var attrs = <String, String>{};
  var named = tail;
  String? previous;
  for (
    var a = _lastAttr(named), n = 0;
    a != null && n < _maxAttrs;
    a = _lastAttr(named), n++
  ) {
    if (previous != null && a.key.compareTo(previous) >= 0) break;
    attrs[a.key] = a.value;
    previous = a.key;
    named = a.rest;
  }
  // Prima degli attributi deve restare un nome chiuso, o niente: un nome che
  // non si chiude (una lettura tagliata) finisce con parole sue, non con
  // attributi.
  final rest0 = named.trim();
  if (rest0.isNotEmpty && !rest0.endsWith('"')) {
    attrs = {};
    named = tail;
  }
  var name = '';
  final t = named.trim();
  if (t.startsWith('"')) {
    if (t.length >= 2 && t.endsWith('"')) {
      name = t.substring(1, t.length - 1);
    } else {
      // Un nome che non si chiude (una riga tagliata a 64 KB): finisce al
      // primo `" chiave`, non con gli attributi e il valore dopo (DEV B+ su
      // 641da6f4: il testo del campo finiva nel nome, e nella regola dei
      // segreti).
      final end = _unclosedNameEnd.firstMatch(t.substring(1));
      name = end == null ? t.substring(1) : t.substring(1, 1 + end.start);
    }
  }
  return SnapshotNode(
    indent: m.group(1)!.length,
    role: role,
    ref: _shaped(m.group(2), kBrowserBackendChromeDevtools),
    name: name,
    attrs: attrs,
  );
}

final _unclosedNameEnd = RegExp('" [a-z]');

/// L'ultimo attributo di [tail]: ` chiave` o ` chiave="valore"` in fondo,
/// con la chiave in minuscole. Null se in fondo non ce n'è uno.
({String key, String value, String rest})? _lastAttr(String tail) {
  final n = tail.length;
  if (n < 2) return null;
  if (tail.endsWith('"')) {
    final open = tail.lastIndexOf('"', n - 2);
    if (open < 2 || tail[open - 1] != '=') return null;
    final eq = open - 1;
    final start = _lowerRunStart(tail, eq);
    if (start == eq || start == 0 || tail[start - 1] != ' ') return null;
    return (
      key: tail.substring(start, eq),
      value: tail.substring(open + 1, n - 1),
      rest: tail.substring(0, start - 1),
    );
  }
  final start = _lowerRunStart(tail, n);
  if (start == n || start == 0 || tail[start - 1] != ' ') return null;
  return (
    key: tail.substring(start),
    value: '',
    rest: tail.substring(0, start - 1),
  );
}

/// Dove comincia la corsa di lettere minuscole che finisce in [end].
int _lowerRunStart(String s, int end) {
  var i = end;
  while (i > 0) {
    final c = s.codeUnitAt(i - 1);
    if (c < 0x61 || c > 0x7A) break;
    i--;
  }
  return i;
}

/// La stringa JSON (come la scrive Playwright) che comincia in [s]
/// all'indice [start] (sul `"`), già decodificata, e l'indice dopo la
/// virgoletta che la chiude. Null se non si chiude.
({String value, int end})? _readJsonString(String s, int start) {
  final buf = StringBuffer();
  for (var i = start + 1; i < s.length; i++) {
    final c = s[i];
    if (c == '"') return (value: buf.toString(), end: i + 1);
    if (c != r'\' || i + 1 >= s.length) {
      buf.write(c);
      continue;
    }
    final e = s[++i];
    switch (e) {
      case 'n':
        buf.write('\n');
      case 't':
        buf.write('\t');
      case 'r':
        buf.write('\r');
      case 'u':
        final code = i + 4 < s.length
            ? int.tryParse(s.substring(i + 1, i + 5), radix: 16)
            : null;
        if (code != null) {
          buf.writeCharCode(code);
          i += 4;
        } else {
          buf.write(e);
        }
      default:
        buf.write(e);
    }
  }
  return null;
}

/// Il testo dopo i due punti di Playwright, senza le sue virgolette: JSON
/// fra `"…"`, YAML fra `'…'` (con `''` per un apice), oppure così com'è.
String _unquoteValue(String s) {
  if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
    return _readJsonString(s, 0)?.value ?? s;
  }
  if (s.length >= 2 && s.startsWith("'") && s.endsWith("'")) {
    return s.substring(1, s.length - 1).replaceAll("''", "'");
  }
  // Una riga tagliata a 64 KB perde la virgoletta di chiusura: si legge
  // quello che c'è, senza la virgoletta iniziale e con gli escape letti
  // (DEV B+ su 641da6f4: il modello vedeva `"Riga 0: il \"testo\"`).
  if (s.startsWith('"')) {
    return _readJsonString('$s"', 0)?.value ?? s.substring(1);
  }
  if (s.startsWith("'")) return s.substring(1).replaceAll("''", "'");
  return s;
}

String? _shaped(String? ref, String backend) =>
    ref != null && isEngineRef(ref, backend) ? ref : null;

/// Il prefisso del segno che la scrittura rimandata di Chrome DevTools mette
/// nella pagina: un `role=note` fuori schermo col nome
/// `__brainiac_write_<chiave>=<stato>`, che `take_snapshot` legge senza far
/// girare script (revisione di DEV B+ su c3533134, DW-1 e DW-2). Le letture
/// lo tolgono.
const kWriteMarkPrefix = '__brainiac_write_';

/// Se [name] è il segno di una scrittura ([kWriteMarkPrefix]).
bool isWriteMark(String name) => name.startsWith(kWriteMarkPrefix);

/// Un segno di scrittura dello strumento, da togliere dalla lettura: una
/// nota col nome esatto `__brainiac_write_<chiave>=<stato>`. Un campo con un
/// nome così resta: una pagina nascondeva un campo password dandogli quel
/// nome, e il suo valore passava dal nome di un altro controllo (DEV B+ su
/// 5f0a9218, MCU-6).
bool isWriteMarkNode(String role, String name) =>
    role == 'note' && _writeMarkExact.hasMatch(name);

final _writeMarkExact = RegExp(
  r'^__brainiac_write_[0-9a-z]+=[a-z]+(-[a-z]+)?$',
);

/// I nomi dei segni di scrittura nell'albero JSON di Chrome DevTools [tree].
List<String> devtoolsTreeMarks(Map<String, dynamic> tree) {
  final out = <String>[];
  final stack = <Map<dynamic, dynamic>>[tree];
  while (stack.isNotEmpty) {
    final node = stack.removeLast();
    final name = node['name'];
    if (name is String && isWriteMark(name)) out.add(name);
    final children = node['children'];
    if (children is List) {
      for (final c in children) {
        if (c is Map) stack.add(c);
      }
    }
  }
  return out;
}

/// I nodi dell'albero JSON di Chrome DevTools MCP (`structuredContent.snapshot`
/// con `--experimental-structured-content`): `id`, `role`, `name`, gli
/// attributi e `children`. Qui un nome con virgolette o a capo resta un nome:
/// il testo della pagina non può fingere un nodo né spostare un modulo
/// (seconda revisione). `StaticText` diventa `text`, come nel formato testo; il
/// rientro è due spazi per livello, e «dentro un modulo» viene dagli antenati
/// veri. Senza ricorsione: una pagina profondissima non riempie la pila.
/// Oltre [maxNodes] nodi lancia [BrowserPageTooBig].
List<SnapshotNode> devtoolsTreeNodes(
  Map<String, dynamic> tree, {
  int? maxNodes,
}) {
  final out = <SnapshotNode>[];
  // `frame`: il riquadro che il genitore dà al nodo.
  final stack =
      <({Map<dynamic, dynamic> node, int depth, bool inForm, String? frame})>[
        (node: tree, depth: 0, inForm: false, frame: null),
      ];
  while (stack.isNotEmpty) {
    final (:node, :depth, :inForm, frame: parentFrame) = stack.removeLast();
    final rawRole = node['role'];
    final role = switch (rawRole) {
      'StaticText' => 'text',
      'none' => 'ignored',
      String r => r,
      _ => '',
    };
    final id = node['id'];
    final name = node['name'] is String ? node['name'] as String : '';
    final attrs = <String, String>{};
    for (final e in node.entries) {
      final k = e.key;
      if (k is! String || _treeSkip.contains(k)) continue;
      final v = e.value;
      if (v == true) {
        attrs[k] = '';
      } else if (v is String || v is num) {
        attrs[k] = '$v';
      }
    }
    final self = SnapshotNode(
      indent: depth * 2,
      role: role,
      ref: id is String ? _shaped(id, kBrowserBackendChromeDevtools) : null,
      name: name,
      attrs: attrs,
      inForm: inForm,
    );
    final frame = _frameOf(self, parentFrame);
    if (!isWriteMarkNode(role, name)) {
      if (maxNodes != null && out.length >= maxNodes) {
        throw const BrowserPageTooBig();
      }
      out.add(
        SnapshotNode(
          indent: self.indent,
          role: role,
          ref: self.ref,
          name: name,
          attrs: attrs,
          inForm: inForm,
          frame: frame,
        ),
      );
    }
    final children = node['children'];
    if (children is List) {
      final below = inForm || role == 'form';
      final inside = _insideOf(self, frame);
      for (var i = children.length - 1; i >= 0; i--) {
        final c = children[i];
        if (c is Map) {
          stack.add((node: c, depth: depth + 1, inForm: below, frame: inside));
        }
      }
    }
  }
  return out;
}

const _treeSkip = {'id', 'role', 'name', 'children'};

/// Quanti attributi si leggono al massimo da una riga di Chrome DevTools: il
/// motore ne scrive molti meno, e una riga enorme di parole non deve costare.
const _maxAttrs = 32;

/// Titolo e indirizzo dalla radice dell'albero JSON di Chrome DevTools.
({String title, String url, String status}) devtoolsTreeHeader(
  Map<String, dynamic> tree,
) => (
  title: tree['name'] is String ? tree['name'] as String : '',
  url: tree['url'] is String ? tree['url'] as String : '',
  status: '',
);

/// Vero se la risposta di Playwright ha la sezione `### Modal state`: un
/// dialogo della pagina (alert, confirm, prompt) è aperto. Playwright vi scrive
/// il messaggio così com'è, su più righe, e lascia l'albero vuoto: una lettura
/// così non si usa (terza revisione).
bool playwrightModalState(String snapshot) =>
    _lastLine(snapshot, '### Modal state', whole: true) >= 0;

/// Le righe della sezione `### Page` di una risposta di Playwright, fino alla
/// sezione dopo; tutte, se la risposta non ha sezioni (letture di prova).
List<String> playwrightPageLines(String snapshot) {
  // Una riga alla volta: solo quelle che cominciano con `#` possono essere
  // una sezione (`lineSafe` non tocca il `#`), e una risposta enorme non fa
  // tutte le sue righe.
  // Solo prima di un dialogo: il suo messaggio, scritto così com'è, può
  // contenere un `### Page` finto; senza sezione Page vera, con un dialogo,
  // nessuna riga (quarta revisione).
  List<String>? page;
  // Le righe di una lettura senza sezioni, finché non se ne vede una.
  List<String>? all = [];
  for (final raw in _lines(snapshot)) {
    final header = raw.startsWith('#');
    if (page != null) {
      final line = lineSafe(raw);
      if (header && line.startsWith('### ')) return page;
      page.add(line);
      continue;
    }
    if (!header) {
      all?.add(lineSafe(raw));
      continue;
    }
    final line = lineSafe(raw);
    final trimmed = line.trimRight();
    if (trimmed == '### Modal state') return const [];
    if (trimmed == '### Page') {
      page = [];
      continue;
    }
    if (line.startsWith('### ')) {
      all = null;
    } else {
      all?.add(line);
    }
  }
  if (page != null) return page;
  // Playwright mette la sezione Page solo quando titolo o indirizzo
  // cambiano; le altre righe di una sua risposta (l'eco del codice, il
  // messaggio di un dialogo) possono venire dalla pagina. Tutte le righe
  // solo per una lettura senza sezioni (quinta revisione).
  return all ?? const [];
}

/// Vero se la risposta di Playwright dice nella sezione `### Events` che è
/// partito uno scaricamento: un motore che vede l'evento (un Chrome lanciato
/// da lui, non collegato via CDP) non dà errore a `browser_navigate` verso un
/// file da scaricare, e lo scrive lì (DEV B+ su 2ecfa505). Col Chrome di
/// BrainiacPlus via CDP la risposta è un errore: [playwrightDownloadError].
/// Solo prima di un dialogo, il cui messaggio può fingere righe.
bool playwrightDownloadStarted(String reply) {
  var events = false;
  for (final raw in _lines(reply)) {
    final line = lineSafe(raw);
    if (raw.startsWith('#') && line.startsWith('### ')) {
      final name = line.trimRight();
      if (name == '### Modal state') return false;
      events = name == '### Events';
      continue;
    }
    if (events &&
        (line.startsWith('- Downloading file ') ||
            line.startsWith('- Downloaded file '))) {
      return true;
    }
  }
  return false;
}

/// Vero se la risposta d'errore di Playwright dice che l'indirizzo scarica un
/// file: col Chrome di BrainiacPlus collegato via CDP il motore non vede
/// l'evento dello scaricamento, aspetta 3 s e risponde `Error: … Download is
/// starting` (DEV B+ su 4f772064, PW-DOWNLOAD-EVENTS-NEVER-SEEN, misurato con
/// @playwright/mcp 0.0.83). Solo sulla riga dell'errore, prima del `Call
/// log:`, e coi nomi delle chiamate senza spazi: un indirizzo del registro
/// non ha spazi, e un dialogo non finge l'errore.
bool playwrightDownloadError(String reply) {
  for (final raw in _lines(reply)) {
    final line = lineSafe(raw).trimRight();
    if (line == '### Modal state' || line == 'Call log:') return false;
    if (_downloadStarting.hasMatch(line)) return true;
  }
  return false;
}

final _downloadStarting = RegExp(r'^Error: (?:[\w.]+: )*Download is starting$');

/// Vero se una risposta del motore dice che la pagina ha un dialogo aperto
/// (alert, conferma, richiesta, scelta di file): Playwright con la sezione
/// `### Modal state`, Chrome DevTools con `# Open dialog`. Il testo del
/// dialogo è della pagina e può fingere righe: non arriva al modello (quarta
/// revisione).
/// Chrome DevTools: un dialogo del sito è aperto secondo il motore. Dal
/// contenuto strutturato (`dialog`, o l'errore «A dialog is open (…)»);
/// dal testo solo in una risposta d'errore, che non porta la pagina. Il testo
/// di una risposta riuscita è anche della pagina: «A dialog is open (» in un
/// post faceva rifiutare open e back (quindicesimo giro). Senza contenuto
/// strutturato vale anche la riga `# Open dialog`.
bool devtoolsDialogOpen(
  String text, {
  required bool isError,
  Map<String, dynamic>? data,
}) {
  if (data?['dialog'] != null) return true;
  final e = data?['errorMessage'];
  if (e is String && e.startsWith('A dialog is open (')) return true;
  if (isError && text.contains('A dialog is open (')) return true;
  return data == null &&
      text.split('\n').any((l) => l.trimRight() == '# Open dialog');
}

bool pageDialogOpen(String text, String backend) =>
    backend == kBrowserBackendChromeDevtools
    ? text.split('\n').any((l) => l.trimRight() == '# Open dialog') ||
          // L'errore di evaluate_script con un dialogo aperto, col testo del
          // dialogo dentro (ottava revisione).
          text.contains('A dialog is open (')
    : playwrightModalState(text);
