/// What can go wrong with a cloud engine, and what each failure does
/// (spec 2026-11-20-cloud-engine-keys, §6.6). Pure Dart.
///
/// - [CloudUnavailable] hands the call over to the app's local engine (the
///   user's decision: «passa al locale e avvisa»): no key, a key refused,
///   credit exhausted, a rate limit, the service overloaded or unreachable.
/// - [CloudRejected] is a request the service refused: it reaches the
///   transport as the HTTP error it is, so a wrong request is seen, not
///   masked by another engine, and a prompt too long reads as an overflow.
/// - [CloudCapReached]: the project's monthly cap. The project stops and
///   asks; it never moves to the local engine by itself.
/// - [CloudStreamFailed]: a stream that broke after it started, which never
///   changes engine halfway.
library;

import 'dart:convert';

import 'cloud_provider.dart';

sealed class CloudFailure implements Exception {
  const CloudFailure();

  /// The Italian text the person reads.
  String get message;

  @override
  String toString() => message;
}

final class CloudUnavailable extends CloudFailure {
  const CloudUnavailable(this.message);

  factory CloudUnavailable.missingKey(CloudProvider p) =>
      CloudUnavailable('Manca ${p.envVar} nel .env del progetto');

  factory CloudUnavailable.offline(CloudProvider p) =>
      CloudUnavailable('${p.label} non raggiungibile');

  @override
  final String message;
}

final class CloudRejected extends CloudFailure {
  const CloudRejected(this.status, this.body, this.message);

  final int status;

  /// The JSON body the transport reads, in OpenAI's shape.
  final String body;

  @override
  final String message;
}

final class CloudCapReached extends CloudFailure {
  const CloudCapReached({required this.capUsd, required this.spentUsd});

  final double capUsd;
  final double spentUsd;

  @override
  String get message =>
      'Tetto mensile di ${formatUsd(capUsd)} \$ raggiunto per questo progetto';
}

/// The call does not leave, and does not move to the local engine either:
/// the app cannot keep a promise it made about the spend (the month's spend
/// cannot be read). The person reads why.
final class CloudStopped extends CloudFailure {
  const CloudStopped(this.message);

  @override
  final String message;
}

final class CloudStreamFailed extends CloudFailure {
  const CloudStreamFailed(this.message);

  @override
  final String message;
}

/// Dollars with two decimals and a decimal comma: `20,00`.
String formatUsd(double usd) => usd.toStringAsFixed(2).replaceAll('.', ',');

/// The warning at [kCloudWarnShare] of the monthly cap:
/// `Questo progetto ha usato l'80 % del tetto mensile (16,00 di 20,00 $)`.
String cloudWarningMessage({
  required double spentUsd,
  required double capUsd,
}) =>
    'Questo progetto ha usato l\'${(kCloudWarnShare * 100).round()} % del '
    'tetto mensile (${formatUsd(spentUsd)} di ${formatUsd(capUsd)} \$)';

/// The text of a refusal that the whole fallback chain made.
String refusalMessage(String? category) =>
    'Claude ha rifiutato la richiesta '
    '(${category == null ? 'categoria non indicata' : 'categoria: $category'})';

/// The `error.type` (or `code`, or `status`) and `error.message` of an
/// error body: Anthropic's and OpenAI's `{"error": {…}}`, and Gemini's list
/// of them. Empty when the body is not one.
(String, String) _errorOf(String body) {
  try {
    var json = jsonDecode(body);
    if (json is List && json.isNotEmpty) json = json.first;
    final error = json is Map ? json['error'] : null;
    if (error is Map) {
      final type = error['type'] ?? error['code'] ?? error['status'] ?? '';
      return ('$type', '${error['message'] ?? ''}');
    }
  } catch (_) {}
  return ('', body.length > 300 ? body.substring(0, 300) : body);
}

/// `platform.claude.com/settings/billing`: the page, without the scheme.
String _page(String url) => url.replaceFirst(RegExp(r'^https?://'), '');

/// What an HTTP [status] with [body] from [provider] means; [model] is
/// the one the call asked for.
CloudFailure classifyCloudError(
  CloudProvider provider,
  int status,
  String body, {
  String? model,
}) {
  final (type, message) = _errorOf(body);
  final lower = message.toLowerCase();
  final keyRefused = CloudUnavailable(
    'Chiave non valida: controlla ${provider.envVar} nel .env del progetto',
  );
  // Gemini answers a wrong key with a 400.
  if (status == 401 || (status == 400 && lower.contains('api key not valid'))) {
    return keyRefused;
  }
  // The bridge never follows a redirect: it would carry the key elsewhere.
  if (status >= 300 && status < 400) {
    return CloudUnavailable(
      '${provider.label} ha risposto con un reindirizzamento: la chiave non '
      'lo segue',
    );
  }
  // A model of the menu the service no longer has (retired, renamed).
  if (status == 404) {
    return CloudUnavailable(
      '${provider.label} non ha il modello ${model ?? 'scelto'}: sceglilo di '
      'nuovo in «Motore AI»',
    );
  }
  if (status == 403) {
    return const CloudUnavailable('La chiave non ha accesso a questo modello');
  }
  if (status == 402 ||
      lower.contains('credit balance is too low') ||
      type == 'insufficient_quota' ||
      lower.contains('exceeded your current quota')) {
    return CloudUnavailable(
      'Credito esaurito: ricarica su ${_page(provider.billingUrl)}',
    );
  }
  if (status == 429) {
    return CloudUnavailable(
      'Limite di velocità o tetto mensile del tuo livello ${provider.label}',
    );
  }
  if (status >= 500) {
    return CloudUnavailable('${provider.label} è sovraccarico');
  }
  // A refused request: the service's own message, in OpenAI's shape, so
  // the transport reads an overflow as one and shows the rest.
  final shaped = jsonEncode({
    'error': {
      'message': message,
      'type': type.isEmpty ? 'invalid_request_error' : type,
    },
  });
  return CloudRejected(status, shaped, message);
}
