import 'dart:convert';
import 'dart:io';

import 'google_workspace.dart';

/// Perché il file che la persona ha dato non è il client giusto. La card ha
/// una frase per ognuno, con la cosa da fare.
enum GoogleClientFileProblem {
  /// Non è JSON, o è vuoto.
  notJson,

  /// Troppo grande per essere quel file.
  tooBig,

  /// Il file non si legge.
  unreadable,

  /// Un client di tipo «Applicazione web»: Google rifiuterebbe il ritorno
  /// su questo computer.
  webApp,

  /// La chiave di un account di servizio, non un client OAuth.
  serviceAccount,

  /// Il segreto manca: Google lo mette nel file solo quando il client (o il
  /// segreto) nasce.
  noSecret,

  /// L'ID non ha la forma di un client di Google.
  badId,

  /// JSON, ma di un'altra cosa.
  otherFile,
}

typedef GoogleClientFileCheck = ({
  GoogleOAuthClient? client,
  GoogleClientFileProblem? problem,
});

/// Il file vero pesa meno di 1 KB.
const kGoogleClientFileMaxBytes = 16 * 1024;

final _clientId = RegExp(r'^[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com$');

/// Legge [text], il file JSON che Google Cloud fa scaricare. Non controlla
/// niente in rete.
GoogleClientFileCheck checkGoogleClient(String text) {
  GoogleClientFileCheck no(GoogleClientFileProblem p) =>
      (client: null, problem: p);
  final Object? data;
  try {
    data = jsonDecode(text.trim());
  } on FormatException {
    return no(GoogleClientFileProblem.notJson);
  }
  if (data is! Map) return no(GoogleClientFileProblem.otherFile);
  if (data['type'] == 'service_account') {
    return no(GoogleClientFileProblem.serviceAccount);
  }
  final web = data['web'];
  final inner = data['installed'] ?? web;
  if (inner is! Map) return no(GoogleClientFileProblem.otherFile);
  // Un client web va solo se la persona gli ha già dato il nostro ritorno.
  if (data['installed'] == null) {
    final back = inner['redirect_uris'];
    if (back is! List || !back.contains(kGoogleRedirectUri)) {
      return no(GoogleClientFileProblem.webApp);
    }
  }
  return checkGoogleClientParts(inner['client_id'], inner['client_secret']);
}

/// Lo stesso controllo su ID e segreto copiati a mano.
GoogleClientFileCheck checkGoogleClientParts(Object? id, Object? secret) {
  if (id is! String || !_clientId.hasMatch(id.trim())) {
    return (client: null, problem: GoogleClientFileProblem.badId);
  }
  if (secret is! String ||
      secret.trim().isEmpty ||
      secret.trim().contains(RegExp(r'\s'))) {
    return (client: null, problem: GoogleClientFileProblem.noSecret);
  }
  return (client: GoogleOAuthClient(id.trim(), secret.trim()), problem: null);
}

/// Il controllo sul file in [path]: uno troppo grande non si apre nemmeno.
GoogleClientFileCheck checkGoogleClientFile(String path) {
  try {
    final file = File(path);
    if (file.lengthSync() > kGoogleClientFileMaxBytes) {
      return (client: null, problem: GoogleClientFileProblem.tooBig);
    }
    return checkGoogleClient(file.readAsStringSync());
  } on FileSystemException {
    return (client: null, problem: GoogleClientFileProblem.unreadable);
  }
}
