import '../audio_handshake.dart';
import '../device_pairing.dart';
import 'linked_device.dart';

/// La versione del protocollo che questo desktop parla, e la sola che
/// accetta. L'handshake senza `v` né `type` è la v1 dell'app Android di
/// prima: dal 2026-11-22 [decideLink] la rifiuta sempre, anche col codice
/// di un dispositivo legacy.
const deviceLinkProtocolVersion = 2;

/// Sessioni dati aperte insieme: telefono + iPhone, o la stessa app
/// riaperta. Il flusso audio resta uno solo e indipendente.
const maxSessionsPerDevice = 2;
const maxSessionsTotal = 6;

/// Invii di file aperti insieme: uno per dispositivo (i file partono in
/// fila) e quattro in tutto. Un socket per file, indipendente dalla
/// sessione dati: un video da qualche GB non ferma la chat.
const maxUploadsPerDevice = 1;
const maxUploadsTotal = 4;

/// Il file più grande che un telefono manda in un colpo: 64 GiB. Oltre non è
/// un video del telefono, ed è meglio dirlo prima del primo byte.
const maxUploadBytes = 64 * 1024 * 1024 * 1024;

/// Un nome di file oltre questa lunghezza (in caratteri) non è un nome.
const maxUploadNameLength = 200;

/// Cosa fare del primo messaggio di un socket.
sealed class LinkDecision {
  const LinkDecision();
}

/// Un telefono ha presentato un invito valido: va registrato e gli va dato
/// un token. [reuseDeviceId] è il suo id se si era già collegato in passato
/// (si rinnova il token, niente doppione).
class PairAccepted extends LinkDecision {
  final String? reuseDeviceId;
  final String name;
  final DevicePlatform platform;

  const PairAccepted({
    required this.reuseDeviceId,
    required this.name,
    required this.platform,
  });
}

/// Un dispositivo collegato può trasmettere. [label] è il nome che si dà
/// adesso, per l'indicatore; se non ne dà uno vale quello salvato.
class StreamAccepted extends LinkDecision {
  final LinkedDevice device;
  final String label;

  /// Il flusso in corso è di questo stesso dispositivo: il socket di prima,
  /// mezzo aperto dopo un salto di rete, lascia il posto a questo.
  final bool replacesStream;

  const StreamAccepted({
    required this.device,
    required this.label,
    this.replacesStream = false,
  });
}

/// Un dispositivo collegato apre una sessione dati: richieste e risposte
/// JSON ed eventi spinti, niente audio. Non occupa il flusso né chiede
/// l'orecchio acceso: leggere le chat dal telefono non dipende da chi parla.
class SessionAccepted extends LinkDecision {
  final LinkedDevice device;

  /// Il dispositivo è già al suo limite di sessioni: la sua più vecchia
  /// (quasi sempre una mezza aperta dopo un salto di rete) lascia il posto.
  final bool replacesOldest;

  const SessionAccepted({required this.device, this.replacesOldest = false});
}

/// Un dispositivo collegato manda un file a un progetto: dopo l'«ok» (con
/// il punto da cui riprendere) il socket porta solo i byte del file, in
/// frame binari. [project] e [name] sono come li manda il telefono: chi
/// riceve controlla che il progetto sia uno del computer e fa del nome un
/// nome di file sicuro.
class UploadAccepted extends LinkDecision {
  final LinkedDevice device;
  final String project;
  final String name;
  final int size;

  /// Il dispositivo ha già un invio aperto (quasi sempre uno mezzo aperto
  /// dopo un salto di rete): lascia il posto a questo.
  final bool replacesOldest;

  const UploadAccepted({
    required this.device,
    required this.project,
    required this.name,
    required this.size,
    this.replacesOldest = false,
  });
}

class LinkRefused extends LinkDecision {
  final HandshakeRefusal refusal;

  const LinkRefused(this.refusal);
}

/// Decide chi entra. Pura e completa: ogni motivo per dire di no vive qui,
/// dove un test li può elencare tutti, invece che sparso nel codice dei
/// socket dove un ramo mancante è un microfono aperto.
///
/// Totale: per qualunque valore JSON risponde, non lancia mai. [payload] è
/// il primo messaggio di uno sconosciuto, e un'eccezione qui lasciava il suo
/// socket aperto senza risposta (`{"v": 1e999}`, una lista annidata in un
/// campo di testo). I campi si leggono solo del tipo che mandano i telefoni.
///
/// [listening] è vero quando l'orecchio del desktop sta davvero
/// ascoltando dai telefoni: un flusso accettato mentre nessuno legge
/// sarebbe un telefono che dice «in ascolto» al vuoto.
///
/// [streamingDeviceId] è il dispositivo che trasmette adesso, o null.
///
/// [sessionsOfDevice] e [sessionsTotal] sono le sessioni dati già aperte:
/// il numero chiuso vive qui, accanto agli altri motivi di rifiuto.
LinkDecision decideLink({
  required Object? payload,
  required List<LinkedDevice> devices,
  required PairingInvite? invite,
  required DateTime now,
  String? streamingDeviceId,
  bool listening = true,
  int sessionsOfDevice = 0,
  int sessionsTotal = 0,
  int uploadsOfDevice = 0,
  int uploadsTotal = 0,
}) {
  // Con niente che possa collegarsi e nessun invito non c'è domanda da
  // fare, e rispondere altro direbbe a un estraneo che qualcosa esiste. Una
  // riga legacy non conta: è nell'elenco solo perché la persona la tolga.
  if (devices.linkable.isEmpty && invite == null) {
    return const LinkRefused(HandshakeRefusal.notPaired);
  }
  if (payload is! Map) return const LinkRefused(HandshakeRefusal.malformed);

  final type = _str(payload, 'type');
  final version = _intOf(payload['v']);

  // La v1 dell'app Android di prima: un codice senza l'impronta del
  // computer, che era insieme invito e password. Non apre più niente,
  // nemmeno quando è il codice giusto di un legacy. La si riconosce come
  // sempre da ciò che non mandava: nessun `type`, e in `v` nessun numero.
  // Un numero che non è una versione (2.5, 1e999) resta un numero: quel
  // messaggio non viene dall'app di prima, e non si legge.
  final claimsVersion = payload['v'] is num || version != null;
  if (payload['type'] == null && !claimsVersion) {
    return const LinkRefused(HandshakeRefusal.wrongCode);
  }
  if (version != deviceLinkProtocolVersion) {
    return const LinkRefused(HandshakeRefusal.malformed);
  }

  switch (type) {
    case 'pair':
      final offered = _str(payload, 'invite') ?? '';
      if (invite == null ||
          !invite.isValidAt(now) ||
          !pairingCodesMatch(offered, invite.code)) {
        return const LinkRefused(HandshakeRefusal.inviteInvalid);
      }
      final previous = _str(payload, 'deviceId');
      final known = devices.any((d) => d.id == previous && !d.legacy);
      return PairAccepted(
        reuseDeviceId: known ? previous : null,
        name: _nameOf(payload) ?? 'telefono',
        platform: DevicePlatform.byName(_str(payload, 'platform')),
      );
    case 'stream':
      final device = _authenticated(payload, devices);
      if (device == null) {
        return const LinkRefused(HandshakeRefusal.unknownDevice);
      }
      // «Occupato» solo dopo la credenziale: a uno sconosciuto non si dice
      // che in questo momento qualcuno sta parlando. Occupato da sé stesso
      // no: è il suo socket di prima, che il PC tiene finché il ping non
      // scade, e il telefono si sentiva dire «un altro dispositivo».
      final replaces = streamingDeviceId == device.id;
      if (streamingDeviceId != null && !replaces) {
        return const LinkRefused(HandshakeRefusal.alreadyStreaming);
      }
      return _acceptStream(
        payload,
        device,
        listening: listening,
        replacesStream: replaces,
      );
    case 'session':
      final device = _authenticated(payload, devices);
      if (device == null) {
        return const LinkRefused(HandshakeRefusal.unknownDevice);
      }
      // Come «occupato»: il limite si dice solo a chi ha la credenziale. Al
      // suo limite un dispositivo sostituisce la sua sessione più vecchia,
      // e il totale non cresce; il limite totale vale per chi ne aprirebbe
      // una in più.
      final full = sessionsOfDevice >= maxSessionsPerDevice;
      if (!full && sessionsTotal >= maxSessionsTotal) {
        return const LinkRefused(HandshakeRefusal.sessionLimit);
      }
      return SessionAccepted(device: device, replacesOldest: full);
    case 'upload':
      final device = _authenticated(payload, devices);
      if (device == null) {
        return const LinkRefused(HandshakeRefusal.unknownDevice);
      }
      final project = _str(payload, 'project');
      final name = _str(payload, 'name');
      final size = _intOf(payload['size']);
      if (project == null ||
          project.trim().isEmpty ||
          name == null ||
          name.trim().isEmpty ||
          name.length > maxUploadNameLength ||
          size == null ||
          size < 0 ||
          size > maxUploadBytes) {
        return const LinkRefused(HandshakeRefusal.malformed);
      }
      // Come per le sessioni: al suo limite un dispositivo sostituisce il
      // suo invio di prima, il limite totale vale per chi ne aprirebbe uno
      // in più.
      final full = uploadsOfDevice >= maxUploadsPerDevice;
      if (!full && uploadsTotal >= maxUploadsTotal) {
        return const LinkRefused(HandshakeRefusal.sessionLimit);
      }
      return UploadAccepted(
        device: device,
        project: project,
        name: name,
        size: size,
        replacesOldest: full,
      );
    default:
      return const LinkRefused(HandshakeRefusal.malformed);
  }
}

/// Il dispositivo che presenta id e token giusti, o null. Id sconosciuto e
/// token sbagliato hanno la stessa risposta: dire quale dei due manca
/// aiuterebbe solo chi sta tirando a indovinare.
LinkedDevice? _authenticated(Map payload, List<LinkedDevice> devices) {
  final id = _str(payload, 'deviceId') ?? '';
  final token = _str(payload, 'token') ?? '';
  for (final d in devices) {
    if (d.id == id && !d.legacy && deviceTokensMatch(token, d.token)) return d;
  }
  return null;
}

LinkDecision _acceptStream(
  Map payload,
  LinkedDevice device, {
  required bool listening,
  bool replacesStream = false,
}) {
  final rate = _intOf(payload['rate']);
  final channels = _intOf(payload['channels']);
  final format = _str(payload, 'format')?.toLowerCase();
  if (rate != requiredSampleRate ||
      channels != requiredChannels ||
      format != requiredFormat) {
    // Rifiutato invece che ricampionato: un formato sbagliato accettato in
    // silenzio è un microfono che sembra funzionare e non trascrive niente.
    return const LinkRefused(HandshakeRefusal.wrongFormat);
  }
  if (!listening) return const LinkRefused(HandshakeRefusal.notListening);
  return StreamAccepted(
    device: device,
    label: _nameOf(payload) ?? device.name,
    replacesStream: replacesStream,
  );
}

/// La risposta a un appaiamento riuscito. Dopo, il desktop chiude il
/// socket con 1000: la trasmissione è un altro socket, col token.
Map<String, Object?> pairedReply({
  required String deviceId,
  required String token,
  required String desktop,
}) => {
  'ok': true,
  'type': 'paired',
  'deviceId': deviceId,
  'token': token,
  'desktop': desktop,
};

/// La risposta a un flusso accettato: da qui in poi binario = audio.
const Map<String, Object?> streamAcceptedReply = {'ok': true};

/// Il primo messaggio di una sessione dati: chi sono e la prova (il token).
Map<String, Object?> sessionHello({
  required String deviceId,
  required String token,
}) => {
  'v': deviceLinkProtocolVersion,
  'type': 'session',
  'deviceId': deviceId,
  'token': token,
};

/// Il primo messaggio di un invio di file: chi sono, la prova, e il file.
/// [project] è il percorso del progetto come lo dà `projects.list`.
Map<String, Object?> uploadHello({
  required String deviceId,
  required String token,
  required String project,
  required String name,
  required int size,
}) => {
  'v': deviceLinkProtocolVersion,
  'type': 'upload',
  'deviceId': deviceId,
  'token': token,
  'project': project,
  'name': name,
  'size': size,
};

/// La risposta a un invio accettato: i byte che il computer ha già (di un
/// invio interrotto dello stesso file), da cui il telefono riprende.
Map<String, Object?> uploadReadyReply(int offset) => {
  'ok': true,
  'offset': offset,
};

/// Quanti byte del file il computer ha scritto su disco finora: il telefono
/// non ne tiene in volo più di una finestra oltre questo numero.
Map<String, Object?> uploadAckFrame(int received) => {'ack': received};

/// L'invio è finito: il file è al suo posto, [path] è relativo al progetto.
Map<String, Object?> uploadDoneFrame(String path, int size) => {
  'ok': true,
  'done': true,
  'path': path,
  'size': size,
};

/// L'invio non è andato: [code] per il telefono, [reason] per la persona.
Map<String, Object?> uploadErrorFrame(String code, String reason) => {
  'ok': false,
  'error': code,
  'reason': reason,
};

/// Una richiesta del telefono: `id` per riconoscere la risposta.
Map<String, Object?> sessionCallFrame(
  int id,
  String method,
  Map<String, Object?> params,
) => {'id': id, 'method': method, 'params': params};

/// La risposta riuscita del desktop, con l'`id` della richiesta.
Map<String, Object?> sessionResultFrame(int id, Map<String, Object?> result) =>
    {'id': id, 'ok': true, 'result': result};

/// Il rifiuto del desktop a una richiesta: [code] per il codice del
/// telefono, [reason] (se c'è) per la persona. Un errore interno dice solo
/// il codice: i dettagli restano sul desktop.
Map<String, Object?> sessionErrorFrame(int id, String code, [String? reason]) =>
    {'id': id, 'ok': false, 'error': code, 'reason': ?reason};

/// Un evento spinto dal desktop, senza `id`.
Map<String, Object?> sessionEventFrame(
  String event,
  Map<String, Object?> data,
) => {'event': event, 'data': data};

String? _nameOf(Map payload) {
  final name = _str(payload, 'device')?.trim();
  return name == null || name.isEmpty ? null : name;
}

/// Un campo di testo del primo messaggio, o null. Solo una stringa vera,
/// come la mandano i telefoni: qualunque altro valore vale come assente. A
/// un valore non si chiede mai di farsi stringa: `toString()` su una lista
/// annidata qualche migliaio di volte (ci sta nei 64 KiB di uno
/// sconosciuto) finisce lo stack.
String? _str(Map payload, String key) {
  final value = payload[key];
  return value is String ? value : null;
}

/// Un numero intero del primo messaggio, o null: un int, una stringa che
/// `int.tryParse` legge, o un double finito senza parte decimale (16000.0).
/// Infinito, NaN e 2.5 non sono interi: `toInt()` lanciava sui primi due e
/// troncava l'ultimo a 2.
int? _intOf(Object? value) => switch (value) {
  int i => i,
  String s => int.tryParse(s),
  double d when d.isFinite && d == d.truncateToDouble() => d.toInt(),
  _ => null,
};
