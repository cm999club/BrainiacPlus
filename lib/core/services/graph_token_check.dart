import 'dart:convert';

import 'package:http/http.dart' as http;

/// L'esito della verifica di un token Facebook/Instagram.
class TokenCheck {
  final bool ok;

  /// L'id dell'account a cui il token appartiene, quando Meta lo restituisce.
  /// Serve tanto quanto il token: senza, il resto dell'app non sa a chi
  /// appartiene la credenziale.
  final String? userId;

  /// Il nome dell'account, per confermare alla persona *quale* account ha
  /// collegato.
  final String? name;

  /// Cosa dire a chi guarda. Vuoto quando è andata bene.
  final String message;

  const TokenCheck({
    required this.ok,
    this.userId,
    this.name,
    this.message = '',
  });
}

/// Chiede a Meta se un token vale, invece di guardarne la lunghezza.
///
/// Il primo avvio «validava» il token con `length > 50` dopo un ritardo
/// finto di un secondo, e poi lo buttava via: 51 caratteri a caso davano
/// il segno di spunta verde, e nessuna credenziale finiva nelle
/// impostazioni che il resto dell'app legge.
class GraphTokenCheck {
  static const _base = 'https://graph.facebook.com/v18.0';

  /// Iniettabile: i test non devono chiamare Meta.
  final Future<http.Response> Function(Uri url, Map<String, String> headers)
  _get;
  final Duration timeout;

  GraphTokenCheck({
    Future<http.Response> Function(Uri url, Map<String, String> headers)? get,
    this.timeout = const Duration(seconds: 10),
  }) : _get = get ?? _httpGet;

  static Future<http.Response> _httpGet(Uri url, Map<String, String> headers) =>
      http.get(url, headers: headers);

  Future<TokenCheck> verify(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      return const TokenCheck(ok: false, message: 'Manca il token.');
    }

    // Il token va nell'header, non nella query: un access token in un URL
    // finisce nei log dei proxy e nella cronologia.
    final url = Uri.parse('$_base/me?fields=id,name');
    try {
      final response = await _get(url, {
        'Authorization': 'Bearer $trimmed',
      }).timeout(timeout);

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body is Map && body['id'] != null) {
          return TokenCheck(
            ok: true,
            userId: body['id'].toString(),
            name: body['name']?.toString(),
          );
        }
        return const TokenCheck(
          ok: false,
          message: 'Meta ha risposto senza dire a chi appartiene il token.',
        );
      }

      // Meta spiega il rifiuto: si riporta la sua frase, non una inventata.
      var detail = 'codice ${response.statusCode}';
      try {
        final body = jsonDecode(response.body);
        if (body is Map) {
          final error = body['error'];
          final m = error is Map ? error['message'] : null;
          if (m != null) detail = m.toString();
        }
      } catch (_) {
        // Corpo non JSON: resta il codice.
      }
      return TokenCheck(
        ok: false,
        message: 'Meta ha rifiutato il token: $detail',
      );
    } catch (e) {
      // Rete assente, DNS, timeout: non è un token sbagliato, ed è
      // importante non dirlo — manderebbe a rigenerare un token che va bene.
      return TokenCheck(
        ok: false,
        message:
            'Non sono riuscito a contattare Meta per verificarlo '
            '(${e.runtimeType}). Controlla la connessione e riprova.',
      );
    }
  }
}
