import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Outcome of validating a service endpoint typed by the user.
class EndpointValidation {
  /// Normalized URL to store, or null when the field was left empty
  /// (meaning: clear the setting).
  final String? normalized;

  /// Why the input was rejected; null when valid or empty.
  final String? error;

  const EndpointValidation.ok(this.normalized) : error = null;

  const EndpointValidation.cleared() : normalized = null, error = null;

  const EndpointValidation.invalid(this.error) : normalized = null;

  bool get isValid => error == null;
}

/// Normalizes and validates HTTP endpoints entered in settings (Ollama /
/// local LLM server), so a missing scheme or a stray trailing slash typed
/// in the text field cannot silently break every later API call.
class EndpointValidator {
  static final _hostPattern = RegExp(
    r'^[a-zA-Z0-9]([a-zA-Z0-9.\-]*[a-zA-Z0-9])?$',
  );

  EndpointValidation validate(String raw, [AppLocalizations? l10n]) {
    final t = l10n ?? italianL10n;
    var input = raw.trim();
    if (input.isEmpty) return const EndpointValidation.cleared();

    // Bare host:port — default to http, the common case for local servers.
    if (!input.contains('://')) input = 'http://$input';

    final uri = Uri.tryParse(input);
    if (uri == null) {
      return EndpointValidation.invalid(t.evInvalid);
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return EndpointValidation.invalid(t.evScheme(uri.scheme));
    }
    if (uri.host.isEmpty || !_hostPattern.hasMatch(uri.host)) {
      return EndpointValidation.invalid(t.evHost);
    }

    var normalized = input;
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return EndpointValidation.ok(normalized);
  }
}
